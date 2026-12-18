import AppKit
import WebKit

/// How pages look in Cam beyond what the site drew:
/// - **Adaptive dark**: in Dark Mode, light pages that have no dark design of their own turn dark. Colours keep their
///   hue and only their lightness changes; text stays at 4.5:1 or better; photos, video and canvas are left alone.
/// - **Glass Mode** (⌥⌘G, per site): the page's own background becomes Cam's frosted Liquid Glass. Text that would
///   lose contrast on the glass gets a darker or lighter ink of the same hue, so it stays sharp.
/// Both run in Cam's own script world (`Login.world`): the page can't call them or change them.
enum PageLook {
    // MARK: shared colour engine

    /// `__cam`: CSS colour parsing (any syntax the browser knows, oklch included), OKLab, contrast, ink fixing.
    static let coreJS = #"""
    (() => {
      if (globalThis.__cam) return;
      let cx = null; const memo = new Map();
      const rgba = c => {
        if (!c || c === 'transparent' || c === 'none') return null;
        let v = memo.get(c); if (v !== undefined) return v;
        if (!cx) { const cv = document.createElement('canvas'); cv.width = cv.height = 1; cx = cv.getContext('2d', {willReadFrequently: true}); }
        cx.clearRect(0, 0, 1, 1); cx.fillStyle = '#000'; cx.fillStyle = c; cx.fillRect(0, 0, 1, 1);
        const d = cx.getImageData(0, 0, 1, 1).data;
        v = d[3] ? [d[0], d[1], d[2], d[3] / 255] : null;
        if (memo.size > 5000) memo.clear(); memo.set(c, v); return v;
      };
      const lin = v => { v /= 255; return v <= .04045 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4); };
      const gam = v => 255 * (v <= .0031308 ? 12.92 * v : 1.055 * Math.pow(v, 1 / 2.4) - .055);
      const toLab = ([r, g, b]) => { r = lin(r); g = lin(g); b = lin(b);
        const l = Math.cbrt(.4122214708 * r + .5363325363 * g + .0514459929 * b),
              m = Math.cbrt(.2119034982 * r + .6806995451 * g + .1073969566 * b),
              s = Math.cbrt(.0883024619 * r + .2817188376 * g + .6299787005 * b);
        return [.2104542553 * l + .793617785 * m - .0040720468 * s, 1.9779984951 * l - 2.428592205 * m + .4505937099 * s,
                .0259040371 * l + .7827717662 * m - .808675766 * s]; };
      const toRgb = ([L, a, b]) => {
        const l = (L + .3963377774 * a + .2158037573 * b) ** 3, m = (L - .1055613458 * a - .0638541728 * b) ** 3,
              s = (L - .0894841775 * a - 1.291485548 * b) ** 3;
        return [4.0767416621 * l - 3.3077115913 * m + .2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - .3413193965 * s,
                -.0041960863 * l - .7034186147 * m + 1.707614701 * s]
          .map(v => Math.max(0, Math.min(255, Math.round(gam(Math.max(0, Math.min(1, v))))))); };
      const Y = c => .2126 * lin(c[0]) + .7152 * lin(c[1]) + .0722 * lin(c[2]);
      const CR = (a, b) => { const x = Y(a), y = Y(b); return (Math.max(x, y) + .05) / (Math.min(x, y) + .05); };
      const chroma = lab => Math.hypot(lab[1], lab[2]);
      const mix = (top, a, under) => [0, 1, 2].map(i => top[i] * a + under[i] * (1 - a));
      const same = (a, b) => Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) + Math.abs(a[2] - b[2]) < 36;
      /// The nearest ink of the same hue that reaches `goal` against every background; null if none can.
      const fixInk = (ink, bgs, goal) => {
        const ok = c => bgs.every(b => CR(c, b) >= goal);
        if (ok(ink)) return ink;
        const [L, a, b] = toLab(ink); let best = null;
        for (const dir of [-1, 1]) for (let i = 1; i <= 34; i++) {
          const L2 = L + dir * i * .03; if (L2 < 0 || L2 > 1) break;
          const k = Math.max(.35, 1 - i * .02), c = toRgb([L2, a * k, b * k]);
          if (ok(c)) { if (!best || i < best.i) best = {c, i}; break; }
        }
        return best ? best.c : null;
      };
      const MEDIA = /^(IMG|VIDEO|CANVAS|PICTURE|IFRAME|EMBED|OBJECT|svg)$/;
      const POP = '[role=dialog],[role=alertdialog],[role=menu],[role=listbox],[role=tooltip],[aria-modal=true],dialog,[popover]';
      const hasText = el => { for (let n = el.firstChild; n; n = n.nextSibling) if (n.nodeType === 3 && n.data.trim()) return true; return false; };
      const imageBg = bi => bi !== 'none' && /url\(/.test(bi);
      const post = m => { try { webkit.messageHandlers.camLook.postMessage(m); } catch (e) {} };
      globalThis.__cam = {rgba, toLab, toRgb, Y, CR, chroma, mix, same, fixInk, MEDIA, POP, hasText, imageBg, post};
    })();
    """#

    // MARK: adaptive dark

    /// Before the page paints: a site we already know needs darkening starts dark, so it never flashes white.
    static func darkEarlyJS(hosts: [String]) -> String {
        "(() => { const H = \(jsArray(hosts)); if (!H.includes(location.hostname)) return;" + #"""
          const s = document.createElement('style'); s.id = 'cam-dark-early';
          s.textContent = 'html{background-color:#1c1c1f!important;color-scheme:dark!important}body{background-color:#1c1c1f!important}';
          (document.head || document.documentElement).appendChild(s);
        })();
        """#
    }

    /// Darkens a light page: one stylesheet of colour rules, elements marked to use them, new content as it comes.
    static let darkJS = #"""
    (() => {
      const K = globalThis.__cam; if (!K || globalThis.__camDark) return;
      const {rgba, toLab, toRgb, Y, chroma, fixInk, MEDIA, hasText, imageBg, post} = K;
      // Light surfaces get dark and dark ink gets light; brand colours and sections that are already dark stay.
      const flip = c => { const [L, a, b] = toLab(c); const L2 = L > .5 ? .2 + (1 - L) * .55 : .97 - L * .45;
        const k = L > .5 ? .85 : 1; return toRgb([L2, a * k, b * k]); };
      const bgFlip = c => { const lab = toLab(c); return lab[0] > .62 && !(chroma(lab) > .09 && lab[0] < .9) ? flip(c) : null; };
      const inkFlip = c => toLab(c)[0] < .55 ? flip(c) : c.slice(0, 3);
      const rgb = (c, a) => a == null || a >= .999 ? `rgb(${c[0]},${c[1]},${c[2]})` : `rgba(${c[0]},${c[1]},${c[2]},${+a.toFixed(3)})`;
      const D = globalThis.__camDark = {on: false, rules: new Map(), sheet: null, pseudo: new Map(), observer: null, ms: 0};
      const ruleId = body => { let r = D.rules.get(body); if (r === undefined) { r = D.rules.size; D.rules.set(body, r); D.dirty = true; } return r; };
      // Colours of one element (or its ::before/::after): what to write, and the surface its children sit on.
      const look = (cs, el, under, pic, pseudo) => {
        const out = []; let surface = under, onPic = pic;
        const bg = rgba(cs.backgroundColor);
        const masked = (cs.webkitMaskImage && cs.webkitMaskImage !== 'none') || (cs.maskImage && cs.maskImage !== 'none');
        const bi = cs.backgroundImage;
        if (imageBg(bi)) onPic = true;
        if (bg && bg[3] > .02) {
          if (masked) out.push('background-color:' + rgb(inkFlip(bg), bg[3]));            // an icon drawn with a mask
          else { const f = bgFlip(bg); if (f) out.push('background-color:' + rgb(f, bg[3]));
                 if (bg[3] > .5) { surface = f || bg.slice(0, 3); onPic = imageBg(bi); } }
        }
        if (bi !== 'none' && /gradient/.test(bi) && !/url\(/.test(bi))
          out.push('background-image:' + bi.replace(/rgba?\([^)]*\)|color\([^)]*\)|oklch\([^)]*\)|oklab\([^)]*\)/g, m => {
            const c = rgba(m), f = c && bgFlip(c); return f ? rgb(f, c[3]) : m; }));
        const fg = rgba(cs.color);
        if (fg && !onPic) {
          const want = Y(surface) > .35 ? fg.slice(0, 3) : inkFlip(fg);        // ink follows the surface it ends up on
          const f = fixInk(want, [surface], parseFloat(cs.fontSize) < 13 ? 5.2 : 4.8) || want;
          if (f[0] !== fg[0] || f[1] !== fg[1] || f[2] !== fg[2]) out.push('color:' + rgb(f, fg[3]));
        }
        for (const side of ['top', 'right', 'bottom', 'left']) {
          if (!parseFloat(cs.getPropertyValue(`border-${side}-width`))) continue;
          const c = rgba(cs.getPropertyValue(`border-${side}-color`)), f = c && bgFlip(c);
          if (f) out.push(`border-${side}-color:` + rgb(f, c[3]));
        }
        if (el instanceof SVGElement && !pseudo) {
          for (const p of ['fill', 'stroke']) { const c = rgba(cs.getPropertyValue(p)); if (c && toLab(c)[0] < .3 && Y(surface) < .35) out.push(p + ':' + rgb(flip(c), c[3])); }
        }
        return {css: out.join(';'), surface, onPic};
      };
      const hasPseudo = (el, p) => { const c = getComputedStyle(el, p).content; return c && c !== 'none' && c !== 'normal'; };
      // Pseudo-elements: asking for them is the slow part, so ask once per kind of element (tag + class).
      const pseudoKinds = el => {
        const key = el.tagName + '.' + (typeof el.className === 'string' ? el.className : '');
        let v = D.pseudo.get(key);
        if (v === undefined) { v = (hasPseudo(el, '::before') ? 1 : 0) | (hasPseudo(el, '::after') ? 2 : 0); D.pseudo.set(key, v); }
        return v;
      };
      const mark = (el, attr, body) => { const id = ruleId(body); if (el.getAttribute(attr) !== String(id)) el.setAttribute(attr, id); };
      // Walks a subtree top-down, so each element knows the surface under it without looking back up.
      const walk = (root, under, pic) => {
        const stack = [[root, under, pic, false]]; let n = 0;
        while (stack.length) {
          const [el, u, p, overMedia] = stack.pop();
          if (MEDIA.test(el.tagName) && el.tagName !== 'svg') continue;
          n++;
          for (const a of ['data-cam-dk', 'data-cam-dkb', 'data-cam-dka']) if (el.hasAttribute(a)) el.removeAttribute(a);
          const cs = getComputedStyle(el);
          const onPic = p || (overMedia && (cs.position === 'absolute' || cs.position === 'fixed'));
          const r = look(cs, el, u, onPic, false);
          if (r.css) mark(el, 'data-cam-dk', r.css);
          const pk = pseudoKinds(el);
          if (pk & 1) { const b = look(getComputedStyle(el, '::before'), el, r.surface, r.onPic, true).css; if (b) mark(el, 'data-cam-dkb', b); }
          if (pk & 2) { const b = look(getComputedStyle(el, '::after'), el, r.surface, r.onPic, true).css; if (b) mark(el, 'data-cam-dka', b); }
          let media = false;
          for (let c = el.firstElementChild; c; c = c.nextElementSibling)
            if (/^(IMG|PICTURE|VIDEO)$/.test(c.tagName) && c.offsetWidth * c.offsetHeight > 4000) { media = true; break; }
          for (let c = el.lastElementChild; c; c = c.previousElementSibling) stack.push([c, r.surface, r.onPic, media]);
        }
        return n;
      };
      const writeSheet = () => {
        if (!D.dirty) return; D.dirty = false;
        let s = `html:root{background-color:${rgb(D.page)}!important;color-scheme:dark}[data-cam-dk-logo]{filter:invert(.9) hue-rotate(180deg)!important}`;
        for (const [body, id] of D.rules) { const b = body.split(';').map(x => x + '!important').join(';');
          s += `[data-cam-dk="${id}"]{${b}}[data-cam-dkb="${id}"]::before,[data-cam-dka="${id}"]::after{${b}}`; }
        D.sheet.textContent = s;
      };
      // Logos drawn in dark ink on a light page get a light version (only pictures we're allowed to read).
      const logos = () => { let n = 0;
        for (const img of document.querySelectorAll('img:not([data-cam-dk-logo])')) {
          const hint = (img.alt + ' ' + img.className + ' ' + img.getAttribute('src') + ' ' + (img.parentElement && img.parentElement.className)).toLowerCase();
          if (!/logo|wordmark|brand/.test(hint) || !img.complete || !img.naturalWidth) continue;
          try {
            const W = 96, H = Math.max(8, Math.min(96, Math.round(96 * img.naturalHeight / img.naturalWidth)));
            const c = document.createElement('canvas'); c.width = W; c.height = H;
            const x = c.getContext('2d', {willReadFrequently: true}); x.drawImage(img, 0, 0, W, H);
            const d = x.getImageData(0, 0, W, H).data; let ink = 0, dark = 0, colour = 0;
            for (let i = 0; i < d.length; i += 4) { if (d[i + 3] < 128) continue; ink++;
              const lab = toLab([d[i], d[i + 1], d[i + 2]]); if (lab[0] < .45) dark++; if (chroma(lab) > .06) colour++; }
            if (ink > 12 && dark / ink > .6 && colour / ink < .15 && ink < W * H * .8) { img.setAttribute('data-cam-dk-logo', ''); n++; }
          } catch (e) {}
        }
        return n; };
      D.run = () => {
        const t0 = performance.now(), de = document.documentElement, body = document.body;
        const early = document.getElementById('cam-dark-early');
        if (!body) return;
        if (early) early.disabled = true;
        const meta = document.querySelector('meta[name="color-scheme"]');
        const scheme = ((meta && meta.content) || '') + ' ' + getComputedStyle(de).colorScheme;
        const bodyBg = rgba(getComputedStyle(body).backgroundColor) || rgba(getComputedStyle(de).backgroundColor) || [255, 255, 255, 1];
        const own = /dark/.test(scheme) || /only/.test(scheme) || Y(bodyBg) < .2;
        if (own) { if (early) early.remove(); post({kind: 'dark', host: location.hostname, needed: false}); return; }
        D.on = true; D.page = flip(bodyBg);
        D.sheet = document.getElementById('cam-dark') || Object.assign(document.createElement('style'), {id: 'cam-dark'});
        de.appendChild(D.sheet);
        const n = walk(body, D.page, false);
        D.dirty = true; writeSheet(); if (early) early.remove();
        const l = logos();
        D.ms = Math.round(performance.now() - t0);
        post({kind: 'dark', host: location.hostname, needed: true, ms: D.ms, elements: n, rules: D.rules.size, logos: l});
        // New and changed content, a frame at a time.
        let queue = new Set(), timer = 0;
        const flush = () => { timer = 0; const items = [...queue]; queue = new Set(); const t = performance.now();
          for (const el of items) { if (!el.isConnected) continue;
            let u = D.page, p = false;
            for (let a = el.parentElement; a; a = a.parentElement) { const cs = getComputedStyle(a); const c = rgba(cs.backgroundColor);
              if (imageBg(cs.backgroundImage)) { p = true; break; } if (c && c[3] > .5) { u = c.slice(0, 3); break; } }
            walk(el, u, p);
            if (performance.now() - t > 12) { items.slice(items.indexOf(el) + 1).forEach(x => queue.add(x)); break; } }
          writeSheet(); logos(); if (queue.size && !timer) timer = requestAnimationFrame(flush); };
        D.observer = new MutationObserver(list => {
          for (const m of list) {
            if (m.type === 'childList') m.addedNodes.forEach(x => { if (x.nodeType === 1) queue.add(x); });
            else if (m.target.nodeType === 1 && m.target !== D.sheet) queue.add(m.target);
          }
          if (queue.size && !timer) timer = requestAnimationFrame(flush);
        });
        D.observer.observe(body, {childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style']});
      };
      D.undo = () => { D.on = false; if (D.observer) D.observer.disconnect();
        for (const id of ['cam-dark', 'cam-dark-early']) document.getElementById(id)?.remove();
        document.querySelectorAll('[data-cam-dk],[data-cam-dkb],[data-cam-dka],[data-cam-dk-logo]').forEach(e => {
          e.removeAttribute('data-cam-dk'); e.removeAttribute('data-cam-dkb'); e.removeAttribute('data-cam-dka'); e.removeAttribute('data-cam-dk-logo'); });
        D.rules.clear(); D.pseudo.clear(); delete globalThis.__camDark; };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => D.run(), {once: true}); else D.run();
    })();
    """#

    // MARK: Glass Mode

    /// Glass Mode's settings for the page: how much of the page's own colour stays on the glass (`fill`), the darkest and
    /// lightest the glass can look behind it (`lo`, `hi`), and site polish rules.
    struct GlassConfig { var fill: Double; var lo: [Double]; var hi: [Double] }
    /// `lo`/`hi`: the darkest and lightest the frosted glass behind a clear page looks over pure black and pure white
    /// pictures behind the window (window glass 0–50 %), measured on macOS 27.3 with a little margin. The glass behind the
    /// page follows the page (dark site → dark glass), the window around it follows the app, so there are four cases.
    /// Frosted (not clear) glass on purpose: with clear glass, windows behind Cam could be read through a page.
    static var lightGlass = GlassConfig(fill: 0.1, lo: [190, 190, 190], hi: [255, 255, 255])     // light app, light page
    static var lightAppDarkPage = GlassConfig(fill: 0.3, lo: [120, 120, 120], hi: [165, 165, 166])
    static var darkGlass = GlassConfig(fill: 0.25, lo: [45, 45, 47], hi: [150, 150, 152])         // dark app, dark page
    static var darkAppLightPage = GlassConfig(fill: 0.1, lo: [165, 165, 165], hi: [225, 225, 226])
    /// The pair for the app's appearance: for a light page, for a dark page (the script picks by the page's colour).
    static func glassConfigs(appDark: Bool) -> (light: GlassConfig, dark: GlassConfig) {
        appDark ? (darkAppLightPage, darkGlass) : (lightGlass, lightAppDarkPage)
    }

    /// Clears the page background before the first paint on sites in Glass Mode (no flash, no frame of white).
    static func glassEarlyJS(hosts: [String]) -> String {
        "(() => { const H = \(jsArray(hosts)); const h = location.hostname.replace(/^www\\./, '');" +
        "if (!H.some(s => h === s || h.endsWith('.' + s))) return;" + #"""
          const s = document.createElement('style'); s.id = 'cam-glass-base';
          s.textContent = 'html:root:root,html:root>body{background-color:transparent!important;background-image:none!important}';
          (document.head || document.documentElement).appendChild(s);
          globalThis.__camGlassWanted = true;
        })();
        """#
    }

    /// Polish for the showcase sites: small, readable rules on top of the general engine.
    static let polishCSS: [String: String] = [
        // Hacker News: the table that carries the page is the page.
        "news.ycombinator.com": "#hnmain,#hnmain>tbody>tr>td{background-color:transparent!important}#hnmain>tbody>tr:first-child>td{background-color:rgba(255,102,0,.82)!important}",
        // Wikipedia: header, sidebar and tables as glass panes.
        "wikipedia.org": ".vector-header-container,.mw-header{background-color:transparent!important}.vector-sticky-header{-webkit-backdrop-filter:blur(24px) saturate(1.5)!important}",
        // GitHub: repository chrome lets the glass through.
        "github.com": ".AppHeader-localBar,.UnderlineNav,.Layout-sidebar{background-color:transparent!important}",
        // YouTube: masthead and guide on frosted glass.
        "youtube.com": "ytd-masthead #background,#masthead-container #background{opacity:0!important}tp-yt-app-drawer #contentContainer,ytd-mini-guide-renderer{background:transparent!important}",
        // Reddit: feed column and sidebars clear.
        "reddit.com": "shreddit-app,.main-container,#main-content,reddit-header-large{background-color:transparent!important}",
        // X: timeline column and sidebars clear.
        "x.com": "[data-testid=primaryColumn],[data-testid=sidebarColumn]>div,header[role=banner]>div>div>div{background-color:transparent!important}",
        // ChatGPT: thread and sidebar as glass.
        "chatgpt.com": "main,#thread,[data-testid=conversation-turn],.bg-token-main-surface-primary,.bg-token-sidebar-surface-primary{background-color:transparent!important}",
        // Notion: page and sidebar.
        "notion.so": ".notion-frame,.notion-scroller,.notion-sidebar,.notion-app-inner{background:transparent!important}",
        "notion.com": ".notion-frame,.notion-scroller,.notion-sidebar,.notion-app-inner{background:transparent!important}",
    ]

    /// Turns the page's background into glass, then makes sure every line of text is still easy to read.
    static func glassJS(_ c: (light: GlassConfig, dark: GlassConfig), now: Bool = false) -> String {
        let polish = polishCSS.map { "[\(jsString($0.key)), \(jsString($0.value))]" }.joined(separator: ",")
        func cfg(_ g: GlassConfig) -> String { "{fill: \(g.fill), lo: \(jsArray(g.lo)), hi: \(jsArray(g.hi))}" }
        return "(() => { const CFGS = {L: \(cfg(c.light)), D: \(cfg(c.dark))}; const POLISH = new Map([\(polish)]);" + #"""
      const K = globalThis.__cam; if (!K) return;
      if (!globalThis.__camGlassWanted && !\#(now)) return;
      globalThis.__camGlassWanted = true;
      const {rgba, toLab, toRgb, Y, CR, mix, same, fixInk, MEDIA, POP, hasText, imageBg, post} = K;
      const prev = globalThis.__camGlass; if (prev) prev.undo(true);
      const G = globalThis.__camGlass = {on: true, observer: null};
      const de = document.documentElement;
      const style = id => document.getElementById(id) || de.appendChild(Object.assign(document.createElement('style'), {id}));
      const rgb = (c, a) => a == null || a >= .999 ? `rgb(${c[0]},${c[1]},${c[2]})` : `rgba(${c[0]},${c[1]},${c[2]},${+a.toFixed(3)})`;
      G.run = () => {
        const t0 = performance.now(); const body = document.body; if (!body) return;
        const base = style('cam-glass-base');
        base.textContent = 'html:root:root,html:root>body{background-color:transparent!important;background-image:none!important}';
        const marks = style('cam-glass'), ink = style('cam-glass-ink');
        const vw = innerWidth, vh = innerHeight;
        // 1. Find: the surface under 25 points of the view, read with Glass Mode's own rules off.
        const surfaceAt = (x, y) => { for (const el of document.elementsFromPoint(x, y)) {
            if (MEDIA.test(el.tagName)) return null;
            const cs = getComputedStyle(el); if (imageBg(cs.backgroundImage)) return null;
            const c = rgba(cs.backgroundColor); if (c && c[3] >= .5) return {el, c};
          } return null; };
        const pts = []; for (let i = 1; i <= 5; i++) for (let j = 1; j <= 5; j++) pts.push([vw * (i - .5) / 5, vh * (j - .5) / 5]);
        base.disabled = true; marks.disabled = true; ink.disabled = true;
        const tally = [];
        for (const [x, y] of pts) { const s = surfaceAt(x, y); if (!s) continue;
          const t = tally.find(t => same(t.c, s.c)); t ? t.n++ : tally.push({c: s.c, n: 1}); }
        tally.sort((a, b) => b.n - a.n);
        const page = tally.length ? tally[0].c.slice(0, 3) : (Y(rgba(getComputedStyle(de).color) || [0, 0, 0]) > .5 ? [28, 28, 31] : [255, 255, 255]);
        base.disabled = false; marks.disabled = false; ink.disabled = false;
        G.page = page;
        const CFG = Y(page) < .25 ? CFGS.D : CFGS.L;           // dark page → dark glass behind it
        const host = location.hostname.replace(/^www\./, '');
        const polish = [...POLISH].filter(([k]) => host === k || host.endsWith('.' + k)).map(([, v]) => v).join('');
        const P = rgb(page);
        marks.textContent = polish +
          '[data-cam-glass=clear]{background-color:transparent!important}' +
          `[data-cam-glass=frost]{background-color:${rgb(page, .55)}!important;-webkit-backdrop-filter:blur(28px) saturate(1.6)!important;backdrop-filter:blur(28px) saturate(1.6)!important}` +
          `[data-cam-glass=soft]{background-color:${rgb(page, .6)}!important}` +
          `[data-cam-glass=heal]{background-color:${rgb(page, .88)}!important}`;
        // 2. Mark: page-coloured surfaces turn clear a layer at a time; pinned bars frost; small cards stay soft.
        let clear = 0, frost = 0, soft = 0;
        for (let pass = 0; pass < 6; pass++) { let changed = false;
          for (const [x, y] of pts) { const s = surfaceAt(x, y);
            if (!s || !same(s.c, page) || s.el.closest(POP) || s.el.dataset.camGlass) continue;
            const r = s.el.getBoundingClientRect(), cs = getComputedStyle(s.el);
            const pinned = cs.position === 'fixed' || cs.position === 'sticky';
            if (pinned && r.width >= vw * .5 && r.height < vh * .3) { s.el.dataset.camGlass = 'frost'; frost++; }
            else if (r.width * r.height >= vw * vh * .12 || r.width >= vw * .6) { s.el.dataset.camGlass = 'clear'; clear++; }
            else { s.el.dataset.camGlass = 'soft'; soft++; }
            changed = true; }
          if (!changed) break; }
        for (const el of document.querySelectorAll('header,nav,[role=banner],[role=navigation]')) {
          if (el.dataset.camGlass || el.closest(POP)) continue;
          const cs = getComputedStyle(el), c = rgba(cs.backgroundColor);
          if (c && c[3] >= .5 && same(c, page) && (cs.position === 'fixed' || cs.position === 'sticky')) { el.dataset.camGlass = 'frost'; frost++; } }
        // How much of the page's colour the glass needs: as little as lets its main text colours reach 4.8:1 (after ink fixing).
        const tc = []; { const w = document.createTreeWalker(body, NodeFilter.SHOW_TEXT); let k = 0;
          while (k < 300 && w.nextNode()) { const nd = w.currentNode, len = nd.data.trim().length; if (len < 2) continue;
            const el = nd.parentElement; if (!el) continue; const r = el.getBoundingClientRect(); if (r.bottom < 0 || r.top > vh || r.width < 4) continue;
            k++; const c = rgba(getComputedStyle(el).color); if (!c) continue;
            const t = tc.find(t => same(t.c, c)); t ? t.n += len : tc.push({c: c.slice(0, 3), n: len}); } }
        tc.sort((a, b) => b.n - a.n);
        const total = tc.reduce((s, t) => s + t.n, 0); let acc = 0; const main = [];
        for (const t of tc) { main.push(t.c); acc += t.n; if (acc >= total * .9) break; }
        let fill = CFG.fill;
        const fixable = f => { const b = [mix(page, f, CFG.lo), mix(page, f, CFG.hi)]; return main.every(c => fixInk(c, b, 4.8)); };
        while (fill < .9 && !fixable(fill)) fill = Math.min(.9, fill + .05);
        G.fill = +fill.toFixed(2);
        post({kind: 'glassFill', fill: G.fill});
        // 3–4. Check every line of text against the darkest and lightest the glass can be, and fix the ink if needed.
        const glassLo = mix(page, fill, CFG.lo), glassHi = mix(page, fill, CFG.hi);
        G.inks = new Map(); G.fixed = 0; G.healed = 0;
        // Text on a picture, a gradient or a video (also a caption laid over a photo next to it) keeps the site's ink.
        const heal = root => {
          const stack = [[root, [glassLo, glassHi], false, false]];
          while (stack.length) {
            const [el, bgs, pic, overMedia] = stack.pop();
            if (MEDIA.test(el.tagName)) continue;
            if (el.matches(POP) && el !== root) continue;           // dialogs, menus, popovers keep their own colours
            const cs = getComputedStyle(el);
            const painted = cs.backgroundImage !== 'none';
            let under = bgs, onPic = pic || painted || (overMedia && (cs.position === 'absolute' || cs.position === 'fixed'));
            const c = rgba(cs.backgroundColor);
            if (c && c[3] > .02) { under = c[3] >= .98 ? [c.slice(0, 3)] : bgs.map(b => mix(c, c[3], b)); if (c[3] >= .98 && !painted) onPic = false; }
            if (!onPic && hasText(el) && cs.visibility !== 'hidden') {
              const fg = rgba(cs.color);
              if (fg) { const orig = fg.slice(0, 3), f = fixInk(orig, under, parseFloat(cs.fontSize) < 13 ? 5.2 : 4.8);
                if (!f) { const s = el.closest('[data-cam-glass=clear],[data-cam-glass=soft]') || el; s.dataset.camGlass = 'heal'; G.healed++; }
                else if (f !== orig) { const key = rgb(f, fg[3]); let id = G.inks.get(key);
                  if (id === undefined) { id = G.inks.size; G.inks.set(key, id); }
                  el.setAttribute('data-cam-ink', id); G.fixed++; } } }
            let media = false;
            for (let k = el.firstElementChild; k; k = k.nextElementSibling)
              if (/^(IMG|PICTURE|VIDEO|CANVAS)$/.test(k.tagName) && k.offsetWidth * k.offsetHeight > 4000) { media = true; break; }
            for (let k = el.lastElementChild; k; k = k.previousElementSibling) stack.push([k, under, onPic, media]);
          }
          let s = ''; for (const [key, id] of G.inks) s += `[data-cam-ink="${id}"]{color:${key}!important}`;
          ink.textContent = s;
        };
        heal(body);
        if (G.healed) heal(body);           // surfaces given back their colour: check their text once more
        G.ms = Math.round(performance.now() - t0);
        post({kind: 'glass', host: location.hostname, page, fill: G.fill, clear, frost, soft, fixed: G.fixed, healed: G.healed, ms: G.ms});
        // Content that arrives later: same checks, a frame at a time. A new page in a web app: start over.
        let queue = new Set(), timer = 0, href = location.href;
        const flush = () => { timer = 0;
          if (location.href !== href) { href = location.href; queue.clear(); G.run(); return; }
          const items = [...queue]; queue = new Set();
          for (const el of items) if (el.isConnected) heal(el);
        };
        G.observer = new MutationObserver(list => {
          for (const m of list) m.addedNodes.forEach(x => { if (x.nodeType === 1 && !x.id?.startsWith('cam-glass')) queue.add(x); });
          if (queue.size && !timer) timer = setTimeout(flush, 120);
        });
        G.observer.observe(body, {childList: true, subtree: true});
      };
      G.undo = keepGlobal => { G.on = false; if (G.observer) G.observer.disconnect();
        for (const id of ['cam-glass-base', 'cam-glass', 'cam-glass-ink']) document.getElementById(id)?.remove();
        document.querySelectorAll('[data-cam-glass],[data-cam-ink]').forEach(e => { e.removeAttribute('data-cam-glass'); e.removeAttribute('data-cam-ink'); });
        if (!keepGlobal) delete globalThis.__camGlass; };
      const start = () => { if (globalThis.__camDark && document.getElementById('cam-dark-early')) return setTimeout(start, 16); G.run(); };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, {once: true}); else start();
    })();
    """#
    }

    static let glassOffJS = "globalThis.__camGlassWanted = false; globalThis.__camGlass && globalThis.__camGlass.undo();"
    static let darkOffJS = "globalThis.__camDark && globalThis.__camDark.undo();"

    // MARK: helpers

    static func jsString(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: d, as: UTF8.self).dropFirst().dropLast())
    }
    static func jsArray(_ a: [String]) -> String { "[" + a.map(jsString).joined(separator: ",") + "]" }
    static func jsArray(_ a: [Double]) -> String { "[" + a.map { String(format: "%.1f", $0) }.joined(separator: ",") + "]" }
}

/// The sites in Glass Mode and the sites known to need darkening, kept between launches.
@MainActor final class LookMemory {
    static let shared = LookMemory()
    private let d = UserDefaults.standard
    /// Sites (registrable domain, "www." dropped) you turned Glass Mode on for.
    private(set) var glassSites: Set<String>
    /// Hosts seen to need adaptive dark: they start dark before the first paint next time.
    private(set) var darkHosts: [String]
    private init() {
        glassSites = Set(d.stringArray(forKey: "glassSites") ?? [])
        darkHosts = d.stringArray(forKey: "adaptiveDarkHosts") ?? []
    }
    static func site(_ host: String) -> String { Vault.site(host) }
    func glass(_ host: String?) -> Bool { host.map { glassSites.contains(Self.site($0)) } ?? false }
    func setGlass(_ on: Bool, host: String) {
        let s = Self.site(host)
        if on { glassSites.insert(s) } else { glassSites.remove(s) }
        d.set(Array(glassSites).sorted(), forKey: "glassSites")
    }
    /// Returns true when the list changed (the early script must be rebuilt).
    @discardableResult func noteDark(_ host: String, needed: Bool) -> Bool {
        let had = darkHosts.contains(host)
        if needed == had { return false }
        if needed { darkHosts.insert(host, at: 0); if darkHosts.count > 400 { darkHosts.removeLast() } }
        else { darkHosts.removeAll { $0 == host } }
        d.set(darkHosts, forKey: "adaptiveDarkHosts")
        return true
    }
}

/// Results the page scripts send back: the page's colour for the glass behind it, and what to start dark next time.
final class LookMessageHandler: NSObject, WKScriptMessageHandler {
    weak var model: BrowserModel?
    init(model: BrowserModel) { self.model = model }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let m = message.body as? [String: Any], let kind = m["kind"] as? String else { return }
        let webView = message.webView
        MainActor.assumeIsolated {
            guard let model, let webView, let tab = model.tab(for: webView) else { return }
            switch kind {
            case "dark":
                if let host = m["host"] as? String, LookMemory.shared.noteDark(host, needed: m["needed"] as? Bool ?? false) {
                    model.installUserScripts()
                }
                tab.lookReport["dark"] = m
            case "glassFill":
                if tab.glassOn, let f = m["fill"] as? Double { tab.glassFill = min(0.9, max(0, f)) }
            case "glass":
                guard tab.glassOn, let p = m["page"] as? [Double], p.count == 3 else { return }
                tab.glassPageColor = NSColor(srgbRed: p[0] / 255, green: p[1] / 255, blue: p[2] / 255, alpha: 1)
                tab.pageColor = tab.glassPageColor
                tab.lookReport["glass"] = m
            default: break
            }
        }
    }
}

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
    /// `lo`/`hi`: the darkest and lightest the window's glass looks behind a clear page, over pure black and pure white
    /// behind the window (Cam's default glass), measured on macOS 27.3. The page sits straight on the window's glass,
    /// the same glass as the sidebar, with a wash of the page's own tone over it (`fill`, raised when text needs it).
    static var lightGlass = GlassConfig(fill: 0.1, lo: [192, 192, 192], hi: [255, 255, 255])       // light app, light page
    static var lightAppDarkPage = GlassConfig(fill: 0.35, lo: [192, 192, 192], hi: [255, 255, 255])
    static var darkGlass = GlassConfig(fill: 0.2, lo: [60, 60, 62], hi: [150, 150, 152])            // dark app, dark page
    static var darkAppLightPage = GlassConfig(fill: 0.35, lo: [60, 60, 62], hi: [150, 150, 152])
    /// The pair for the app's appearance: for a light page, for a dark page (the script picks by the page's colour).
    static func glassConfigs(appDark: Bool, opacity: Double = 0.5) -> (light: GlassConfig, dark: GlassConfig) {
        var (l, d) = appDark ? (darkAppLightPage, darkGlass) : (lightGlass, lightAppDarkPage)
        let r = windowGlassRange(appDark: appDark, opacity: opacity)
        l.lo = r.lo; l.hi = r.hi; d.lo = r.lo; d.hi = r.hi
        // The clearer the window's glass, the more of what's behind the window comes through as it is (a dark photo
        // under a light page): the page's own tone washes over it more, from the default setting down to fully clear.
        let floor = 0.4 * (1 - min(1, max(0, opacity) / 0.5))
        l.fill = max(l.fill, floor); d.fill = max(d.fill, floor)
        return (l, d)
    }
    /// The darkest and lightest the window's glass looks at the user's glass setting (0 clear … 1 solid), over black and
    /// white behind the window. Measured on macOS 27.3 at 0, .25, .5, .75 and 1 (linear within 5 levels), plus a margin.
    static func windowGlassRange(appDark: Bool, opacity: Double) -> (lo: [Double], hi: [Double]) {
        let o = min(1, max(0, opacity))
        let lo = appDark ? 47 + 37 * o : 127 + 128 * o
        let hi = appDark ? 201 - 117 * o : 255
        let margin = 6 + 30 * (1 - min(1, o / 0.5))          // clear glass follows the picture behind it more closely
        let a = max(0, lo - margin), b = min(255, hi + margin)
        return ([a, a, a + 2], [b, b, min(255, b + 1)])
    }

    /// Clears the page background before the first paint on sites in Glass Mode (no flash, no frame of white).
    static func glassEarlyJS(hosts: [String]) -> String {
        "(() => { const H = \(jsArray(hosts)); const h = location.hostname.replace(/^www\\./, '');" +
        "if (!H.some(s => h === s || h.endsWith('.' + s))) return;" + #"""
          const SH = globalThis.__camSheets || (globalThis.__camSheets = {});
          const sh = new CSSStyleSheet(); sh.replaceSync('html:root:root,html:root>body{background-color:transparent!important;background-image:none!important}');
          document.adoptedStyleSheets = [...document.adoptedStyleSheets, sh];
          SH['cam-glass-base'] = {sh, set textContent(t) { sh.replaceSync(t); }, get disabled() { return sh.disabled; }, set disabled(v) { sh.disabled = v; },
            remove() { document.adoptedStyleSheets = document.adoptedStyleSheets.filter(x => x !== sh); delete SH['cam-glass-base']; }};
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
      const {rgba, toLab, toRgb, Y, CR, chroma, mix, same, fixInk, MEDIA, POP, hasText, imageBg, post} = K;
      const prev = globalThis.__camGlass; if (prev) prev.undo(true);
      const G = globalThis.__camGlass = {on: true, observer: null};
      const de = document.documentElement;
      const SH = globalThis.__camSheets || (globalThis.__camSheets = {});
      // Constructed style sheets, not <style> elements: a strict content security policy (Gmail and other Google
      // pages) blocks injected <style>, but not these.
      const style = id => { let w = SH[id]; if (!w) { const sh = new CSSStyleSheet();
          document.adoptedStyleSheets = [...document.adoptedStyleSheets, sh];
          w = SH[id] = {sh, set textContent(t) { sh.replaceSync(t); }, get disabled() { return sh.disabled; }, set disabled(v) { sh.disabled = v; },
            remove() { document.adoptedStyleSheets = document.adoptedStyleSheets.filter(x => x !== sh); delete SH[id]; }}; }
        else if (!document.adoptedStyleSheets.includes(w.sh)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, w.sh];
        return w; };
      // A short cross-fade when Glass Mode is turned on or off by hand (not on page load, not with Reduce Motion).
      const fade = () => { if (matchMedia('(prefers-reduced-motion: reduce)').matches) return; const f = style('cam-glass-fade');
        f.textContent = '*,*::before,*::after{transition:background-color .32s ease,color .32s ease,box-shadow .32s ease!important}';
        setTimeout(() => SH['cam-glass-fade'] && SH['cam-glass-fade'].remove(), 460); };
      const rgb = (c, a) => a == null || a >= .999 ? `rgb(${c[0]},${c[1]},${c[2]})` : `rgba(${c[0]},${c[1]},${c[2]},${+a.toFixed(3)})`;
      G.run = () => {
        if (!G.on || globalThis.__camGlass !== G) return;           // an engine that was undone or replaced never runs
        const t0 = performance.now(); const body = document.body; if (!body) return;
        // A page opened behind another tab has no size yet: surfaces can't be told apart, so wait for one.
        if (!innerWidth || !innerHeight) { if (!G.waitSize) { G.waitSize = true;
            addEventListener('resize', () => { G.waitSize = false; if (innerWidth && innerHeight) G.run(); }, {once: true}); } return; }
        // Starting over (new page in a web app, theme switch): drop the last run's watchers and marks first.
        if (G.observer) G.observer.disconnect(); if (G.theme) G.theme.disconnect(); if (G.bodyWatch) G.bodyWatch.disconnect();
        if (G.panes) document.querySelectorAll('[data-cam-pane],[data-cam-glass],[data-cam-ink],[data-cam-sheet]').forEach(e => { e.removeAttribute('data-cam-pane'); e.removeAttribute('data-cam-glass'); e.removeAttribute('data-cam-ink'); e.removeAttribute('data-cam-sheet'); });
        G.fixedEls = new Set(); G.sheets = []; G.hiddenSeen = 0;
        if (G.io) G.io.disconnect();
        G.io = new IntersectionObserver(list => { for (const e of list) if (e.isIntersecting || e.target.getClientRects().length) { G.io.unobserve(e.target); G.appear && G.appear(e.target); } });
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
        // 2. Glass, layer by layer, like a widget on the desktop: one glass under everything, every flat surface of the
        // site (page, columns, cards, bars, menus) a pane of it. The page itself goes clear; bigger panes stay faint,
        // smaller ones a little denser, things that float over others denser still and frosted, fields solid enough
        // to type in. Photos, gradients, video and small coloured controls (brand buttons, badges) stay as drawn.
        const FIELD = 'input:not([type=hidden]):not([type=checkbox]):not([type=radio]),textarea,select,[contenteditable=true],[role=textbox],[role=searchbox],[role=combobox]';
        const floats = el => { const r = el.getBoundingClientRect();
          if (r.width * r.height < 2000 || r.bottom < 0 || r.top > vh || r.right < 0 || r.left > vw) return false;
          const list = document.elementsFromPoint(Math.min(vw - 1, Math.max(0, r.left + r.width / 2)), Math.min(vh - 1, Math.max(0, r.top + r.height / 2)));
          const i = list.indexOf(el); if (i < 0) return false;
          for (const e of list.slice(i + 1)) { if (e === de || e === body) break; if (!e.contains(el)) return true; }
          return false; };
        const VA = vw * vh;
        G.panes = new Map();                     // rule text → id, written once per colour and tier
        const PANE = {page: [0, 0], wide: [.12, 0], card: [.22, 0], bar: [.42, 22], float: [.9, 26], field: [.66, 0]};
        let blurs = 0;                           // frosted panes cost a blur each frame they move: a few at most
        // Floating sheets (cookie, sign-up, donation, ad notices, menus): dialog roles and open popovers; any fixed box
        // of real size, or with a shadow; and every surface inside a full-screen fixed layer (the dimmed backdrop
        // whose card is often position: static). Sheets added after load go through the same walk.
        const modal = el => { try { return el.matches(':modal'); } catch (e) { return false; } };
        const popOpen = el => { try { return el.matches(':popover-open'); } catch (e) { return false; } };
        const paneOf = (el, cs, c, inSheet) => {
          const r = el.getBoundingClientRect(), area = r.width * r.height;
          if (el.matches(FIELD)) return 'field';
          // The browser's top layer (popover menus, modal dialogs) is drawn apart from the page: glass rules there
          // come out black or not at all, so those keep the site's own look.
          if (el.hasAttribute('popover') || popOpen(el) || (el.tagName === 'DIALOG' && modal(el))) return null;
          if (inSheet || el.matches(POP)) return 'float';
          const pos = cs.position;
          if (pos === 'fixed' && !(r.width >= vw * .5 && r.height < vh * .3) && ((r.width >= 200 && r.height >= 80) || cs.boxShadow !== 'none')) return 'float';
          if (pos === 'absolute' && +cs.zIndex > 0 && area < VA * .9 && ((area > VA * .04 && floats(el)) || (cs.boxShadow !== 'none' && r.width >= 120 && r.height >= 60))) return 'float';
          if ((pos === 'fixed' || pos === 'sticky') && r.width >= vw * .5 && r.height < vh * .3) return 'bar';
          if (chroma(toLab(c)) > .09 && area < VA * .06) return null;               // a coloured control or badge: as drawn
          if (area >= VA * .5 || (r.width >= vw * .9 && r.height >= vh * .5)) return same(c, page) ? 'page' : 'wide';
          if (area >= VA * .08 || r.width >= vw * .6) return 'wide';
          return 'card';
        };
        // Cards stand apart by a 1 px edge light, like Apple's glass, not by more colour; a card inside a pane adds
        // little of its own, so nested panes don't stack up to an opaque block.
        const EDGE = Y(page) < .25 ? 'rgba(255,255,255,.12)' : 'rgba(255,255,255,.45)';
        G.fixedEls = G.fixedEls || [];
        const setPane = (el, c, kind, nested, shadow, keepOwn) => {
          let [a, blur] = PANE[kind];
          if (nested && (kind === 'card' || kind === 'wide')) a = kind === 'card' ? .1 : .05;
          // A surface far from the glass (a dark section on light glass, a light one on dark glass, a brand colour)
          // keeps most of its colour: it turns into tinted glass, and the text drawn for it still reads.
          const gY = (Y(glassLo) + Y(glassHi)) / 2;
          if (kind !== 'page' && (Math.abs(Y(c) - gY) > .35 || chroma(toLab(c)) > .09)) a = Math.max(a, .82);
          if (blur && el.dataset.camGlass !== kind && ++blurs > 6) { blur = 0; a = Math.min(.9, a + .14); }
          const alpha = keepOwn ? c[3] : Math.min(c[3], a);
          G.writes.push([el, c.slice(0, 3), kind, alpha, blur, kind === 'card' && shadow === 'none']);
          return alpha; };
        G.writes = [];
        // Written after the walk, so reads and writes never interleave. Blur makes a containing block, which would
        // pin a fixed menu or dialog inside to the bar: such a pane gets a denser colour instead of blur.
        const applyWrites = () => {
          for (const [el, c, kind, a0, blur0, edge] of G.writes) {
            let a = a0, blur = blur0;
            if (blur && [...G.fixedEls].some(f => f !== el && f.isConnected && el.contains(f))) { blur = 0; a = Math.min(.9, a + .14); }
            let rule = `background-color:${rgb(c, a)}!important`;
            if (blur) rule += `;-webkit-backdrop-filter:blur(${blur}px) saturate(1.5)!important;backdrop-filter:blur(${blur}px) saturate(1.5)!important`;
            if (edge) rule += `;box-shadow:inset 0 0 0 1px ${EDGE}!important`;
            let id = G.panes.get(rule); if (id === undefined) { id = G.panes.size; G.panes.set(rule, id); }
            el.setAttribute('data-cam-pane', id); el.dataset.camGlass = kind; }
          for (const e of G.sheets) if (!e.dataset.camSheet) e.dataset.camSheet = '1';
          G.writes = []; };
        // Style sheets change only when a new rule appears: any rewrite makes WebKit restyle the whole page.
        let panesOut = -1;
        const writePanes = () => { if (G.panes.size === panesOut) return; panesOut = G.panes.size;
          let t = polish; for (const [rule, id] of G.panes) t += `[data-cam-pane="${id}"]{${rule}}`; marks.textContent = t; };
        // How much of the page's own tone washes over the glass under the page: the least that lets the page's main
        // text colours reach 4.8:1 (after ink fixing) over the darkest and lightest the window glass can be.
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
        let glassLo = mix(page, fill, CFG.lo), glassHi = mix(page, fill, CFG.hi);
        // More of the page's tone on the glass (asked by the pixel check when text on the glass itself can't be fixed).
        G.setFill = f => { G.fill = +f.toFixed(2); glassLo = mix(page, G.fill, CFG.lo); glassHi = mix(page, G.fill, CFG.hi); };
        G.inks = new Map(); G.fixed = 0; G.healed = 0; let clear = 0, frost = 0, soft = 0;
        G.layers = [];
        const layered = el => {
          const r = el.getBoundingClientRect(); if (!r.width || !r.height) return false;
          const x = r.left + r.width / 2 + scrollX, y = r.top + Math.min(r.height / 2, 12) + scrollY;
          for (const [L, q] of G.layers)
            if (L.isConnected && x >= q.left && x <= q.right && y >= q.top && y <= q.bottom && !L.contains(el) && !el.contains(L)) return true;
          return false;
        };
        G.orig = new WeakMap();                 // the site's own ink of every element Glass Mode re-inked
        const setInk = (el, f, fg) => { if (!G.orig.has(el)) G.orig.set(el, fg); const key = rgb(f, fg[3]); let id = G.inks.get(key);
          if (id === undefined) { id = G.inks.size; G.inks.set(key, id); } el.setAttribute('data-cam-ink', id); };
        let inksOut = -1;
        const writeInk = () => { if (G.inks.size === inksOut) return; inksOut = G.inks.size;
          let s = ''; for (const [key, id] of G.inks) s += `[data-cam-ink="${id}"]{color:${key}!important}`; ink.textContent = s; };
        const addLayer = el => { const q = el.getBoundingClientRect(); if (G.layers.length > 500) G.layers = G.layers.filter(l => l[0].isConnected).slice(-300); if (q.width * q.height > 4000) G.layers.push([el, {left: q.left + scrollX, right: q.right + scrollX, top: q.top + scrollY, bottom: q.bottom + scrollY}]); };
        // One walk, resumable: `heal(root)` starts it, `heal(null, stack)` goes on; it stops after `budget` ms and
        // returns what's left, so new content is handled a few milliseconds per frame.
        // Nothing of the page is drawn under this layer (only <body>/<html>), or it sits below the normal flow.
        const underAll = el => { const cs = getComputedStyle(el); if (+cs.zIndex < 0) return true;
          const l = document.elementsFromPoint(vw / 2, vh / 2), i = l.indexOf(el);
          if (i < 0) return (+cs.zIndex || 0) <= 0 && cs.pointerEvents === 'none';
          // Whatever lies under it is its own wrapper or paints nothing.
          return l.slice(i + 1).every(e => { if (e === body || e === de || e.contains(el)) return true;
            const s = getComputedStyle(e), c = rgba(s.backgroundColor); return (!c || c[3] < .05) && s.backgroundImage === 'none'; }); };
        // What a node added later stands on: its ancestors' surfaces, top down (a label inside a brand button or over
        // a photo is not text on bare glass).
        const startState = root => { let under = [glassLo, glassHi], pic = false; const chain = [];
          for (let a = root.parentElement; a && a !== body && a !== de; a = a.parentElement) chain.push(a);
          for (let i = chain.length - 1; i >= 0; i--) { const a = chain[i], cs = getComputedStyle(a);
            if (cs.backgroundImage !== 'none' || MEDIA.test(a.tagName)) { pic = true; continue; }
            const c = rgba(cs.backgroundColor);
            if (c && c[3] > .02) { under = c[3] >= .98 ? [c.slice(0, 3)] : under.map(b => mix(c, c[3], b)); if (c[3] >= .6) pic = false; } }
          return [under, pic]; };
        const heal = (root, rest, budget = Infinity) => {
          const cands = [], t0 = performance.now();
          const sheetOf = e => { for (let a = e; a && a !== body; a = a.parentElement) { if (a.dataset.camSheet) return true; } return false; };
          const stack = rest || [[root, ...startState(root), false, !!(root.parentElement && root.parentElement.closest('[data-cam-pane]')), sheetOf(root)]];
          while (stack.length) {
            if (performance.now() - t0 > budget) break;
            const [el, bgs, pic, overMedia, inPane, inSheet0] = stack.pop();
            if (MEDIA.test(el.tagName)) { addLayer(el); continue; }
            if (el.tagName === 'svg') continue;
            const cs = getComputedStyle(el);
            // Not shown yet (a menu, sheet or panel the site keeps ready): looked at when it appears, with its real
            // size and place, instead of guessing now.
            if (cs.display === 'none') { if (el.firstChild && !/^(SCRIPT|STYLE|TEMPLATE|NOSCRIPT|LINK|META)$/.test(el.tagName) && G.hiddenSeen < 600) { G.hiddenSeen++; G.io.observe(el); } continue; }
            const painted = cs.backgroundImage !== 'none';
            if (cs.position === 'fixed') { if (G.fixedEls.size > 300) G.fixedEls = new Set([...G.fixedEls].filter(f => f.isConnected)); G.fixedEls.add(el); }
            let inSheet = inSheet0;
            // A fixed layer over the whole view is one of two things. Solid and under everything: the page's own
            // background (Gmail paints its page that way), which turns to glass like any page. Otherwise: a sheet's
            // backdrop (a dimming scrim), which stays as drawn together with the card inside it.
            let backdrop = false;
            if (cs.position === 'fixed' && cs.visibility !== 'hidden' && +cs.opacity > .05) { const q = el.getBoundingClientRect();
              if (q.width * q.height >= VA * .7) { const c0 = rgba(cs.backgroundColor), solid = c0 && c0[3] >= .95 && cs.backgroundImage === 'none';
                const paints = (c0 && c0[3] > .05) || cs.backgroundImage !== 'none' || (cs.backdropFilter || cs.webkitBackdropFilter || 'none') !== 'none';
                if (solid && underAll(el)) backdrop = true;                  // the page's own background
                else if (paints && !inSheet) { inSheet = true; G.sheets.push(el); }   // a scrim; a clear wrapper is neither
              } }
            let under = bgs, onPic = pic || painted || (overMedia && (cs.position === 'absolute' || cs.position === 'fixed')), paned = inPane;
            const c = rgba(cs.backgroundColor);
            if (painted) addLayer(el);
            if (c && c[3] > .02 && !painted && el !== body) {
              let kind = backdrop ? (same(c, page) || Math.abs(Y(c) - Y(page)) < .08 ? 'page' : 'wide')
                : el.dataset.camGlass && Object.hasOwn(PANE, el.dataset.camGlass) ? el.dataset.camGlass : paneOf(el, cs, c, inSheet && !G.sheets.includes(el));
              if (backdrop) inSheet = false;                        // what sits on the page background is page content
              // A full-screen dimming layer itself stays as drawn: it's the site's own backdrop.
              if (kind && G.sheets.includes(el)) kind = null;
              // The site's own see-through bars and frosted layers (35-95 % opaque, pinned or with a blur of their
              // own) never get thinner than the site drew them; faint tints (< 35 %) follow the normal rules.
              const keepOwn = c[3] >= .35 && c[3] < .95 && (/^(fixed|sticky|absolute)$/.test(cs.position) || (cs.backdropFilter || cs.webkitBackdropFilter || 'none') !== 'none');
              if (kind) { const a = setPane(el, c, kind, inPane, cs.boxShadow, keepOwn); if (a > 0) paned = true; kind === 'page' ? clear++ : kind === 'float' || kind === 'bar' ? frost++ : soft++;
                under = bgs.map(b => mix(c, a, b)); if (a >= .6) onPic = false; }
              else { addLayer(el); under = c[3] >= .98 ? [c.slice(0, 3)] : bgs.map(b => mix(c, c[3], b)); if (c[3] >= .98) onPic = false; }
            }
            if (!onPic && hasText(el) && cs.visibility !== 'hidden') {
              const fg = rgba(cs.color);
              if (fg) { const orig = G.orig.get(el) || fg, o3 = orig.slice(0, 3), f = fixInk(o3, under, parseFloat(cs.fontSize) < 13 ? 5.2 : 4.8);
                if (f && f !== o3) cands.push([el, f, orig]);          // fixInk hands back the same ink when it already reads
                else if (f && el.hasAttribute('data-cam-ink')) cands.push([el, null, orig]); } }
            let media = false;
            for (let k = el.firstElementChild; k; k = k.nextElementSibling)
              if (/^(IMG|PICTURE|VIDEO|CANVAS)$/.test(k.tagName) && k.offsetWidth * k.offsetHeight > 4000) { media = true; break; }
            for (let k = el.lastElementChild; k; k = k.previousElementSibling) stack.push([k, under, onPic, media, paned, inSheet]);
          }
          for (const [el, f, fg] of cands) {
            if (!f) { el.removeAttribute('data-cam-ink'); continue; }       // the site's own ink is fine here again
            if (layered(el)) continue; setInk(el, f, fg); G.fixed++; }
          applyWrites(); writePanes(); writeInk();
          return stack.length ? stack : null;
        };
        // What's in view first (the walk runs in page order, top first), at most ~30 ms, no partial flash; the rest
        // follows a few milliseconds per frame.
        let firstRest = heal(body, null, 30);
        G.ms = Math.round(performance.now() - t0);
        post({kind: 'glass', host: location.hostname, page, fill: G.fill, clear, frost, soft, fixed: G.fixed, healed: G.healed, ms: G.ms});
        // 5. Check with real pixels (done by Cam: it renders the page, reads each line's real background over the
        // darkest and lightest glass, and sends back the lines that still read badly). Only numbers leave the page.
        // Never picture a sign-in page: a password field you can see (sites often keep a hidden login sheet ready).
        const signIn = () => [...document.querySelectorAll('input[type=password]')].some(f => { const r = f.getBoundingClientRect(), cs = getComputedStyle(f);
          return r.width > 2 && r.height > 2 && cs.visibility !== 'hidden' && +cs.opacity > .05; });
        G.boxes = keep => { if (signIn()) return null;
          if (keep && G.chk) return {lo: glassLo, hi: glassHi, boxes: keep.map(i => { const el = G.chk[i]; if (!el || !el.isConnected) return null;
              const nd = [...el.childNodes].find(n => n.nodeType === 3 && n.data.trim().length > 1); if (!nd) return null;
              const rg = document.createRange(); rg.selectNodeContents(nd); const r = rg.getClientRects()[0]; if (!r) return null;
              const c = rgba(getComputedStyle(el).color); if (!c) return null;
              return [i, r.left, r.top, r.width, r.height, c[0], c[1], c[2], parseFloat(getComputedStyle(el).fontSize) < 13 ? 1 : 0]; }).filter(Boolean)};
          G.chk = []; const out = []; const seen = new Set();
          const w = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
          while (out.length < 400 && w.nextNode()) { const nd = w.currentNode; if (nd.data.trim().length < 2) continue;
            const el = nd.parentElement; if (!el || seen.has(el) || MEDIA.test(el.tagName) || el.closest('svg')) continue;
            const rg = document.createRange(); rg.selectNodeContents(nd); const r = rg.getClientRects()[0];
            if (!r || r.width < 4 || r.height < 6 || r.bottom <= 0 || r.top >= vh || r.right <= 0 || r.left >= vw) continue;
            const cs = getComputedStyle(el); if (cs.visibility === 'hidden' || +cs.opacity < .2) continue;
            const c = rgba(cs.color); if (!c || c[3] < .5) continue;
            seen.add(el); out.push([G.chk.length, r.left, r.top, r.width, r.height, c[0], c[1], c[2], parseFloat(cs.fontSize) < 13 ? 1 : 0]); G.chk.push(el); }
          return {lo: glassLo, hi: glassHi, boxes: out}; };
        // Lines that failed: a new ink for their real background, else the surface's colour back, but only where
        // that colour reads with the line's ink. Every change is remembered; `verify` undoes any that didn't help.
        // Lines that still read badly with real pixels: a new ink for their real background. If no ink reads there,
        // only more of the page's tone on the glass helps (`bare`: Cam raises it and looks again).
        G.fix = list => { let fixed = 0, bare = 0; G.changes = new Map();
          for (const [i, bgs, glassy, cr] of list) { const el = G.chk && G.chk[i]; if (!el || !el.isConnected) continue;
            if (!glassy && !el.hasAttribute('data-cam-ink')) continue;      // the site's own colours, not ours to change
            const fg = G.orig.get(el) || rgba(getComputedStyle(el).color); if (!fg) continue;
            const f = fixInk(fg.slice(0, 3), bgs, parseFloat(getComputedStyle(el).fontSize) < 13 ? 5.2 : 4.8);
            if (f) { G.changes.set(i, {cr, ink: el.getAttribute('data-cam-ink')}); setInk(el, f, fg); fixed++; }
            else if (glassy) bare++; }
          writeInk(); return {fixed, bare}; };
        // Second look at the re-inked lines: [index, contrast now]. A new ink that didn't help goes back.
        G.verify = list => { let back = 0;
          for (const [i, cr] of list) { const ch = G.changes && G.changes.get(i), el = G.chk[i]; if (!ch || !el) continue;
            if (cr >= Math.max(4.5, ch.cr) || cr > ch.cr + .3) continue;
            if (ch.ink == null) el.removeAttribute('data-cam-ink'); else el.setAttribute('data-cam-ink', ch.ink); back++; }
          writeInk(); return {back}; };
        const askCheck = () => post({kind: 'glassCheck'});
        if (!globalThis.__camGlassScroll) { let t = 0; globalThis.__camGlassScroll = true;
          addEventListener('scroll', () => { clearTimeout(t); t = setTimeout(() => { const g = globalThis.__camGlass; if (g && g.on && g.askCheck) g.askCheck(); }, 400); }, {passive: true}); }
        G.askCheck = askCheck;
        // Content that arrives later: same checks, a frame at a time. A new page in a web app: start over.
        const here = () => location.origin + location.pathname + location.search;      // a #hash is the same page
        let queue = new Set(), timer = 0, href = here(), rest = firstRest;
        const later = () => document.hidden ? setTimeout(flush, 250) : requestAnimationFrame(flush);
        // New content: a few milliseconds of work per frame, so scrolling never waits for it; a pixel check only when
        // text arrived in view.
        G.stat = G.stat || {flushes: 0, ms: 0, reruns: 0, items: 0};
        const gen = G.gen = (G.gen || 0) + 1;           // work left over from an earlier run, or after undo, stops here
        const flush = () => { timer = 0;
          if (!G.on || G.gen !== gen || globalThis.__camGlass !== G) return;
          if (here() !== href || document.body !== body) { queue.clear(); G.stat.reruns++; G.run(); return; }
          for (const id in SH) style(id);                 // a page that replaced adoptedStyleSheets gets ours back
          if (queue.size > 3000) { queue.clear(); rest = null; G.run(); return; }      // too far behind: start over
          const t = performance.now(); let seen = false; G.stat.flushes++; G.stat.items += queue.size;
          while (performance.now() - t < 5) {
            if (rest) { rest = heal(null, rest, 5 - (performance.now() - t)); continue; }
            const el = queue.values().next().value; if (!el) break; queue.delete(el);
            if (!el.isConnected) continue;
            if (!seen) { const r = el.getBoundingClientRect(); seen = r.bottom > 0 && r.top < innerHeight && r.width * r.height > 400 && (el.textContent || '').trim().length > 1; }
            rest = heal(el, null, 5 - (performance.now() - t)); }
          G.stat.ms += performance.now() - t;
          if (queue.size || rest) timer = later();
          if (seen) askCheck();
        };
        G.observer = new MutationObserver(list => {
          for (const m of list) m.addedNodes.forEach(x => { if (x.nodeType === 1 && !(x.parentElement && queue.has(x.parentElement))) queue.add(x); });
          if (queue.size && !timer) timer = setTimeout(flush, 150);
        });
        G.observer.observe(body, {childList: true, subtree: true});
        if (rest) timer = later();
        // A site that swaps the whole <body> (Turbo and the like): the new one is a new page to us.
        G.bodyWatch = new MutationObserver(() => { if (document.body && document.body !== body && G.on && G.gen === gen) G.run(); });
        G.bodyWatch.observe(de, {childList: true});
        // Shown again after being hidden, or the window changed width: catch up, and re-sort surfaces by the new size.
        if (!globalThis.__camGlassView) { globalThis.__camGlassView = true; let rt = 0, lastW = innerWidth;
          document.addEventListener('visibilitychange', () => { const g = globalThis.__camGlass; if (!document.hidden && g && g.on && g.wake) g.wake(); });
          addEventListener('resize', () => { clearTimeout(rt); rt = setTimeout(() => { const g = globalThis.__camGlass;
            if (g && g.on && Math.abs(innerWidth - lastW) >= 120) { lastW = innerWidth; g.run(); } }, 400); }, {passive: true}); }
        G.wake = () => { if (G.gen !== gen) return; if ((queue.size || rest) && !timer) timer = later(); askCheck(); };
        G.appear = el => { if (!G.on || G.gen !== gen) return; queue.add(el); if (!timer) timer = setTimeout(flush, 30); };
        // A site switching its own light/dark theme (a class or attribute on <html>/<body>): start over, so no pane
        // keeps the old theme's colour.
        let themeT = 0;
        // Sites also flip body classes for other reasons (scroll lock, menus): start over only if the text colour
        // turned from dark to light or back.
        const inkDark = () => Y(rgba(getComputedStyle(body).color) || [0, 0, 0]) < .4;
        const wasDark = inkDark();
        G.theme = new MutationObserver(() => { clearTimeout(themeT); themeT = setTimeout(() => { if (G.on && inkDark() !== wasDark) G.run(); }, 200); });
        const THEME = ['class', 'data-theme', 'data-color-mode', 'data-color-scheme', 'data-dark-theme', 'data-light-theme', 'dark'];
        G.theme.observe(de, {attributes: true, attributeFilter: THEME}); G.theme.observe(body, {attributes: true, attributeFilter: THEME});
      };
      G.undo = keepGlobal => { G.on = false; if (G.observer) G.observer.disconnect(); if (G.theme) G.theme.disconnect(); if (G.io) G.io.disconnect(); if (G.bodyWatch) G.bodyWatch.disconnect();
        if (!keepGlobal) fade();
        for (const id of ['cam-glass-base', 'cam-glass', 'cam-glass-ink']) SH[id] && SH[id].remove();
        document.querySelectorAll('[data-cam-glass],[data-cam-ink],[data-cam-pane],[data-cam-sheet]').forEach(e => { e.removeAttribute('data-cam-glass'); e.removeAttribute('data-cam-ink'); e.removeAttribute('data-cam-pane'); e.removeAttribute('data-cam-sheet'); });
        if (!keepGlobal) delete globalThis.__camGlass; };
      if (\#(now) && !prev) fade();
      const start = () => { if (!G.on || globalThis.__camGlass !== G) return;
        if (globalThis.__camDark && document.getElementById('cam-dark-early')) return setTimeout(start, 16); G.run(); };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, {once: true}); else start();
    })();
    """#
    }

    /// How the page looks right now and whether a reload would cost the user something: [brightness of the page
    /// (0–1), media is playing, text is being typed]. Run after `coreJS`.
    static let themeProbeJS = #"""
      const K = globalThis.__cam, g = globalThis.__camGlass;
      const ready = document.readyState === 'complete' && !!document.body && innerWidth > 0;
      // The page's own surface at five points (photos and video are skipped), not just whatever sits in the middle.
      const lums = []; const MEDIA = /^(IMG|VIDEO|CANVAS|PICTURE|IFRAME|EMBED|OBJECT|svg)$/;
      if (g && g.on && g.page) lums.push(K.Y(g.page));
      else for (const [fx, fy] of [[.5, .5], [.25, .3], [.75, .3], [.25, .75], [.75, .75]]) {
        for (const el of document.elementsFromPoint(innerWidth * fx, innerHeight * fy)) {
          if (MEDIA.test(el.tagName)) continue; const cs = getComputedStyle(el); if (cs.backgroundImage !== 'none') continue;
          const b = K.rgba(cs.backgroundColor); if (b && b[3] >= .5) { lums.push(K.Y(b)); break; } } }
      if (!lums.length) { const b = document.body && K.rgba(getComputedStyle(document.body).backgroundColor); lums.push(b && b[3] >= .5 ? K.Y(b) : 1); }
      lums.sort((a, b) => a - b);
      const media = [...document.querySelectorAll('video,audio')].some(m => !m.paused && !m.ended);
      // Typing: the focused element through shadow roots, a focused frame, or any field whose text the user changed.
      let a = document.activeElement; while (a && a.shadowRoot && a.shadowRoot.activeElement) a = a.shadowRoot.activeElement;
      let typing = !!a && (a.tagName === 'IFRAME' || a.isContentEditable || (/^(INPUT|TEXTAREA)$/.test(a.tagName) && (a.value || '').length > 0));
      if (!typing) { let n = 0; for (const f of document.querySelectorAll('textarea,input:not([type=hidden]):not([type=checkbox]):not([type=radio]):not([type=submit]):not([type=button])')) {
          if (++n > 300) break; if ((f.value || '') !== (f.defaultValue || '')) { typing = true; break; } } }
      return [lums[Math.floor(lums.length / 2)], media ? 1 : 0, typing ? 1 : 0, ready ? 1 : 0];
    """#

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
    /// Hosts whose look stayed the same after a reload in the other appearance: they have one theme (or the user
    /// chose one there), so a Light/Dark switch never reloads them again.
    private var oneThemeHosts: [String: Double]
    private init() {
        glassSites = Set(d.stringArray(forKey: "glassSites") ?? [])
        darkHosts = d.stringArray(forKey: "adaptiveDarkHosts") ?? []
        oneThemeHosts = d.dictionary(forKey: "oneThemeHosts") as? [String: Double] ?? [:]
    }
    /// Remembered for two weeks: a site may gain a dark theme, or the first verdict may have been wrong.
    func hasOneTheme(_ host: String) -> Bool {
        guard let t = oneThemeHosts[host] else { return false }
        return Date().timeIntervalSince1970 - t < 14 * 86_400
    }
    func noteOneTheme(_ host: String, _ one: Bool) {
        if one { oneThemeHosts[host] = Date().timeIntervalSince1970 } else { oneThemeHosts[host] = nil }
        if oneThemeHosts.count > 600, let oldest = oneThemeHosts.min(by: { $0.value < $1.value })?.key { oneThemeHosts[oldest] = nil }
        d.set(oneThemeHosts, forKey: "oneThemeHosts")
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
                GlassCheck.schedule(tab, after: 0.6, fresh: true)
            case "glassCheck":
                if tab.glassOn { GlassCheck.schedule(tab, after: 0.2) }
            default: break
            }
        }
    }
}

/// Glass Mode's last step: checks every visible line of text with real pixels. Cam renders the page (its own web view
/// only, in memory, never saved or sent), reads the background under each line over the darkest and the lightest the
/// glass can be, and hands the lines under 4.5:1 back to the page script (`__camGlass.fix`): a new ink, else the
/// surface's own colour back. A second look reverts whatever still fails, so Glass Mode never leaves text worse than
/// the site drew it. Skipped in private tabs and on pages the vault filled.
@MainActor enum GlassCheck {
    private static var waiting = Set<ObjectIdentifier>()
    private static var busy = Set<ObjectIdentifier>()

    private static var lastRun: [ObjectIdentifier: CFTimeInterval] = [:]
    /// A new page is checked right away; later checks (content arriving, scrolling stopped) at most every 3 s,
    /// so a busy page (ads, live feeds) never keeps Cam snapshotting.
    static func schedule(_ tab: Tab, after delay: Double, fresh: Bool = false) {
        let id = ObjectIdentifier(tab)
        if fresh { lastRun[id] = nil }
        guard !waiting.contains(id) else { return }
        waiting.insert(id)
        let wait = max(delay, (lastRun[id] ?? -10) + 3 - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak tab] in
            MainActor.assumeIsolated {
                waiting.remove(id)
                guard let tab else { return }
                if busy.contains(id) { schedule(tab, after: 0.3) } else { lastRun[id] = CACurrentMediaTime(); run(tab, round: 0, started: CACurrentMediaTime()) }
            }
        }
    }

    private static func run(_ tab: Tab, round: Int, started: CFTimeInterval, keep: [Int] = [], raised: Int = 0) {
        let id = ObjectIdentifier(tab), wv = tab.webView
        guard tab.glassOn, !tab.isPrivate, !tab.vaultFilledSinceNav, wv.window != nil, wv.bounds.width > 50 else { busy.remove(id); return }
        busy.insert(id)
        let ask = "const g = globalThis.__camGlass; return g && g.on && g.boxes ? JSON.stringify(g.boxes(keep.length ? keep : null)) : null"
        wv.callAsyncJavaScript(ask, arguments: ["keep": keep], in: nil, in: Login.world) { result in
            MainActor.assumeIsolated {
                guard case .success(let v) = result, let text = v as? String,
                      let j = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                      let boxes = j["boxes"] as? [[Double]], let lo = j["lo"] as? [Double], let hi = j["hi"] as? [Double],
                      lo.count >= 3, hi.count >= 3, !boxes.isEmpty else { busy.remove(id); return }
                let cfg = WKSnapshotConfiguration()
                cfg.afterScreenUpdates = true
                cfg.snapshotWidth = NSNumber(value: Double(wv.bounds.width))
                wv.takeSnapshot(with: cfg) { image, _ in
                    MainActor.assumeIsolated {
                        guard tab.glassOn, let image, let px = autoreleasepool(invoking: { Pixels(image) }) else { busy.remove(id); return }
                        let scale = Double(px.width) / Double(wv.bounds.width) * Double(wv.pageZoom) * Double(wv.magnification)
                        let lines = boxes.compactMap { b in measure(b, px, scale, lo, hi).map { (Int(b[0]), $0) } }
                        @MainActor func report(_ add: [String: Any]) {
                            var r = tab.lookReport["check"] as? [String: Any] ?? [:]
                            if round == 0 { r = ["lines": boxes.count, "failed": lines.filter { $0.1.cr < 4.5 }.count, "runs": (r["runs"] as? Int ?? 0) + 1] }
                            else { r["left"] = lines.filter { $0.1.cr < 4.5 }.count }
                            r["ms"] = Int((CACurrentMediaTime() - started) * 1000)
                            for (k, v) in add { r[k] = (r[k] as? Int ?? 0) + (v as? Int ?? 0) }
                            tab.lookReport["check"] = r
                        }
                        func call(_ js: String, _ args: [String: Any], then: @escaping @MainActor ([String: Any]) -> Void) {
                            wv.callAsyncJavaScript(js, arguments: args, in: nil, in: Login.world) { r in
                                MainActor.assumeIsolated {
                                    var d: [String: Any] = [:]
                                    if case .success(let v) = r, let t = v as? String,
                                       let o = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any] { d = o }
                                    then(d)
                                }
                            }
                        }
                        if round == 0 {
                            let fails: [[Any]] = lines.filter { $0.1.cr < 4.5 }.map { [$0.0, $0.1.bgs, $0.1.glassy, $0.1.cr] }
                            guard !fails.isEmpty else { report([:]); busy.remove(id); return }
                            call("const g = globalThis.__camGlass; return JSON.stringify(g && g.fix ? g.fix(list) : {})", ["list": fails]) { d in
                                report(d)
                                // Text on the page itself that no ink can save: more of the page's colour on the glass, look again.
                                if (d["bare"] as? Int ?? 0) >= 2, raised < 3, let f = tab.glassFill, f < 0.85 {
                                    let nf = min(0.9, f + 0.15)
                                    tab.glassFill = nf
                                    var r = tab.lookReport["check"] as? [String: Any] ?? [:]; r["fill"] = nf; tab.lookReport["check"] = r
                                    call("const g = globalThis.__camGlass; if (g && g.setFill) g.setFill(f); return '{}'", ["f": nf]) { _ in
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                            MainActor.assumeIsolated { run(tab, round: 0, started: started, raised: raised + 1) }
                                        }
                                    }
                                    return
                                }
                                let changed = fails.compactMap { $0.first as? Int }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    MainActor.assumeIsolated { run(tab, round: 1, started: started, keep: changed) }
                                }
                            }
                        } else {
                            let now: [[Any]] = lines.map { [$0.0, $0.1.cr] }
                            call("const g = globalThis.__camGlass; return JSON.stringify(g && g.verify ? g.verify(list) : {})", ["list": now]) { d in
                                report(d); busy.remove(id)
                            }
                        }
                    }
                }
            }
        }
    }

    struct Line { let cr: Double; let bgs: [[Double]]; let glassy: Bool }

    /// One line: [index, x, y, w, h, r, g, b, small] in CSS pixels. Its worst contrast over the darkest and the lightest
    /// glass, the background behind it on each, and whether the glass shows through there at all.
    private static func measure(_ b: [Double], _ px: Pixels, _ scale: Double, _ lo: [Double], _ hi: [Double]) -> Line? {
        guard b.count >= 9 else { return nil }
        // Clamped as Doubles first: a page can report a rect far outside what an Int holds (a huge CSS transform).
        func px0(_ v: Double, _ limit: Int) -> Int { v.isFinite ? Int(min(Double(limit), max(0, v))) : 0 }
        let x0 = px0(b[1] * scale, px.width), y0 = px0(b[2] * scale, px.height)
        let x1 = px0((b[1] + b[3]) * scale, px.width), y1 = px0((b[2] + b[4]) * scale, px.height)
        guard x1 - x0 >= 3, y1 - y0 >= 3 else { return nil }
        let ink = [b[5], b[6], b[7]]
        let step = max(1, Int(sqrt(Double((x1 - x0) * (y1 - y0)) / 24)))
        var worst = Double.infinity, bgs: [[Double]] = [], glassy = false
        for g in [lo, hi] {
            var samples: [(dist: Double, cr: Double, c: [Double])] = []
            var y = y0
            while y < y1 {
                var x = x0
                while x < x1 {
                    let (r, gg, bb, a) = px.at(x, y)
                    let c = [r + g[0] * (1 - a), gg + g[1] * (1 - a), bb + g[2] * (1 - a)]
                    if a < 0.98 { glassy = true }
                    let d = abs(c[0] - ink[0]) + abs(c[1] - ink[1]) + abs(c[2] - ink[2])
                    samples.append((d, contrast(c, ink), c))
                    x += step
                }
                y += step
            }
            guard samples.count >= 6 else { return nil }
            samples.sort { $0.dist > $1.dist }
            var far = Array(samples.prefix(samples.count / 2))
            far.sort { $0.cr < $1.cr }
            let pick = far[far.count / 5]
            worst = min(worst, pick.cr)
            bgs.append(pick.c.map { $0.rounded() })
        }
        return Line(cr: (worst * 10).rounded() / 10, bgs: bgs, glassy: glassy)
    }

    private static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func lum(_ c: [Double]) -> Double {
            func ch(_ v: Double) -> Double { let s = v / 255; return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(c[0]) + 0.7152 * ch(c[1]) + 0.0722 * ch(c[2])
        }
        let (l1, l2) = (lum(a), lum(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// The snapshot as premultiplied sRGB bytes.
    struct Pixels {
        let width: Int, height: Int
        private let data: [UInt8]
        init?(_ image: NSImage) {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            let w = cg.width, h = cg.height
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
                guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            width = w; height = h; data = bytes
        }
        /// Premultiplied colour (0–255) and alpha (0–1) at a point, from the top left.
        func at(_ x: Int, _ y: Int) -> (Double, Double, Double, Double) {
            let i = (y * width + x) * 4
            return (Double(data[i]), Double(data[i + 1]), Double(data[i + 2]), Double(data[i + 3]) / 255)
        }
    }
}

import WebKit

/// Closes cookie-consent banners, choosing "Reject" wherever there is one.
/// Order: known consent platforms' reject buttons → any visible "reject / only necessary"
/// button inside a cookie-looking box → a purely informational "OK" → otherwise hide the box
/// (never clicks "Accept all"). Watches the page for 12 s after load, then stops — so it costs
/// nothing afterwards. Runs in every frame (some banners live in their own iframe).
enum CookieBanners {
    /// The boxes of the common consent platforms. They are made invisible before the page draws them, so a
    /// banner doesn't flash while Cam finds its "Reject" button. Invisible, not removed: the buttons inside
    /// must still be there to be clicked. The style goes away once the banner is dealt with, so a site's own
    /// "Cookie settings" link still works.
    static let boxes = ["#onetrust-consent-sdk", "#CybotCookiebotDialog", "#CybotCookiebotDialogBodyUnderlay", "#didomi-host",
        ".qc-cmp2-container", "#usercentrics-root", "#usercentrics-cmp-ui", ".cky-consent-container", ".cky-overlay",
        "#cookie-law-info-bar", ".cli-modal-backdrop", ".fc-consent-root", "div[id^='sp_message_container']", "#cmpbox", "#cmpbox2",
        ".osano-cm-window", "#iubenda-cs-banner", "#truste-consent-track", ".truste_overlay", ".truste_box_overlay",
        ".cookiefirst-root", "#BorlabsCookieBox", ".cmplz-cookiebanner", "#cookiescript_injected", ".cc-window"]

    static let earlyJS = """
    (() => {
      if (document.getElementById('cam-cookie-early')) return;
      const st = document.createElement('style'); st.id = 'cam-cookie-early';
      st.textContent = \(AdBlock.jsString(boxes.joined(separator: ", ") + " { opacity: 0 !important; pointer-events: none !important; }"));
      (document.head || document.documentElement).appendChild(st);
    })();
    """

    static let js = #"""
    (() => {
      if (window.__camCookie) return; window.__camCookie = true;
      const done = how => { try { document.documentElement.dataset.camCookie = how; } catch (e) {} stop(); };
      const visible = el => { if (!el) return false; const r = el.getBoundingClientRect(), s = getComputedStyle(el);
        return r.width > 2 && r.height > 2 && s.visibility !== 'hidden' && s.display !== 'none' && +s.opacity > 0.05; };
      const click = (el, how) => { if (visible(el)) { el.click(); done(how); return true; } return false; };

      // In the page and taking room (a box Cam made invisible still counts).
      const present = el => { const r = el.getBoundingClientRect();
        return r.width > 2 && r.height > 2 && getComputedStyle(el).display !== 'none'; };
      const early = EARLY;
      const reveal = () => { const st = document.getElementById('cam-cookie-early'); if (st) st.remove(); };

      // 1) Known consent platforms (reject / decline buttons).
      const known = [
        ['#onetrust-reject-all-handler', 'onetrust'], ['.ot-pc-refuse-all-handler', 'onetrust'],
        ['#CybotCookiebotDialogBodyButtonDecline', 'cookiebot'], ['#CybotCookiebotDialogBodyLevelButtonLevelOptinDeclineAll', 'cookiebot'],
        ['#didomi-notice-disagree-button', 'didomi'], ['.didomi-continue-without-agreeing', 'didomi'],
        ['.qc-cmp2-summary-buttons button[mode="secondary"]', 'quantcast'],
        ['[data-testid="uc-deny-all-button"]', 'usercentrics'], ['.iubenda-cs-reject-btn', 'iubenda'],
        ['.cmplz-deny', 'complianz'], ['.cky-btn-reject', 'cookieyes'], ['.osano-cm-denyAll', 'osano'],
        ['.cm-btn-decline', 'klaro'], ['#BorlabsCookieBox [data-cookie-refuse]', 'borlabs'],
        ['.cmpboxbtnno', 'consentmanager'], ['#truste-consent-required', 'trustarc'],
        ['.fc-cta-do-not-consent', 'google-fc'], ['button[aria-label="Reject all"]', 'google'],
        ['#L2AGLb ~ button, form[action*="consent.google"] button', 'google'],
        ['.sp_choice_type_REJECT_ALL', 'sourcepoint'], ['[data-cookiefirst-action="reject"]', 'cookiefirst'],
      ];

      // 2) Generic: a reject-ish button inside a cookie-looking container.
      const rejectRe = /^(reject( all)?|decline( all)?|deny( all)?|refuse( all)?|disagree|do not (consent|accept)|only (necessary|essential)( cookies)?|necessary only|use necessary cookies only|continue without (accepting|agreeing)|no,? thank(s| you)|no thanks|ablehnen|alle ablehnen|tout refuser|refuser|rechazar( todo)?|rifiuta( tutto)?)$/i;
      const okRe = /^(ok|okay|close|got it|i understand|×|✕)$/i;
      const boxRe = /cookie|consent|gdpr|cmp|privacy-banner|cc-window|cc_banner/i;
      // Inside a consent platform's own frame (Sourcepoint, consentmanager…) the whole page is the banner.
      const consentFrame = window !== window.top &&
        /privacy-mgmt\.com|sourcepoint|consentmanager|cookielaw|onetrust|cookiebot|usercentrics|didomi|consent\.|cmp\./i.test(location.hostname);
      const boxOf = el => { if (consentFrame) return document.body; for (let n = el, i = 0; n && i < 12; n = n.parentElement, i++) {
          const k = (n.id || '') + ' ' + (typeof n.className === 'string' ? n.className : '') + ' ' + (n.getAttribute && (n.getAttribute('aria-label') || '') || '');
          if (boxRe.test(k)) return n; } return null; };

      const tryAll = () => {
        for (const [sel, how] of known) { for (const el of document.querySelectorAll(sel)) if (click(el, 'rejected:' + how)) return; }
        const buttons = [...document.querySelectorAll('button, a[role="button"], [role="button"], input[type="button"], input[type="submit"], a')]
          .filter(visible);
        for (const b of buttons) {
          const t = (b.innerText || b.value || b.getAttribute('aria-label') || '').trim().replace(/\s+/g, ' ');
          if (t.length < 40 && rejectRe.test(t) && boxOf(b)) { b.click(); done('rejected:generic'); return; }
        }
        // 3) Informational banner with just OK / close.
        for (const b of buttons) {
          const t = (b.innerText || b.value || b.getAttribute('aria-label') || '').trim();
          const box = t.length < 20 && okRe.test(t) && boxOf(b);
          if (box && !/kabul|accept|agree|allow|izin/i.test(box.innerText || '')) { b.click(); done('closed:ok'); return; }
        }
      };

      // 4) Accept-only banner: hide it (never accept), and give the page its scroll back.
      const hideLeftover = () => {
        const sels = ['#onetrust-banner-sdk', '#onetrust-consent-sdk', '#CybotCookiebotDialog', '#didomi-host', '.qc-cmp2-container',
          '#usercentrics-root', '.cc-window', '#cookie-law-info-bar', '.cky-consent-container', '[id*="cookie-banner" i]', '[class*="cookie-banner" i]',
          '[id*="cookieconsent" i]', '[class*="cookie-consent" i]', '[id*="kvkk" i]', '[class*="kvkk" i]', '[id*="cerez" i]', '[class*="cerez" i]'];
        let hid = false;
        for (const s of sels) for (const el of document.querySelectorAll(s)) {
          const st = getComputedStyle(el);
          if (visible(el) && (st.position === 'fixed' || st.position === 'sticky' || el.id.startsWith('onetrust') || el.id.startsWith('Cybot'))) {
            el.style.setProperty('display', 'none', 'important'); hid = true; }
        }
        if (hid) {
          for (const n of [document.documentElement, document.body]) if (n) { n.style.removeProperty('overflow'); n.style.setProperty('overflow', 'auto', 'important'); }
          done('hidden');
        }
      };

      let mo, timer, poll, seen = 0, scheduled = false;
      function stop() { if (mo) mo.disconnect(); clearTimeout(timer); clearInterval(poll); mo = null;
        setTimeout(reveal, 1500); }                 // after the banner's own closing animation
      const run = () => {
        scheduled = false; if (!mo) return; tryAll(); if (!mo) return;
        // An invisible banner with nothing to reject: after 3 s hide the ones Cam always hid in the end, and
        // show the rest again (a "pay or accept" wall is yours to answer), so a page is never locked unseen.
        if (![...document.querySelectorAll(early)].some(present)) return;
        if (!seen) { seen = Date.now(); return; }
        if (Date.now() - seen > 3000) { reveal(); hideLeftover(); }
      };
      mo = new MutationObserver(() => { if (!scheduled) { scheduled = true; setTimeout(run, 120); } });
      mo.observe(document.documentElement, { childList: true, subtree: true });
      setTimeout(run, 0);
      poll = setInterval(run, 500);
      // Give up after 12 s; anything still there by then gets hidden.
      timer = setTimeout(() => { if (mo) { tryAll(); if (mo) hideLeftover(); stop(); } }, 12000);
    })();
    """#

    static var userScript: WKUserScript {
        WKUserScript(source: js.replacingOccurrences(of: "EARLY", with: AdBlock.jsString(boxes.joined(separator: ", "))),
                     injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: Login.world)
    }

    /// Runs before the page draws anything.
    static var earlyScript: WKUserScript {
        WKUserScript(source: earlyJS, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Login.world)
    }
}

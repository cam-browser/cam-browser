import WebKit

/// Ad and tracker blocking with WebKit's built-in content blocker (the same engine
/// Safari's blockers use: compiled once, no JavaScript per request).
/// Plus a small YouTube helper: content blockers can't stop YouTube's ads (they come
/// from YouTube's own servers), so the script mutes/skips them when they start.
enum AdBlock {
    static let identifier = "cam-adblock-v3"   // bump when the rules change (compiled list is cached)

    /// Third-party ad and tracking hosts (subdomains included).
    static let hosts = [
        // Google ads
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com",
        "adservice.google.com", "pagead2.googlesyndication.com", "imasdk.googleapis.com",
        // Large ad networks / exchanges
        "amazon-adsystem.com", "adnxs.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com", "smartadserver.com",
        "adform.net", "yieldmo.com", "sharethrough.com", "33across.com", "teads.tv", "media.net",
        "moatads.com", "adsrvr.org", "bidswitch.net", "contextweb.com", "indexww.com", "lijit.com",
        "revcontent.com", "mgid.com", "zemanta.com", "advertising.com", "adroll.com", "quantserve.com",
        "serving-sys.com", "sizmek.com", "spotxchange.com", "springserve.com", "3lift.com", "triplelift.com",
        "gumgum.com", "undertone.com", "connatix.com", "primis.tech", "vidazoo.com", "seedtag.com",
        "admatic.com.tr", "adsby.bidtheatre.com", "ads.yahoo.com", "ads.linkedin.com", "ads-twitter.com",
        "ads.tiktok.com", "analytics.tiktok.com",
        // Trackers / analytics beacons
        "scorecardresearch.com", "hotjar.com", "hotjar.io", "mouseflow.com", "crazyegg.com", "fullstory.com",
        "clarity.ms", "chartbeat.com", "chartbeat.net", "newrelic.com", "nr-data.net", "mixpanel.com",
        "segment.io", "amplitude.com", "branch.io", "app-measurement.com", "yandex.ru/metrika",
        "mc.yandex.ru", "bat.bing.com", "px.ads.linkedin.com", "pixel.facebook.com",
        "connect.facebook.net/en_US/fbevents.js", "static.ads-twitter.com", "sc-static.net",
        "tr.snapchat.com", "ct.pinterest.com", "omtrdc.net", "demdex.net", "everesttech.net",
        "krxd.net", "bluekai.com", "exelator.com", "rlcdn.com", "agkn.com", "tapad.com", "adsymptotic.com",
        // Analytics beacons (sites work fine without them)
        "google-analytics.com", "analytics.google.com", "ssl.google-analytics.com", "cdn.segment.com",
        "api.segment.io", "heapanalytics.com", "kissmetrics.io", "mxpnl.com", "parsely.com", "pixel.parsely.com",
        "imrworldwide.com", "gemius.pl", "hit.gemius.pl", "gemius.com", "effectivemeasure.net", "2o7.net",
        "adsafeprotected.com", "doubleverify.com", "scorecardresearch.com", "alb.reddit.com", "events.redditmedia.com",
        "snap.licdn.com", "analytics.twitter.com", "analytics.pinterest.com",
        // Session-replay tools (record your mouse, clicks and typing)
        "logrocket.io", "lr-ingest.io", "lr-in.com", "smartlook.com", "inspectlet.com", "luckyorange.com",
        "luckyorange.net", "quantummetric.com", "contentsquare.net", "clicktale.net", "sessioncam.com", "decibelinsight.net",
        "glassboxdigital.io", "uxcam.com", "yandex.com/metrika",
        // Crypto miners (eat your CPU)
        "coinhive.com", "coin-hive.com", "authedmine.com", "jsecoin.com", "crypto-loot.com", "webminepool.com",
        "minero.cc", "coinimp.com", "cryptoloot.pro", "monerominer.rocks",
    ]

    /// Elements hidden on every page (empty ad slots left behind).
    static let hiddenSelectors = [
        ".adsbygoogle", "ins.adsbygoogle", "[id^='google_ads_iframe']", "[id^='div-gpt-ad']",
        "iframe[src*='doubleclick.net']", ".ad-slot", ".ad-banner", ".advertisement", "[data-ad-slot]",
        ".taboola", "[id^='taboola-']", ".OUTBRAIN", "[data-widget-id^='outbrain']",
        // Boxes that only ever hold an ad: without these the ad is blocked but its space stays.
        "[id^='google_ads_']", "[data-google-query-id]", "[id^='gpt-ad']", ".gpt-ad", ".dfp-ad", "[data-ad-unit]",
        ".ad-container", ".ad-wrapper", ".ad-unit", ".adunit", ".ad-placeholder", ".ad-placement",
        "[id^='ad-slot']", "[id^='adslot']", "[aria-label='Advertisement']", "[aria-label='advertisement']",
        "amp-ad", "amp-embed[type='taboola']",
    ]

    static var rulesJSON: String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: ".", with: "\\\\.") }
        var rules: [String] = hosts.map { h in
            let parts = h.split(separator: "/", maxSplits: 1).map(String.init)
            let host = esc(parts[0])
            let path = parts.count > 1 ? "/" + esc(parts[1]) : "[/:?]"
            return #"{"trigger":{"url-filter":"^https?://([^/]+\\.)?\#(host)\#(path)","load-type":["third-party"]},"action":{"type":"block"}}"#
        }
        rules.append(#"{"trigger":{"url-filter":".*"},"action":{"type":"css-display-none","selector":"\#(hiddenSelectors.joined(separator: ", "))"}}"#)
        // "I was here" beacons to other companies (<a ping>, navigator.sendBeacon) — never needed by the page.
        rules.append(#"{"trigger":{"url-filter":".*","resource-type":["ping"],"load-type":["third-party"]},"action":{"type":"block"}}"#)
        return "[" + rules.joined(separator: ",") + "]"
    }

    /// Compiles (or loads the cached compiled) rule list.
    static func ruleList() async -> WKContentRuleList? {
        let store = WKContentRuleListStore.default()!
        if let cached = try? await store.contentRuleList(forIdentifier: identifier) { return cached }
        do {
            return try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rulesJSON)
        } catch {
            NSLog("Cam adblock compile failed: \(error)")
            return nil
        }
    }

    /// Closes the space a blocked ad leaves: an empty box named like an ad slot, and the boxes around it as long
    /// as they hold nothing else. Anything with text, a picture, a control or a link is never touched, and a box
    /// that gets content later comes back. A few passes after load, then it stops.
    static let gapsJS = #"""
    (() => {
      if (window.__camGaps) return; window.__camGaps = true;
      const name = /(^|[\s_-])(ads?|advert|advertisement|adslot|adunit|adbox|dfp|gpt|mpu|taboola|outbrain)(?=[\s_-]|\d|$)/i;
      const label = /^(ad|ads|advertisement|advert|reklam|anzeige|werbung|publicit[ée]|publicidad|report this ad|sponsored)$/i;
      const media = 'img, picture, video, audio, canvas, svg, input, textarea, select, button, object, embed, a[href], iframe';
      const named = el => name.test((el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : ''));
      const tall = el => el.getBoundingClientRect().height;
      const empty = el => {
        if ((el.innerText || '').split('\n').some(l => l.trim() && !label.test(l.trim()))) return false;
        return ![...el.querySelectorAll(media)].some(m => { const r = m.getBoundingClientRect(); return r.width > 2 && r.height > 2; });
      };
      const closed = new Map();                            // box → its own inline display, to give back exactly
      const filled = () => { for (const [el, was] of closed) {
        if ((el.textContent || '').trim().length > 40 || el.querySelector('img[src], img[srcset], video, iframe[src^="http"]')) {
          if (was[0]) el.style.setProperty('display', was[0], was[1]); else el.style.removeProperty('display');
          closed.delete(el); } } };
      const watch = new MutationObserver(filled);          // also long after the last pass
      const pass = () => {
        filled();
        const ads = new Set(closed.keys());
        for (const el of document.querySelectorAll('[id*="ad" i], [class*="ad" i], [id*="dfp" i], [id*="gpt" i], [class*="mpu" i], [id*="taboola" i], [id*="outbrain" i]')) {
          if (named(el) && !/^(HTML|BODY|MAIN|ARTICLE|HEADER|NAV|FORM)$/.test(el.tagName) && (tall(el) < 1 || empty(el))) ads.add(el);
        }
        for (const start of [...ads]) {
          for (let p = start.parentElement; p && !/^(HTML|BODY|MAIN|ARTICLE|HEADER|NAV|FORM)$/.test(p.tagName); p = p.parentElement) {
            if (ads.has(p)) continue;
            if (![...p.children].every(c => ads.has(c) || /^(SCRIPT|STYLE|TEMPLATE|NOSCRIPT)$/.test(c.tagName)) || !empty(p)) break;
            ads.add(p);
          }
        }
        for (const el of ads) if (!closed.has(el) && tall(el) >= 20) {
          closed.set(el, [el.style.getPropertyValue('display'), el.style.getPropertyPriority('display')]);
          el.style.setProperty('display', 'none', 'important'); watch.observe(el, { childList: true, subtree: true, characterData: true }); }
      };
      [300, 1500, 4000, 9000, 20000].forEach(t => setTimeout(pass, t));
    })();
    """#

    static var gapsScript: WKUserScript {
        WKUserScript(source: gapsJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Login.world)
    }

    /// YouTube's own ad boxes, hidden before they are drawn. The grid cell or shelf around an ad goes with
    /// it (`:has`), so no empty space is left where the ad was.
    static let youtubeCSS = """
    ytd-rich-item-renderer:has(ytd-ad-slot-renderer), ytd-rich-item-renderer:has(ytd-in-feed-ad-layout-renderer), \
    ytd-rich-section-renderer:has(ytd-statement-banner-renderer), ytd-rich-section-renderer:has(ytd-ad-slot-renderer), \
    ytd-rich-section-renderer:has(ytd-brand-video-shelf-renderer), ytd-ad-slot-renderer, ytd-in-feed-ad-layout-renderer, \
    ytd-banner-promo-renderer, ytd-statement-banner-renderer, ytd-search-pyv-renderer, ytd-promoted-sparkles-web-renderer, \
    ytd-promoted-sparkles-text-search-renderer, ytd-promoted-video-renderer, ytd-display-ad-renderer, \
    ytd-compact-promoted-video-renderer, ytd-action-companion-ad-renderer, ytd-companion-slot-renderer, \
    ytd-player-legacy-desktop-watch-ads-renderer, ytd-engagement-panel-section-list-renderer[target-id="engagement-panel-ads"], \
    ytd-ads-engagement-panel-content-renderer, #player-ads, #masthead-ad, .ytp-ad-overlay-container, .ytp-ad-image-overlay, \
    .ytp-ad-text-overlay, yt-mealbar-promo-renderer, ytd-reel-video-renderer:has(ytd-ad-slot-renderer) \
    { display: none !important; }
    """

    /// Mutes and skips YouTube video ads the moment they start, and gives the video its sound and speed back.
    /// (Content blockers can't stop these ads: they come from YouTube's own servers. Cam lets the ad "play",
    /// silent and at 16×, instead of cutting it out of the page, which YouTube detects.)
    static let youtubeJS = #"""
    (() => {
      if (!/(^|\.)youtube\.com$/.test(location.hostname) || window.__camYT) return;
      window.__camYT = true;
      const st = document.createElement('style'); st.id = 'cam-yt';
      st.textContent = css;
      (document.head || document.documentElement).appendChild(st);
      const skips = '.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-container button';
      let inAd = false, iMuted = false, rate = 1, watched = null, mo = null;
      const tick = () => {
        const player = document.querySelector('.html5-video-player');
        if (player && player !== watched) {          // react at once when the player says "ad", not at the next tick
          if (mo) mo.disconnect();
          watched = player;
          mo = new MutationObserver(tick);
          mo.observe(player, { attributes: true, attributeFilter: ['class'] });
        }
        const ad = !!player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting'));
        const v = player && player.querySelector('video');
        for (const b of document.querySelectorAll(skips)) b.click();
        if (ad && v) {
          if (!inAd) { inAd = true; iMuted = !v.muted; if (v.playbackRate !== 16) rate = v.playbackRate || 1; }
          v.muted = true;
          // Only as far as the ad has arrived: jumping past that leaves the player waiting, stuck, for about ten seconds.
          const b = v.buffered, end = b.length ? b.end(b.length - 1) : 0;
          if (!v.seeking && isFinite(v.duration) && v.duration > 0 && end - v.currentTime > 1) v.currentTime = Math.min(end, v.duration) - 0.1;
          if (v.playbackRate !== 16) v.playbackRate = 16;
        } else if (inAd) {
          inAd = false;
          if (v) { if (v.playbackRate === 16) v.playbackRate = rate; if (iMuted) v.muted = false; }
        }
      };
      setInterval(tick, 250);
      tick();
    })();
    """#

    static var youtubeScript: WKUserScript {
        // At document start, so the ad boxes are never drawn. The style and the loop are the page's own business
        // (no Cam data), so the page world is fine.
        let source = "(function (css) {\n" + youtubeJS + "\n})(" + jsString(youtubeCSS) + ");"
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return String(String(data: data, encoding: .utf8)!.dropFirst().dropLast())
    }
}

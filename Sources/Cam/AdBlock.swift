import WebKit

/// Ad and tracker blocking with WebKit's built-in content blocker (the same engine
/// Safari's blockers use: compiled once, no JavaScript per request).
/// Plus a small YouTube helper: content blockers can't stop YouTube's ads (they come
/// from YouTube's own servers), so the script mutes/skips them when they start.
enum AdBlock {
    static let identifier = "cam-adblock-v2"   // bump when the rules change (compiled list is cached)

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

    /// Mutes and skips YouTube video ads as soon as they appear.
    static let youtubeJS = #"""
    (() => {
      if (!/(^|\.)youtube\.com$/.test(location.hostname) || window.__camYT) return;
      window.__camYT = true;
      const tick = () => {
        const player = document.querySelector('.html5-video-player');
        const ad = player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting'));
        const skip = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern');
        if (skip) skip.click();
        const v = player && player.querySelector('video');
        if (ad && v) {
          v.muted = true;
          if (isFinite(v.duration) && v.duration > 0) v.currentTime = v.duration;
          v.playbackRate = 16;
        }
        document.querySelectorAll('ytd-ad-slot-renderer, ytd-in-feed-ad-layout-renderer, #player-ads, ytd-banner-promo-renderer, ytd-statement-banner-renderer')
          .forEach(el => el.remove());
      };
      setInterval(tick, 300);
    })();
    """#

    static var youtubeScript: WKUserScript {
        WKUserScript(source: youtubeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }
}

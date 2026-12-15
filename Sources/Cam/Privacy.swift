import WebKit

/// Privacy helpers that never change what a page shows:
/// - tracking parameters are removed from links before they load,
/// - every page sees the "don't sell/track me" signals (Global Privacy Control, DNT).
enum Privacy {
    /// Query parameters that only exist to track you across sites.
    static let trackingParams: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id", "utm_name",
        "utm_cid", "utm_reader", "utm_referrer", "utm_social", "utm_social-type", "fbclid", "gclid", "gclsrc",
        "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid", "igshid", "igsh", "ttclid", "twclid", "yclid",
        "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking", "mkt_tok", "oly_anon_id", "oly_enc_id",
        "vero_id", "vero_conv", "_openstat", "wickedid", "rb_clickid", "s_cid", "ml_subscriber", "ml_subscriber_hash",
    ]

    /// The same URL without tracking parameters, or nil if there was nothing to remove.
    static func cleaned(_ url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme ?? ""),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = c.queryItems, !items.isEmpty else { return nil }
        var kept = items.filter { !trackingParams.contains($0.name.lowercased()) }
        // YouTube / Spotify share links: "si" is only a share-tracking id.
        if let h = url.host, h.hasSuffix("youtube.com") || h == "youtu.be" || h.hasSuffix("spotify.com") {
            kept.removeAll { $0.name == "si" }
        }
        guard kept.count != items.count else { return nil }
        c.queryItems = kept.isEmpty ? nil : kept
        return c.url
    }

    /// Runs in the page's own world before its scripts: sites that respect GPC/DNT stop selling/tracking.
    static let signalsJS = """
    (() => { try {
      Object.defineProperty(Navigator.prototype, 'globalPrivacyControl', { get: () => true, configurable: true });
      Object.defineProperty(Navigator.prototype, 'doNotTrack', { get: () => '1', configurable: true });
    } catch (e) {} })();
    """

    static var signalsScript: WKUserScript {
        WKUserScript(source: signalsJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }
}

import AppKit
import MediaPlayer
import SwiftUI
import WebKit

/// Media pack: which tab is making sound (🔊, click to mute), picture-in-picture for any video,
/// playback speed keys, and the keyboard's media keys / Control Center "Now Playing".
/// Event-driven: a page script reports only when media starts/stops/changes volume — no polling.
enum Media {
    static let js = #"""
    (() => {
      if (window.__camMedia) return; window.__camMedia = true;
      const post = m => { try { webkit.messageHandlers.camMedia.postMessage(m); } catch (e) {} };
      const medias = () => [...document.querySelectorAll('video, audio')];
      const current = () => { const ms = medias(); return ms.find(m => !m.paused && !m.ended) ||
        ms.filter(m => m.tagName === 'VIDEO').sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0] || ms[0]; };
      let last = '';
      const report = () => {
        const ms = medias();
        const audible = ms.some(m => !m.paused && !m.ended && !m.muted && m.volume > 0);
        const active = ms.some(m => !m.paused && !m.ended);
        const md = navigator.mediaSession && navigator.mediaSession.metadata;
        const v = current();
        const s = { type: 'state', audible, active, muted: !!window.__camMuted,
          title: (md && md.title) || document.title, artist: (md && md.artist) || location.hostname,
          duration: v && isFinite(v.duration) ? v.duration : 0, position: v ? v.currentTime : 0, rate: v ? v.playbackRate : 1 };
        const key = JSON.stringify([s.audible, s.active, s.muted, s.title]);
        if (key !== last) { last = key; post(s); }
      };
      ['play', 'playing', 'pause', 'ended', 'volumechange', 'emptied'].forEach(ev => document.addEventListener(ev, e => {
        if (window.__camMuted && (e.type === 'play' || e.type === 'playing') && e.target && e.target.muted === false) e.target.muted = true;
        report();
      }, true));
      window.__camSetMuted = on => { window.__camMuted = on; medias().forEach(m => { m.muted = on; }); report(); return on; };
      window.__camToggle = () => { const v = current(); if (!v) return null; if (v.paused) v.play(); else v.pause(); return !v.paused; };
      window.__camRate = d => { const v = current(); if (!v) return null;
        v.playbackRate = d === 0 ? 1 : Math.min(4, Math.max(0.25, Math.round((v.playbackRate + d) * 100) / 100)); return v.playbackRate; };
      window.__camPiP = async () => {
        const v = [...document.querySelectorAll('video')].find(x => !x.paused) || current();
        if (!v || v.tagName !== 'VIDEO') return 'no-video';
        try {
          if (v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture')) {
            v.webkitSetPresentationMode(v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
            return 'ok';
          }
          if (document.pictureInPictureElement) { await document.exitPictureInPicture(); return 'ok'; }
          await v.requestPictureInPicture(); return 'ok';
        } catch (e) { return 'err: ' + e.message; }
      };
      // Leaving the tab while a video plays: it pops out by itself (⌥⇧O from Cam, a real key event).
      window.__camPiPAuto = () => {
        const v = [...document.querySelectorAll('video')].find(x => !x.paused && !x.ended && x.readyState > 2 && x.clientWidth >= 200);
        if (!v || !v.webkitSupportsPresentationMode || !v.webkitSupportsPresentationMode('picture-in-picture')) return 'none';
        if (v.webkitPresentationMode !== 'inline') return 'none';
        try { v.webkitSetPresentationMode('picture-in-picture'); window.__camAutoPiP = v; return 'ok'; } catch (e) { return 'err'; }
      };
      // Coming back: a video that popped out by itself returns to the page.
      window.__camPiPBack = () => { const v = window.__camAutoPiP; window.__camAutoPiP = null;
        if (v && v.webkitPresentationMode === 'picture-in-picture') { try { v.webkitSetPresentationMode('inline'); } catch (e) {} return true; }
        return false; };
      // [ and ] change speed, \ resets — only when a video exists and you're not typing.
      // (Option is allowed: on some keyboard layouts [ ] are Option+8 / Option+9.)
      document.addEventListener('keydown', e => {
        // ⌥⇧P comes from Cam (⌘⇧P menu) as a real key event, so the page allows Picture in Picture.
        if (e.altKey && e.shiftKey && e.code === 'KeyP') {
          e.preventDefault(); e.stopPropagation();
          window.__camPiP().then(r => post({ type: 'pip', result: r }));
          return;
        }
        if (e.altKey && e.shiftKey && e.code === 'KeyO' && e.isTrusted) {
          e.preventDefault(); e.stopPropagation();
          window.__camPiPAuto();
          return;
        }
        const t = e.target;
        if (e.metaKey || e.ctrlKey || (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)))) return;
        let r = null;
        if (e.key === ']') r = window.__camRate(0.25);
        else if (e.key === '[') r = window.__camRate(-0.25);
        else if (e.key === '\\') r = window.__camRate(0);
        if (r !== null) { e.preventDefault(); e.stopPropagation(); post({ type: 'rate', rate: r }); }
      }, true);
    })();
    """#

    static var userScript: WKUserScript {
        WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: Login.world)
    }

    static func rateLabel(_ r: Double) -> String {
        r == r.rounded() ? String(format: "%.0f×", r) : String(format: "%g×", r)
    }
}

/// Receives media events from pages.
final class MediaHandler: NSObject, WKScriptMessageHandler {
    weak var model: BrowserModel?
    init(model: BrowserModel) { self.model = model }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let model, let tab = model.tab(for: message.webView),
                  let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "pip":
                let r = body["result"] as? String ?? ""
                if r == "no-video" { model.showToast(L("No video on this page")) }
                else if r.hasPrefix("err") { model.showToast(L("Picture in Picture isn't available here")) }
            case "rate":
                if let r = body["rate"] as? Double { model.showToast(Media.rateLabel(r)) }
            case "state":
                tab.isPlayingAudio = body["audible"] as? Bool ?? false
                tab.isMuted = body["muted"] as? Bool ?? false
                let active = body["active"] as? Bool ?? false
                // A private tab's title must not show up in Control Center or on the lock screen.
                guard !tab.isPrivate else { return }
                NowPlaying.shared.update(tab: tab, active: active,
                                         title: body["title"] as? String ?? tab.title,
                                         artist: body["artist"] as? String ?? "",
                                         duration: body["duration"] as? Double ?? 0,
                                         position: body["position"] as? Double ?? 0,
                                         rate: body["rate"] as? Double ?? 1)
            default: break
            }
        }
    }
}

extension BrowserModel {
    /// Calls one of the page helpers (in Cam's isolated world) on a tab.
    @discardableResult
    func mediaCall(_ js: String, on tab: Tab? = nil) async -> Any? {
        guard let t = tab ?? selected, !t.isAsleep else { return nil }
        return try? await t.webView.callAsyncJavaScript("return await (\(js))", arguments: [:], in: nil, contentWorld: Login.world)
    }

    func toggleMute(_ tab: Tab) {
        Task { await mediaCall("window.__camSetMuted && window.__camSetMuted(\(!tab.isMuted))", on: tab) }
    }

    /// Pages only allow Picture in Picture inside a real user action, so Cam sends the page a real
    /// key event (⌥⇧P, handled by the media script) instead of calling it from script.
    func pictureInPicture() {
        guard let w = selected?.webView, selected?.isAsleep == false else { return }
        NSApp.activate()
        w.window?.makeKeyAndOrderFront(nil)
        _ = Automation.press(w, combo: "alt+shift+p")
    }

    func changeSpeed(_ delta: Double) {
        Task {
            if let r = await mediaCall("window.__camRate ? window.__camRate(\(delta)) : null") as? Double {
                showToast(Media.rateLabel(r))
            } else { showToast(L("No video on this page")) }
        }
    }

    func togglePlayback(_ tab: Tab? = nil) {
        Task { await mediaCall("window.__camToggle && window.__camToggle()", on: tab) }
    }
}

/// Media keys (▶︎⏸) and Control Center's Now Playing, for whichever tab is playing.
@MainActor
final class NowPlaying {
    static let shared = NowPlaying()
    private weak var tab: Tab?
    private var commandsInstalled = false

    func update(tab: Tab, active: Bool, title: String, artist: String, duration: Double, position: Double, rate: Double) {
        let center = MPNowPlayingInfoCenter.default()
        if active {
            installCommands()
            self.tab = tab
            var info: [String: Any] = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: artist,
                                       MPNowPlayingInfoPropertyPlaybackRate: rate,
                                       MPNowPlayingInfoPropertyElapsedPlaybackTime: position]
            if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
            center.nowPlayingInfo = info
            center.playbackState = .playing
        } else if self.tab === tab {
            center.playbackState = .paused
            if var info = center.nowPlayingInfo {
                info[MPNowPlayingInfoPropertyPlaybackRate] = 0.0
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
                center.nowPlayingInfo = info
            }
        }
    }

    /// The tab is gone: Control Center must not offer to play it.
    func ended(_ tab: Tab) {
        guard self.tab === tab else { return }
        self.tab = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func installCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let c = MPRemoteCommandCenter.shared()
        // Apple doesn't promise which thread calls this: hop to the main one.
        let toggle: (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let t = self?.tab, let model = BrowserModel.current { model.togglePlayback(t) }
                }
            }
            return .success
        }
        c.togglePlayPauseCommand.addTarget(handler: toggle)
        c.playCommand.addTarget(handler: toggle)
        c.pauseCommand.addTarget(handler: toggle)
    }
}


/// 🔊 on a tab that's making sound (click to mute), 🔇 on a muted one.
struct SpeakerButton: View {
    let tab: Tab
    var body: some View {
        if tab.isPlayingAudio || tab.isMuted {
            Button { BrowserModel.current?.toggleMute(tab) } label: {
                Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tab.isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help(tab.isMuted ? "Unmute tab" : "Mute tab")
            .transition(.scale.combined(with: .opacity))
        }
    }
}

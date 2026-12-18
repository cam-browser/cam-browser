import SwiftUI
import WebKit

// Split view (two tabs side by side), Peek (a link opened over the page, to glance at and let go),
// and the small window for links that come from other apps.

struct SplitPair: Equatable {
    var left: UUID
    var right: UUID
    /// The left pane's share of the width.
    var ratio = 0.5
    func contains(_ id: UUID?) -> Bool { left == id || right == id }
}

extension BrowserModel {
    func split(containing tab: Tab?) -> SplitPair? {
        guard let id = tab?.id else { return nil }
        return splits.first { $0.contains(id) }
    }

    func splitPartner(of tab: Tab?) -> Tab? {
        guard let tab, let s = split(containing: tab) else { return nil }
        let other = s.left == tab.id ? s.right : s.left
        return tabs.first { $0.id == other }
    }

    /// The split on screen: the one the selected tab is part of.
    var activeSplit: SplitPair? {
        guard let s = split(containing: selected),
              tabs.contains(where: { $0.id == s.left }), tabs.contains(where: { $0.id == s.right }) else { return nil }
        return s
    }

    /// Puts `other` beside `tab` (tab on the left). Both need a page and the same space.
    func openSplit(_ tab: Tab, with other: Tab) {
        guard tab.id != other.id, tab.spaceID == other.spaceID, tab.url != nil, other.url != nil,
              tabs.contains(where: { $0.id == tab.id }), tabs.contains(where: { $0.id == other.id }) else { return }
        closePeek()
        endSplit(containing: tab)
        endSplit(containing: other)
        other.wakeIfNeeded()
        tab.wakeIfNeeded()
        Motion.run(Motion.smooth) { splits.append(SplitPair(left: tab.id, right: other.id)) }
        if selectedID != tab.id && selectedID != other.id { selectedID = other.id }
    }

    /// A link (or an address from the command bar) opens beside the page you're on.
    func openInSplit(_ url: URL, beside tab: Tab? = nil) {
        guard let tab = tab ?? selected else { return }
        // A Peek isn't a tab yet: a link "beside" it just opens in it.
        if peek?.id == tab.id { tab.load(url); return }
        guard tab.url != nil else { tab.load(url); return }
        let other = newTab(url: url, select: false, isPrivate: tab.isPrivate, after: tab)
        openSplit(tab, with: other)
        Motion.run(Motion.snappy) { selectedID = other.id }
    }

    func endSplit(containing tab: Tab) {
        guard splits.contains(where: { $0.contains(tab.id) }) else { return }
        Motion.run(Motion.smooth) { splits.removeAll { $0.contains(tab.id) } }
    }

    func swapSplit() {
        guard let s = activeSplit, let i = splits.firstIndex(of: s) else { return }
        Motion.run(Motion.smooth) { splits[i] = SplitPair(left: s.right, right: s.left, ratio: 1 - s.ratio) }
    }

    func setSplitRatio(_ r: Double) {
        guard let s = activeSplit, let i = splits.firstIndex(of: s) else { return }
        splits[i].ratio = min(0.8, max(0.2, r))
    }

    /// ⌃⇧= : the command bar picks what goes beside this page; again separates the two.
    func splitCommand() {
        if let s = selected, split(containing: s) != nil { endSplit(containing: s); return }
        guard selected?.url != nil else { showToast(L("Open a page first, then split it")); return }
        openCommandBar(forSplit: true)
    }

    /// A click in the other half of a split makes that half the current tab.
    func paneClicked(_ webView: WKWebView) {
        guard let t = tabs.first(where: { $0.webView === webView }), t.id != selectedID,
              splitPartner(of: selected)?.id == t.id else { return }
        selectedID = t.id
    }

    // MARK: Peek

    /// ⇧-click on a link: the page opens over this one. Esc lets it go, ⌘O keeps it as a tab.
    func openPeek(_ url: URL, from opener: Tab?) {
        closePeek()
        let sid = opener?.spaceID ?? spaceID
        let isPrivate = opener?.isPrivate ?? false
        let isolated = !isPrivate && spaces.first { $0.id == sid }?.isolated == true
        let t = Tab(configuration: isPrivate ? privateConfiguration : configuration(forSpace: sid),
                    isPrivate: isPrivate, space: sid, isolated: isolated)
        wire(t)
        t.load(url)
        peekSummary = ""
        Motion.run(Motion.smooth) { peek = t }
        PeekKeys.shared.watch(self)
    }

    func closePeek() {
        guard let p = peek else { return }
        // Silent at once; the page itself goes after the card has faded (it would turn white on the way out).
        // From here on it is nobody's tab: it can't open windows, ask for anything or reach the history.
        p.onPageLoaded = nil
        p.webView.uiDelegate = nil
        p.webView.navigationDelegate = nil
        p.webView.stopLoading()
        p.webView.pauseAllMediaPlayback {}
        p.webView.setAllMediaPlaybackSuspended(true) {}
        NowPlaying.shared.ended(p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { p.retire() }
        peekSummary = ""
        Motion.run(Motion.smooth) { peek = nil }
        PeekKeys.shared.stop()
        if let w = selected?.webView, selected?.url != nil { w.window?.makeFirstResponder(w) }
    }

    /// The Peek becomes an ordinary tab, next to the page it came from.
    @discardableResult
    func keepPeek(select: Bool = true) -> Tab? {
        guard let p = peek else { return nil }
        PeekKeys.shared.stop()
        peekSummary = ""
        let at = (tabs.firstIndex { $0.id == selectedID }).flatMap { i in tabs[i].pinned ? nil : i + 1 } ?? tabs.count
        peek = nil
        Motion.run(Motion.snappy) {
            tabs.insert(p, at: at)
            if select { selectedID = p.id }
        }
        if !p.noExtensions { ExtensionManager.shared.tabOpened(p) }
        return p
    }

    /// Spark says in a few lines what the page in the Peek is, before you decide to open it.
    func summarizePeek() async {
        guard let p = peek, !peekBusy else { return }
        guard !p.isPrivate else { peekSummary = L("Spark is off in private tabs: nothing from them is sent to an AI."); return }
        guard !p.isLoading, p.url != nil else { peekSummary = L("The page is still loading."); return }
        peekBusy = true
        defer { peekBusy = false }
        let text = (try? await p.webView.callAsyncJavaScript(
            "return document.body ? document.body.innerText : ''", arguments: [:], contentWorld: .defaultClient)) as? String ?? ""
        let answer: String
        do {
            answer = try await AskEngine.ask(question: L("In two or three short sentences: what is this page, and what does a reader get from it?"),
                                             title: p.title, url: p.url?.absoluteString ?? "", pageText: text)
        } catch {
            answer = "⚠️ " + error.localizedDescription
        }
        if peek?.id == p.id { Motion.run(Motion.smooth) { peekSummary = answer } }
    }

    func peekToSplit() {
        guard let here = selected, here.url != nil, let p = keepPeek(select: false) else { return }
        guard p.url != nil else { selectedID = p.id; return }
        openSplit(here, with: p)
        selectedID = p.id
    }
}

/// While a Peek is open, Esc closes it (the page under the keyboard would swallow it otherwise).
@MainActor
final class PeekKeys {
    static let shared = PeekKeys()
    private var monitor: Any?
    private weak var model: BrowserModel?

    func watch(_ model: BrowserModel) {
        self.model = model
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53, let model = self?.model, model.peek != nil,
                  e.window === WindowConfigurator.lights.window else { return e }
            // A page's own full-screen video or an open sheet keeps its Esc.
            if e.window?.attachedSheet != nil { return e }
            model.closePeek()
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Two pages side by side with a handle between them.
struct SplitArea: View {
    let model: BrowserModel
    let pair: SplitPair
    let left: Tab
    let right: Tab
    let cornerRadius: CGFloat

    var body: some View {
        GeometryReader { g in
            let gap: CGFloat = 8
            let total = max(0, g.size.width - gap)
            let lw = (total * pair.ratio).rounded()
            HStack(spacing: 0) {
                pane(left).frame(width: lw)
                handle(total: total, origin: g.frame(in: .global).minX)
                    .frame(width: gap)
                pane(right).frame(width: max(0, total - lw))
            }
        }
    }

    private func pane(_ tab: Tab) -> some View {
        let current = tab.id == model.selectedID
        return WebViewHost(webView: tab.webView, cornerRadius: cornerRadius, glass: model.glassBacking(for: tab), glassFill: tab.glassFill ?? model.glassConfig.light.fill)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(current ? 0.85 : 0), lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.15), value: current)
    }

    private func handle(total: CGFloat, origin: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .overlay { Capsule().fill(.primary.opacity(0.35)).frame(width: 3, height: 36) }
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in if total > 0 { model.setSplitRatio(Double((v.location.x - origin) / total)) } }
            )
            .contextMenu {
                Button("Swap Panes") { model.swapSplit() }
                Button("Separate") { model.endSplit(containing: left) }
            }
            .help("Drag to resize. Right-click to swap or separate.")
    }
}

/// A link opened over the page.
struct PeekCard: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .contentShape(Rectangle())
                .onTapGesture { model.closePeek() }
            VStack(spacing: 0) {
                PeekBar(model: model, tab: tab)
                WebViewHost(webView: tab.webView, cornerRadius: 0, glass: model.glassBacking(for: tab), glassFill: tab.glassFill ?? model.glassConfig.light.fill)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
            .padding(.horizontal, 56)
            .padding(.vertical, 22)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

/// The bar over a Peek: close, what the page is, Spark's summary, open beside or as a tab.
struct PeekBar: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { model.closePeek() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable).help("Close (Esc)")
                if tab.isLoading { ProgressView().controlSize(.mini) }
                Text(tab.url?.host ?? "").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(tab.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Button { Task { await model.summarizePeek() } } label: {
                    Group {
                        if model.peekBusy { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)) }
                    }
                    .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.pressable).help("Ask Spark what this page is")
                .disabled(model.peekBusy)
                Button { model.peekToSplit() } label: {
                    Image(systemName: "rectangle.split.2x1").font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.pressable).help("Open beside this page")
                .disabled(model.selected?.url == nil)
                Button { model.keepPeek() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .semibold))
                        Text("Open as Tab").font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.pressable).help("Keep it as a tab (⌘O)")
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(Color(nsColor: model.glassColor))
            if !model.peekSummary.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(.purple)
                        .padding(.top, 2)
                    Text(AskPanel.markdown(model.peekSummary)).font(.system(size: 12.5))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color(nsColor: model.glassColor))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

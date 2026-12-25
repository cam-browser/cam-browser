import SwiftUI
import WebKit

struct ContentView: View {
    @Bindable var model: BrowserModel
    @FocusState private var addressFocused: Bool
    @Namespace private var glassNS

    var body: some View {
        Group {
            if model.tabLayout == .horizontal { horizontalLayout } else { verticalLayout }
        }
        .animation(.spring(duration: 0.35), value: model.sidebarShown)
        .overlay {
            if model.agentActive {
                AgentGlow(cornerRadius: model.isFullScreen ? 0 : 16)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: model.agentActive)
        .overlay(alignment: .top) {
            if model.bar.open {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.12).contentShape(Rectangle()).onTapGesture { model.closeCommandBar() }
                    CommandBarView(model: model).padding(.top, 96)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, model.glassIsDark ? .dark : .light)
        .background(
            ZStack {
                BehindWindowBlur(opacity: model.effectiveOpacity, color: model.glassColor, tint: model.glassTint,
                                 cornerRadius: model.isFullScreen ? 0 : 16)
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: model.glassColor))
        .background(WindowConfigurator())
        .background { ExtraShortcuts(model: model) }
        .sheet(isPresented: Binding(get: { model.magnetResult != nil }, set: { if !$0 { model.magnetResult = nil } })) {
            if let md = model.magnetResult { MagnetResultView(model: model, markdown: md) }
        }
        .sheet(isPresented: $model.historyOpen) { HistoryView(model: model) }
        .sheet(isPresented: Binding(get: { model.spaceEditor != nil }, set: { if !$0 { model.spaceEditor = nil } })) {
            if let d = model.spaceEditor { SpaceEditorView(model: model, draft: d) }
        }
        .sheet(isPresented: $model.onboardingOpen) { OnboardingView(model: model) }
        .frame(minWidth: 760, minHeight: 460)
        .onChange(of: model.selected?.url) { syncAddress() }
        .onChange(of: addressFocused) { _, f in model.addressEditing = f }
        .onChange(of: model.selectedID) {
            // Switching tabs always shows that tab's address (drop any half-typed text).
            model.syncAddressBar(to: model.selected?.url, force: true)
            if model.selected?.url != nil { addressFocused = false; model.focusPage() }
        }
        .onChange(of: model.focusAddressRequest) {
            if model.tabLayout == .vertical && !model.sidebarShown {
                withAnimation(.spring(duration: 0.3)) { model.sidebarPeek = true }
            }
            if model.tabLayout == .horizontal && model.isFullScreen { withAnimation(.spring(duration: 0.3)) { model.topPeek = true } }
            addressFocused = true
        }
        .onChange(of: addressFocused) { _, focused in
            // Typed an address in the slid-in sidebar → let it slide away again.
            if !focused && !model.sidebarShown {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    withAnimation(.spring(duration: 0.3)) { model.sidebarPeek = false }
                }
            }
        }
        // Focus the address bar at launch only when there's no page to look at.
        .onAppear {
            syncAddress()
            // macOS focuses the first text field of a new window by itself; with a page open, hand
            // focus back to the page right after (the next run-loop turn, after AppKit's choice).
            DispatchQueue.main.async {
                let hasPage = model.selected?.url != nil
                addressFocused = !hasPage
                if hasPage, let w = model.selected?.webView { w.window?.makeFirstResponder(w) }
            }
        }
        // Only Cam's own window: a page's video full screen (YouTube) opens WebKit's own window,
        // whose notifications must not change Cam's layout or pull the page back mid-transition.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) {
            guard let w = $0.object as? NSWindow, w === WindowConfigurator.lights.window else { return }
            model.fullScreenChanged(true, window: w)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) {
            guard let w = $0.object as? NSWindow, w === WindowConfigurator.lights.window else { return }
            model.fullScreenChanged(false, window: w)
        }
    }

    /// Background for the slid-in sidebar: solid in full screen, glass in a window.
    @ViewBuilder private var peekBackground: some View {
        if model.isFullScreen {
            Rectangle().fill(Color(nsColor: model.glassColor))
                .shadow(color: .black.opacity(0.35), radius: 16, x: 4)
        } else {
            Color.clear
                .glassEffect(.regular.tint(Color(nsColor: model.glassColor).opacity(0.55)),
                             in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 14, x: 3)
        }
    }

    private func syncAddress() { model.syncAddressBar(to: model.selected?.url) }

    // MARK: layouts

    /// Vertical tabs: the glass sidebar (resizable) + the page.
    private var verticalLayout: some View {
        let fs = model.isFullScreen
        let w = CGFloat(model.sidebarWidth)
        return ZStack(alignment: .topLeading) {
            HStack(spacing: fs ? 0 : 10) {
                if model.sidebarShown {
                    sidebar
                        .frame(width: w, alignment: .leading)
                        .padding(fs ? 10 : 0)
                        .overlay(alignment: .trailing) { resizeHandle }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                webArea
            }
            // Window: a glass margin (and room for the traffic lights when the sidebar is hidden).
            // Full screen: the page touches every edge.
            .padding(.top, fs ? 0 : (model.sidebarShown ? 11 : 36))
            .padding([.leading, .trailing, .bottom], fs ? 0 : 10)

            if !model.sidebarShown {
                // Hot zone at the left edge reveals the sidebar.
                Color.clear
                    .frame(width: 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { if $0 { withAnimation(.spring(duration: 0.3)) { model.sidebarPeek = true } } }

                if model.sidebarPeek {
                    sidebar
                        .frame(width: w, alignment: .leading)
                        .padding(10)
                        .background(peekBackground)
                        .padding(fs ? 0 : 8)
                        .padding(.top, fs ? 0 : 24)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .onHover { inside in
                            guard !inside else { return }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                // Stay open while typing in the address bar or a panel is open.
                                if !addressFocused && !model.showOpacityPanel && !model.askOpen {
                                    withAnimation(.spring(duration: 0.3)) { model.sidebarPeek = false }
                                }
                            }
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
        }
    }

    /// Drag the sidebar's edge to make it narrower or wider (remembered).
    private var resizeHandle: some View {
        Color.clear
            .frame(width: 10)
            .contentShape(Rectangle())
            .offset(x: 7)
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        if model.sidebarDragStart == 0 { model.sidebarDragStart = model.sidebarWidth }
                        model.sidebarWidth = min(420, max(190, model.sidebarDragStart + g.translation.width))
                    }
                    .onEnded { _ in model.sidebarDragStart = 0; model.saveSidebarWidth() }
            )
            .help("Drag to resize the sidebar")
    }

    /// Horizontal tabs: Safari-like top bar + tab strip, panels float over the page's right side.
    private var horizontalLayout: some View {
        let fs = model.isFullScreen
        // Full screen keeps the bars where they are; hidden by choice, they slide down from the top edge.
        let pinned = !fs || model.topBarsInFullScreen
        let barsVisible = !fs || model.topPeek
        return ZStack(alignment: .top) {
            VStack(spacing: 6) {
                if pinned { topBars.padding(.horizontal, fs ? 10 : 0).padding(.top, fs ? 8 : 0) }
                webArea
                    .overlay(alignment: .topLeading) {
                        if !model.suggester.rows.isEmpty {
                            suggestionList.frame(width: 520).padding(.leading, 120).padding(.top, 4)
                                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                        }
                    }
                    .overlay(alignment: .topTrailing) { floatingPanels }
            }
            .padding(.top, fs ? 0 : 8)
            .padding([.leading, .trailing, .bottom], fs ? 0 : 10)

            if !pinned {
                // Bars hidden in full screen: they slide down when the pointer reaches the top edge.
                Color.clear.frame(height: 6).frame(maxWidth: .infinity).contentShape(Rectangle())
                    .onHover { if $0 { withAnimation(.spring(duration: 0.3)) { model.topPeek = true } } }
                if barsVisible {
                    topBars
                        .padding(10)
                        .background(Rectangle().fill(Color(nsColor: model.glassColor)).shadow(color: .black.opacity(0.3), radius: 12, y: 3))
                        .onHover { inside in
                            guard !inside else { return }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                if !addressFocused && !model.showOpacityPanel {
                                    withAnimation(.spring(duration: 0.3)) { model.topPeek = false }
                                }
                            }
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .animation(Motion.smooth, value: model.askOpen)
        .animation(Motion.smooth, value: model.magnetOpen)
        .animation(Motion.smooth, value: model.usageOpen)
        .animation(Motion.snappy, value: model.tabs.count)
        .animation(Motion.snappy, value: model.suggester.rows.count)
    }

    /// Top bar (traffic lights · nav · address · buttons) + favorites + tab strip.
    private var topBars: some View {
        let tab = model.selected
        return GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Color.clear.frame(width: model.isFullScreen ? 0 : 62, height: 1)
                    navButtons(tab: tab)
                    addressField(tab: tab).frame(maxWidth: 680)
                    ExtensionButtons()
                    Spacer(minLength: 0)
                    bottomButtons(showSidebarToggle: false)
                }
                .frame(height: 34)
                if !model.bookmarks.items.isEmpty { FavoritesBar(model: model) }
                ScrollViewReader { strip in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        let pinned = model.pinnedTabs(in: model.spaceID)
                        let folders = model.folders(in: model.spaceID)
                        if model.spaces.count > 1, let space = model.currentSpace {
                            SpaceMenuButton(model: model, spaces: model.spaces, space: space)
                        }
                        ForEach(pinned) { t in
                            HTabPill(tab: t, selected: t.id == model.selected?.id, glassNS: glassNS,
                                     onSelect: { Motion.run(Motion.snappy) { model.selectedID = t.id } },
                                     onClose: { model.close(t) })
                                .tourAnchor(.tabs, when: t.id == model.selected?.id)
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                        ForEach(folders) { HFolderPill(model: model, folder: $0) }
                        if !pinned.isEmpty || !folders.isEmpty {
                            Capsule().fill(.primary.opacity(0.2)).frame(width: 1.5, height: 16)
                        }
                        ForEach(model.openTabs(in: model.spaceID)) { t in
                            HTabPill(tab: t, selected: t.id == model.selected?.id, glassNS: glassNS,
                                     onSelect: { Motion.run(Motion.snappy) { model.selectedID = t.id } },
                                     onClose: { model.close(t) })
                                .tourAnchor(.tabs, when: t.id == model.selected?.id)
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                        Button { model.newTabCommand() } label: {
                            Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                                .frame(width: 30, height: 28).contentShape(Rectangle()).hoverLight(9)
                        }
                        .buttonStyle(.pressable).foregroundStyle(.secondary).help("New tab (⌘T)")
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 32)
                // More tabs than fit: the one you're on is always in view.
                .onAppear { strip.scrollTo(model.selectedID, anchor: .center) }
                .onChange(of: model.selectedID) { _, id in
                    DispatchQueue.main.async { withAnimation(Motion.snappy) { strip.scrollTo(id, anchor: .center) } }
                }
                }
            }
        }
    }

    /// Panels that live in the sidebar in vertical mode float over the page here.
    @ViewBuilder private var floatingPanels: some View {
        let tab = model.selected
        let any = model.askOpen || model.usageOpen || model.magnetOpen || model.cpuHogID != nil || model.playingElsewhere != nil
            || !model.downloads.isEmpty || (tab.map { $0.pendingSave != nil || !model.loginMatches.isEmpty } ?? false)
        if any {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    panelsStack(tab: tab)
                    if !model.downloads.isEmpty { DownloadsList(model: model) }
                }
                .padding(12)
            }
            .frame(width: 320)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    // MARK: shared pieces

    private func navButtons(tab: Tab?, share: Bool = true) -> some View {
        HStack(spacing: 2) {
            navButton("chevron.left", enabled: tab?.canGoBack ?? false) { tab?.webView.goBack() }
                .contextMenu { historyMenu(tab, back: true) }
            navButton("chevron.right", enabled: tab?.canGoForward ?? false) { tab?.webView.goForward() }
                .contextMenu { historyMenu(tab, back: false) }
            navButton(tab?.isLoading == true ? "xmark" : "arrow.clockwise", enabled: tab?.url != nil) {
                guard let w = tab?.webView else { return }
                if w.isLoading { w.stopLoading() } else { w.reload() }
            }
            .contextMenu {
                Button("Reload Without Cache") { model.hardReload() }
                Button("Clear Cookies for This Site") { model.clearSiteData() }
            }
            // Native share menu: AirDrop, Messages, Notes, Mail…
            if share, let u = tab?.url {
                ShareLink(item: u, subject: Text(tab?.title ?? "")) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                        .hoverLight(8)
                }
                .buttonStyle(.pressable)
                .help("Share")
            }
        }
    }

    /// Right-click Back or Forward: the pages this tab has been on.
    @ViewBuilder private func historyMenu(_ tab: Tab?, back: Bool) -> some View {
        if let w = tab?.webView, tab?.isAsleep == false {
            let items = back ? Array(w.backForwardList.backList.reversed()) : w.backForwardList.forwardList
            ForEach(Array(items.prefix(12).enumerated()), id: \.offset) { _, item in
                Button(item.title?.isEmpty == false ? item.title! : item.url.absoluteString) { w.go(to: item) }
            }
        }
    }

    @ViewBuilder private func panelsStack(tab: Tab?) -> some View {
        if let playing = model.playingElsewhere {
            NowPlayingCard(model: model, tab: playing)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if model.askOpen {
            AskPanel(model: model)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if model.usageOpen {
            TabMemoryPanel(model: model)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if let id = model.cpuHogID, let hog = model.tabs.first(where: { $0.id == id }) {
            CPUHogStrip(model: model, tab: hog)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if model.magnetOpen {
            MagnetPanel(model: model)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if let tab, tab.pendingSave != nil || !model.loginMatches.isEmpty {
            LoginStrip(model: model, tab: tab)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// The bottom bar adapts to the sidebar's width (190–420 pt): first the memory line goes,
    /// then the tab count. The agent-control icon always stays visible.
    private func bottomButtons(showSidebarToggle: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            bottomRow(showSidebarToggle: showSidebarToggle, spacing: 8, detail: 2)
            bottomRow(showSidebarToggle: showSidebarToggle, spacing: 6, detail: 1)
            bottomRow(showSidebarToggle: showSidebarToggle, spacing: 4, detail: 0)
        }
    }

    private func bottomRow(showSidebarToggle: Bool, spacing: CGFloat, detail: Int) -> some View {
        HStack(spacing: spacing) {
            Button { model.showOpacityPanel.toggle() } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .hoverLight(15)
            }
            .buttonStyle(.pressable)
            .glassEffect(.regular.interactive(), in: Circle())
            .tourAnchor(.glass)
            .help("Opacity")
            .popover(isPresented: $model.showOpacityPanel, arrowEdge: .top) {
                OpacityPanel(model: model)
            }
            Button { withAnimation(.spring(duration: 0.3)) { model.askOpen.toggle() }
                     if model.askOpen { model.askFocusRequest += 1 } } label: {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .hoverLight(15)
            }
            .buttonStyle(.pressable)
            .glassEffect(model.askOpen ? .regular.tint(.purple.opacity(0.35)).interactive() : .regular.interactive(),
                         in: Circle())
            .tourAnchor(.ask)
            .help("Ask about this page (⌘J)")
            Button { withAnimation(.easeInOut(duration: 0.5)) { model.nightOn.toggle() } } label: {
                Image(systemName: model.nightOn ? "moon.stars.fill" : "moon")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.nightOn ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .hoverLight(15)
            }
            .buttonStyle(.pressable)
            .glassEffect(model.nightOn ? .regular.tint(.orange.opacity(0.35)).interactive() : .regular.interactive(),
                         in: Circle())
            .help(model.nightOn ? L("Turn night glass off") : L("Turn night glass on"))
            Button { model.magnetOpen.toggle() } label: {
                Image(systemName: "paperclip").font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .hoverLight(15)
                    .overlay(alignment: .topTrailing) {
                        if !model.magnet.items.isEmpty {
                            Text("\(model.magnet.items.count)")
                                .font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(AgentPalette.orange))
                                .offset(x: 3, y: -2)
                        }
                    }
            }
            .buttonStyle(.pressable)
            .glassEffect(model.magnetOpen ? .regular.tint(AgentPalette.orange.opacity(0.35)).interactive() : .regular.interactive(),
                         in: Circle())
            .tourAnchor(.magnet)
            .help("Magnet (⌘⇧M)")
            .onDrop(of: [.image, .url, .plainText], isTargeted: nil) { MagnetDrop.handle($0, model: model) }
            if showSidebarToggle {
                Button { model.toggleSidebar() } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                        .hoverLight(15)
                }
                .buttonStyle(.pressable)
                .glassEffect(.regular.interactive(), in: Circle())
                .help(model.sidebarShown ? L("Hide sidebar (⌘S)") : L("Pin sidebar (⌘S)"))
                Spacer(minLength: detail == 0 ? 0 : 4)
            }
            if model.agentControlEnabled {
                SettingsLink {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(AgentPalette.orange)
                }
                .buttonStyle(.pressable)
                .help(L("AI agents on this Mac can use Cam. Click to see who is connected or turn it off (Settings → Agents)."))
            }
            if detail >= 1 {
            Button { Motion.run(Motion.smooth) { model.openUsagePanel(!model.usageOpen) } } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(model.tabs.count == 1 ? "1 tab" : "\(model.tabs.count) tabs")
                        .contentTransition(.numericText())
                    if detail >= 2 && model.usageTotal > 0 {
                        Text(ProcUsage.format(model.usageTotal)).monospacedDigit()
                    }
                }
                .font(.system(size: 10.5))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(model.usageOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
            .buttonStyle(.pressable)
            .help("Tab memory")
            }
        }
    }

    // MARK: sidebar: traffic lights + nav · address · vertical tabs · bottom bar

    private func sidebarTopRow(tab: Tab?, share: Bool) -> some View {
        HStack(spacing: 2) {
            // Room for the traffic lights; in full screen they only appear on hover, over the bar.
            Color.clear.frame(width: (model.isFullScreen || !model.sidebarShown) ? 0 : 66, height: 1)
            Spacer(minLength: 0)
            navButtons(tab: tab, share: share)
        }
    }

    private var sidebar: some View {
        let tab = model.selected
        return GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    sidebarTopRow(tab: tab, share: true)
                    sidebarTopRow(tab: tab, share: false)
                }
                .frame(height: 28)

                addressField(tab: tab)
                ExtensionButtons().frame(maxWidth: .infinity, alignment: .leading)

                if !model.suggester.rows.isEmpty {
                    suggestionList
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }

                panelsStack(tab: tab)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        if !model.bookmarks.items.isEmpty {
                            FavoritesSection(model: model)
                            Divider().opacity(0.4).padding(.vertical, 2)
                        }
                        if model.spaces.count > 1, let space = model.currentSpace {
                            SpaceHeader(model: model, space: space, canDelete: true)
                        }
                        let pinned = model.pinnedTabs(in: model.spaceID)
                        let folders = model.folders(in: model.spaceID)
                        ForEach(pinned) { tabRow($0) }
                        ForEach(folders) { f in
                            FolderRow(model: model, folder: f, count: model.tabs.filter { $0.folderID == f.id }.count)
                            ForEach(model.shownTabs(in: f)) { tabRow($0).padding(.leading, 14) }
                        }
                        if !pinned.isEmpty || !folders.isEmpty { Divider().opacity(0.4).padding(.vertical, 2) }
                        ForEach(model.openTabs(in: model.spaceID)) { tabRow($0) }
                        Button { model.newTabCommand() } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                                    .frame(width: 18)
                                Text("New Tab").font(.system(size: 13))
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .contentShape(Rectangle())
                            .hoverLight(10)
                        }
                        .buttonStyle(.pressable)
                        .foregroundStyle(.secondary)
                        .help("New tab (⌘T)")
                    }
                    .padding(.vertical, 2)
                }

                if !model.downloads.isEmpty {
                    DownloadsList(model: model)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if model.spaces.count > 1 { SpaceDock(model: model, spaces: model.spaces, current: model.spaceID) }
                bottomButtons(showSidebarToggle: true)
            }
            // Panels slide instead of popping.
            .animation(Motion.smooth, value: model.askOpen)
            .animation(Motion.smooth, value: model.magnetOpen)
            .animation(Motion.smooth, value: model.usageOpen)
            .animation(Motion.smooth, value: model.cpuHogID)
            .animation(Motion.smooth, value: model.downloads.count)
            .animation(Motion.smooth, value: model.loginMatches.count)
            .animation(Motion.smooth, value: model.selected?.pendingSave != nil)
            .animation(Motion.snappy, value: model.suggester.rows.count)
            .animation(Motion.snappy, value: model.tabs.count)
            .animation(Motion.smooth, value: model.playingElsewhere?.id)
            .animation(Motion.snappy, value: model.spaces.count)
        }
    }

    private func tabRow(_ t: Tab) -> some View {
        TabRow(tab: t, selected: t.id == model.selected?.id, glassNS: glassNS,
               onSelect: { Motion.run(Motion.snappy) { model.selectedID = t.id } },
               onClose: { model.close(t) })
            .tourAnchor(.tabs, when: t.id == model.selected?.id)
            .transition(.asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .top)),
                removal: .opacity.combined(with: .scale(scale: 0.85))))
    }

    private var suggestionList: some View {
        SuggestionList(suggester: model.suggester) { row in
            if let u = row.target { open(u) }
            addressFocused = false
        }
    }

    private func open(_ url: URL) {
        if let tab = model.selected { tab.load(url) } else { model.newTab(url: url) }
    }

    /// Plain http to anything but this Mac.
    private func isInsecure(_ url: URL?) -> Bool {
        guard url?.scheme == "http", let h = url?.host?.lowercased() else { return false }
        return !["localhost", "127.0.0.1", "::1", "[::1]"].contains(h)
    }

    /// While you're not typing, the bar shows only the site, cut at the front if it's long: in a narrow
    /// sidebar "https://bank.com.evil.example/…" would otherwise read as "https://bank.com".
    private func shownSite(_ tab: Tab?) -> String? {
        guard !addressFocused, let u = tab?.url, ["http", "https"].contains(u.scheme ?? ""), let host = u.host,
              model.addressText == u.absoluteString else { return nil }
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return u.port.map { "\(name):\($0)" } ?? name
    }

    /// With "Show the full address" on: what follows the site (path, query, fragment), as the page's address has it
    /// (still percent-encoded: decoding could put look-alike or right-to-left characters in the bar).
    private func shownPath(_ tab: Tab?) -> String {
        guard TabSettings.shared.fullAddress, let u = tab?.url, let c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return "" }
        var rest = c.percentEncodedPath == "/" ? "" : c.percentEncodedPath
        if let q = c.percentEncodedQuery, !q.isEmpty { rest += "?" + q }
        if let f = c.percentEncodedFragment, !f.isEmpty { rest += "#" + f }
        return rest
    }

    private func addressField(tab: Tab?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: tab?.url?.scheme == "https" ? "lock.fill" : (isInsecure(tab?.url) ? "exclamationmark.triangle.fill" : "magnifyingglass"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isInsecure(tab?.url) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .help(isInsecure(tab?.url) ? L("Not secure: this page isn't encrypted (http). Don't enter passwords or card numbers.") : "")
            if isInsecure(tab?.url) && !addressFocused {
                Text("Not Secure").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange).fixedSize()
            }
            let site = shownSite(tab)
            TextField("Search or enter address", text: $model.addressText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .pointerStyle(.horizontalText)
                .foregroundStyle(site == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear))
                .overlay(alignment: .leading) {
                    if let site {
                        // The site always gets its room first and is cut at the front if it must be; the rest of the
                        // address takes what is left and is cut at the end. So a long path can never push the site out,
                        // and a long fake host still shows its real ending.
                        HStack(spacing: 0) {
                            Text(site).lineLimit(1).truncationMode(.head).layoutPriority(1)
                            Text(shownPath(tab)).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 13))
                        .padding(.trailing, 42)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .focused($addressFocused)
                .overlay(alignment: .trailing) {
                    if let u = tab?.url, ["http", "https"].contains(u.scheme ?? ""), !addressFocused {
                        let fav = model.bookmarks.contains(u)
                        let glassOn = tab?.glassOn == true
                        HStack(spacing: 0) {
                        Button { model.toggleGlass() } label: {
                            Image(systemName: "cube.transparent")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(glassOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                        .help(glassOn ? L("Turn Glass Mode off for this site (⌥⌘G)") : L("Glass Mode: this site on Cam's glass (⌥⌘G)"))
                        Button { model.toggleBookmark() } label: {
                            Image(systemName: fav ? "star.fill" : "star")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(fav ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
                                .frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                        .help(fav ? "Remove from Favorites (⌘D)" : "Add to Favorites (⌘D)")
                        }
                    }
                }
                .onSubmit {
                    if let u = model.suggester.highlighted?.target { open(u) } else { model.submit(model.addressText) }
                    addressFocused = false
                }
                .onKeyPress(.downArrow) { model.suggester.move(1) ? .handled : .ignored }
                .onKeyPress(.upArrow) { model.suggester.move(-1) ? .handled : .ignored }
                .onKeyPress(.escape) {
                    // Back to the page's own address, like other browsers.
                    model.syncAddressBar(to: model.selected?.url, force: true)
                    addressFocused = false
                    return .handled
                }
                .onChange(of: model.addressText) { _, text in
                    // Only what the user typed: not an address Cam put there itself.
                    if addressFocused && text != model.addressSynced {
                        model.suggester.update(text, model: model, isPrivate: model.selected?.isPrivate ?? false)
                    } else {
                        model.suggester.clear()
                    }
                }
                .onChange(of: addressFocused) { _, focused in if !focused { model.suggester.clear() } }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            if let tab, tab.isLoading {
                GeometryReader { g in
                    Capsule().fill(.tint.opacity(0.8))
                        .frame(width: max(8, g.size.width * tab.progress), height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
                .animation(.easeOut(duration: 0.2), value: tab.progress)
            }
        }
        .fieldClick(focused: addressFocused, trailing: ["http", "https"].contains(tab?.url?.scheme ?? "") ? 34 : 0) { addressFocused = true }
        .glassEffect(.regular, in: Capsule())
        .tourAnchor(.address)
    }

    private func navButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
                .hoverLight(8, on: enabled ? nil : false)
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    // MARK: page

    private var webArea: some View {
        ZStack {
            Group {
                if let pair = model.activeSplit, let l = model.tabs.first(where: { $0.id == pair.left }),
                   let r = model.tabs.first(where: { $0.id == pair.right }) {
                    SplitArea(model: model, pair: pair, left: l, right: r, cornerRadius: model.isFullScreen ? 0 : 14)
                } else if let tab = model.selected, tab.url != nil {
                    // Rounded by the layer itself (GPU), not a SwiftUI mask redrawn every frame.
                    WebViewHost(webView: tab.webView, cornerRadius: model.isFullScreen ? 0 : 14,
                                glass: model.glassBacking(for: tab), glassFill: tab.glassFill ?? model.glassConfig.light.fill)
                } else {
                    StartPageView(model: model)
                        .clipShape(RoundedRectangle(cornerRadius: model.isFullScreen ? 0 : 14, style: .continuous))
                }
            }
            .id(model.activeSplit.map { "\($0.left)\($0.right)" } ?? model.selected?.id.uuidString)
            .transition(.opacity.combined(with: .scale(scale: 0.99)))
            .opacity(model.introPlaying ? 0 : 1)
            .tourAnchor(.page)
        }
        .animation(Motion.fade, value: model.activeSplit == nil ? model.selected?.id : nil)
        .overlay {
            if let p = model.peek { PeekCard(model: model, tab: p) }
        }
        .overlay(alignment: .topTrailing) {
            if model.findOpen { FindBar(model: model).padding(12).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .overlay(alignment: .top) {
            if let t = model.toast {
                Text(t).font(.system(size: 15, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.top, 14)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.findOpen)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .overlay(alignment: .top) {
            if model.race.phase != .idle {
                WikiRacePanel(model: model).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.buddy.enabled && !model.agentActive {
                WatchBuddyBubble(model: model).transition(.opacity)
            }
        }
        .animation(Motion.smooth, value: model.race.phase)
        .animation(Motion.smooth, value: model.buddy.enabled)
        .overlay {
            if model.agentActive {
                AgentMascotLayer(model: model)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .overlay {
            // Night glass: warm the page a little in the evening.
            Color(red: 1, green: 0.55, blue: 0.2)
                .opacity(0.10 * model.nightFactor)
                .blendMode(.multiply)
                .clipShape(RoundedRectangle(cornerRadius: model.isFullScreen ? 0 : 14, style: .continuous))
                .allowsHitTesting(false)
        }
        // No drop shadow: an offscreen shadow pass on a page-sized view made window animations
        // (Stage Manager, resizing) stutter. A hairline border keeps the page edge crisp instead.
        .overlay {
            RoundedRectangle(cornerRadius: model.isFullScreen ? 0 : 14, style: .continuous)
                .strokeBorder(.black.opacity(model.isFullScreen ? 0 : 0.12), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

/// Shortcuts that work besides the ones in the menus. macOS moves some menu shortcuts to other keys on
/// non-US keyboards (⌘, becomes ⌘Ö on a Turkish one); the keys the tour and the command bar name work everywhere.
private struct ExtraShortcuts: View {
    let model: BrowserModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ZStack {
            Button("") { model.zoom(1) }
                .keyboardShortcut("=", modifiers: .command, localization: .custom)
            Button("") { openSettings() }
                .keyboardShortcut(",", modifiers: .command, localization: .custom)
            Button("") { model.splitCommand() }
                .keyboardShortcut("=", modifiers: .control, localization: .custom)     // where "=" is itself typed with ⇧
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// ⌘F: find in page. Enter = next, ⇧Enter = previous, Esc = close.
struct FindBar: View {
    @Bindable var model: BrowserModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Find in page", text: $model.findText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .frame(width: 170, height: 34)
                .fieldClick(focused: focused) { focused = true }
                .focused($focused)
                .onSubmit { model.find(backwards: NSEvent.modifierFlags.contains(.shift)) }
                .onChange(of: model.findText) { model.find() }
                .onExitCommand { model.findOpen = false }
            if model.findNotFound {
                Text("No matches").font(.system(size: 11)).foregroundStyle(.red)
            }
            Button { model.find(backwards: true) } label: { Image(systemName: "chevron.up") }.buttonStyle(.pressable)
            Button { model.find() } label: { Image(systemName: "chevron.down") }.buttonStyle(.pressable)
            Button { model.findOpen = false } label: { Image(systemName: "xmark") }.buttonStyle(.pressable)
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 12)
        .frame(height: 34)
        .glassEffect(.regular, in: Capsule())
        // Again a moment later: while the bar slides in, the page or the address bar can still hold the keyboard.
        .onAppear { focused = true; DispatchQueue.main.async { focused = true } }
        .onChange(of: model.findFocusRequest) { focused = true }
    }
}

/// Password vault strip: fill a saved login (Touch ID) or offer to save a new one.
struct LoginStrip: View {
    @Bindable var model: BrowserModel
    let tab: Tab

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let p = tab.pendingSave {
                Label("Save password for \(p.url.host ?? "")?", systemImage: "key.fill")
                    .font(.system(size: 12, weight: .semibold))
                if !p.username.isEmpty {
                    Text(p.username).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack {
                    Button("Save") { model.savePending(tab) }
                        .buttonStyle(.glassProminent)
                    Button("Not Now") { tab.pendingSave = nil }
                        .buttonStyle(.glass)

                }
                .controlSize(.small)
                Button("Never offer to save passwords") {
                    tab.pendingSave = nil
                    TabSettings.shared.offerToSavePasswords = false
                    model.showToast(L("Off. Settings → General → Passwords turns it back on."), seconds: 4)
                }
                .buttonStyle(.pressable).font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                ForEach(model.loginMatches.prefix(3)) { entry in
                    Button { Task { await model.fill(entry) } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "key.fill").font(.system(size: 11))
                                .foregroundStyle(.yellow)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.username.isEmpty ? L("(no username)") : entry.username)
                                    .font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text("Fill with Touch ID").font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "touchid").font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
        .padding(10)
        .glassEffect(.regular.tint(.yellow.opacity(0.10)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// "Ask the page": question box + the AI's answer, inside the sidebar.
struct AskPanel: View {
    @Bindable var model: BrowserModel
    @FocusState private var focused: Bool
    private var answerHeight = State(initialValue: CGFloat(20))

    init(model: BrowserModel) { self.model = model }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.purple)
                TextField("Ask about this page…", text: $model.askQuestion, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...4)
                    .focused($focused)
                    .onSubmit { Task { await model.ask(model.askQuestion) } }
                    .pointerStyle(.horizontalText)
                if model.askBusy { ProgressView().controlSize(.small) }
            }
            if !model.askAnswer.isEmpty {
                ScrollView {
                    Text(Self.markdown(model.askAnswer))
                        .font(.system(size: 12.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight.wrappedValue = $0 }
                }
                .frame(height: min(260, answerHeight.wrappedValue))     // as tall as the answer, then it scrolls
            } else if model.askBusy {
                Text("Reading the page…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .glassEffect(.regular.tint(.purple.opacity(0.10)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onChange(of: model.askFocusRequest) { focused = true }
        .onAppear { focused = true }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

struct OpacityPanel: View {
    @Bindable var model: BrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Opacity").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(Int(model.glassOpacity * 100))%")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                Slider(value: $model.glassOpacity, in: 0...1)
                Image(systemName: "circle.fill").foregroundStyle(.secondary)
            }
            Text("Left: clear glass. Right: fully opaque in the page's background colour.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Divider()
            Toggle("Tint the glass with the page's background", isOn: $model.pageTintEnabled)
                .font(.system(size: 12))
            Divider()
            HStack {
                Label(Vault.shared.loaded ? L("Passwords: \(Vault.shared.count) saved") : L("Password vault"),
                      systemImage: "key.fill")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            HStack {
                Button("Import from Passwords…") {
                    model.showOpacityPanel = false
                    DispatchQueue.main.async { Vault.shared.importFromPasswordsApp() }
                }
                Button("Delete All…", role: .destructive) {
                    model.showOpacityPanel = false
                    DispatchQueue.main.async { confirmDeleteVault() }
                }
                .disabled(Vault.shared.loaded && Vault.shared.count == 0)
            }
            .controlSize(.small)
            if let err = Vault.shared.lastError {
                Text(err).font(.system(size: 10)).foregroundStyle(.red)
            }
            Divider()
            Picker("Tabs", selection: Binding(get: { model.tabLayout }, set: { v in Motion.run(Motion.smooth) { model.tabLayout = v } })) {
                Text("Vertical").tag(TabLayout.vertical)
                Text("Horizontal").tag(TabLayout.horizontal)
            }
            .pickerStyle(.segmented)
            .font(.system(size: 12))
            if model.isDefaultBrowser {
                Label("Cam is your default browser", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 12)).foregroundStyle(.green)
            } else {
                Button("Make Cam the Default Browser") { model.makeDefaultBrowser() }
                    .controlSize(.small)
            }
            Toggle("Light trackpad haptics", isOn: $model.hapticsEnabled)
                .font(.system(size: 12))
            Toggle("Block ads and trackers", isOn: $model.adBlockEnabled)
                .font(.system(size: 12))
            Toggle("Reject cookie banners", isOn: $model.cookieBannersEnabled)
                .font(.system(size: 12))
            Toggle("Remove tracking from links", isOn: $model.cleanLinksEnabled)
                .font(.system(size: 12))
            Button("Clear Browsing Data…") {
                model.showOpacityPanel = false
                DispatchQueue.main.async { model.askToClearData() }
            }
            .controlSize(.small)
            if BrowserModel.adaptiveDarkShipped {
                Toggle("Darken pages in Dark Mode", isOn: $model.adaptiveDark)
                    .font(.system(size: 12))
            }
            Text("🌙 Night glass: toggle it with the moon button below. In Dark Mode the glass darkens too.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Divider()
            SettingsLink { Label("All Settings, AI & Agents…", systemImage: "gearshape") }
                .controlSize(.small)
                .simultaneousGesture(TapGesture().onEnded { model.showOpacityPanel = false })
        }
        .padding(14)
        .frame(width: 260)
        // Always readable: the balloon is filled with the glass's own colour (not see-through like the
        // window can be), and the text is light or dark to match that colour.
        .environment(\.colorScheme, model.glassIsDark ? .dark : .light)
        .presentationBackground {
            ZStack {
                Rectangle().fill(.regularMaterial)
                Color(nsColor: model.glassColor).opacity(0.82)
            }
        }
    }
}

/// One row in the vertical tab list.
@MainActor
func confirmDeleteVault() {
    Vault.shared.loadIfNeeded(byUser: true)
    let a = NSAlert()
    a.messageText = Vault.shared.loaded ? L("Permanently delete \(Vault.shared.count) passwords from Cam?")
        : L("Permanently delete all saved passwords from Cam?")
    a.informativeText = L("This can't be undone. Your passwords in the Apple Passwords app aren't affected.")
    a.alertStyle = .warning
    a.addButton(withTitle: L("Delete"))
    a.addButton(withTitle: L("Cancel"))
    if a.runModal() == .alertFirstButtonReturn { Vault.shared.deleteAll() }
}

struct TabRow: View {
    let tab: Tab
    let selected: Bool
    let glassNS: Namespace.ID
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        TabRowLabel(tab: tab, selected: selected, onClose: onClose)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture(perform: onSelect)
            .onHover { tab.hovering = $0 }
            .modifier(SelectedGlass(selected: selected, hovering: tab.hovering, ns: glassNS))
            .modifier(TabActions(tab: tab))
    }
}

/// What a tab's row shows: icon, title, badges, close button (no gestures or menus).
struct TabRowLabel: View {
    let tab: Tab
    let selected: Bool
    var onClose: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if tab.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: tab.isPrivate ? "eyeglasses" : (tab.pinned ? (tab.isAsleep ? "pin" : "pin.fill")
                        : (tab.url == nil ? "sparkles" : (tab.isAsleep ? "moon.zzz" : "globe"))))
                        .font(.system(size: 11))
                        .foregroundStyle(tab.isPrivate ? AnyShapeStyle(.purple) : AnyShapeStyle(.secondary))
                        .help(tab.isPrivate ? L("Private tab") : "")
                }
            }
            .frame(width: 18)
            Text(tab.title)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 4)
            if BrowserModel.current?.split(containing: tab) != nil {
                Image(systemName: "rectangle.split.2x1").font(.system(size: 9)).foregroundStyle(.secondary)
                    .help("In Split View")
            }
            SpeakerButton(tab: tab)
            if let n = tab.unreadCount {
                Text(n > 99 ? "99+" : "\(n)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.red.opacity(0.85)))
                    .transition(.scale.combined(with: .opacity))
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .opacity(tab.hovering || selected ? 0.8 : 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 34)
    }
}

/// Glass only on the selected row (and a faint one on hover), like Safari's sidebar.
struct SelectedGlass: ViewModifier {
    let selected: Bool
    let hovering: Bool
    let ns: Namespace.ID

    func body(content: Content) -> some View {
        if selected {
            // Same glass ID on whichever row is selected → the glass slides/morphs between rows.
            content.glassEffect(.regular.tint(.white.opacity(0.35)).interactive(),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .glassEffectID("selected-tab", in: ns)
        } else {
            content.hoverLight(10, on: hovering)
        }
    }
}

/// Recent downloads in the sidebar; click a finished one to show it in Finder.
struct DownloadsList: View {
    @Bindable var model: BrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Downloads", systemImage: "arrow.down.circle").font(.system(size: 11, weight: .semibold))
                Spacer()
                Button("Clear") { model.downloads.removeAll { $0.state != .running } }
                    .buttonStyle(.pressable).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            ForEach(model.downloads.prefix(4)) { d in
                Button { d.reveal() } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: d.state == .done ? "doc.fill" : (d.state == .failed ? "exclamationmark.triangle.fill" : "arrow.down"))
                                .font(.system(size: 10))
                                .foregroundStyle(d.state == .failed ? .red : .secondary)
                            Text(d.filename).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                        }
                        if d.state == .running {
                            ProgressView(value: d.progress).controlSize(.mini)
                        } else {
                            Text(d.state == .done ? L("Done. Click to show it in Finder.") : L("Download failed"))
                                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 16)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .help(d.state == .done ? L("Show in Finder") : d.filename)
            }
        }
        .padding(10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Shows the selected tab's WKWebView. Only swaps the subview: never recreates
/// web views, so tabs keep their state.
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    var cornerRadius: CGFloat = 14
    /// Glass Mode: the page's own colour for the frosted glass drawn behind the (clear) page, and how much of it.
    var glass: NSColor? = nil
    var glassFill: Double = 0.45

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Where a page sits. While one view fades out and another fades in (leaving Split View), both ask for the
    /// same page: the newer one keeps it, or the page would leave with the old one.
    final class Holder: NSView {
        private static var made = 0
        private static let all = NSHashTable<Holder>.weakObjects()
        let order: Int
        var gone = false
        weak var page: WKWebView?
        /// Glass Mode's frosted glass behind the page (hidden otherwise). Never removed by `attach`.
        let backing = GlassBacking()
        init() {
            Self.made += 1; order = Self.made; super.init(frame: .zero); Self.all.add(self)
            backing.frame = bounds; backing.autoresizingMask = [.width, .height]; backing.isHidden = true
            addSubview(backing)
        }
        required init?(coder: NSCoder) { nil }

        /// This view is going away: a view still on screen that was refused the page gets it now.
        func leave() {
            gone = true
            guard let page, page.superview === self, page.fullscreenState == .notInFullscreen,
                  let next = Self.all.allObjects.filter({ !$0.gone && $0.page === page }).max(by: { $0.order < $1.order })
            else { return }
            WebViewHost.attach(page, to: next)
        }
    }

    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) { (v as? Holder)?.leave() }

    func makeNSView(context: Context) -> NSView {
        let v = Holder()
        v.wantsLayer = true
        v.layer?.masksToBounds = true
        v.layer?.cornerCurve = .continuous
        return v
    }

    func updateNSView(_ container: NSView, context: Context) {
        container.layer?.cornerRadius = cornerRadius
        (container as? Holder)?.page = webView
        (container as? Holder)?.backing.show(glass, fill: glassFill)
        context.coordinator.watch(webView, in: container)
        // While a video is in full screen, WebKit has moved the page into its own window and left
        // a placeholder here: taking the page back now would strand it when the video exits.
        guard webView.fullscreenState == .notInFullscreen else { return }
        Self.attach(webView, to: container)
    }

    static func attach(_ webView: WKWebView, to container: NSView) {
        if webView.superview === container, !container.constraints.isEmpty { return }
        if let here = webView.superview as? Holder, let asking = container as? Holder, here !== asking,
           !here.gone, here.order > asking.order { return }
        container.subviews.forEach { if $0 !== webView && !($0 is GlassBacking) { $0.removeFromSuperview() } }
        if webView.superview !== container { webView.removeFromSuperview(); container.addSubview(webView) }
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    /// When a video leaves full screen, WebKit hands the page back; make sure it sits in this
    /// container again, edge to edge (its constraints were dropped when it was moved).
    @MainActor final class Coordinator {
        private var observation: NSKeyValueObservation?
        private weak var observed: WKWebView?
        private weak var container: NSView?

        func watch(_ webView: WKWebView, in container: NSView) {
            self.container = container
            guard observed !== webView else { return }
            observed = webView
            observation = webView.observe(\.fullscreenState, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, wv.fullscreenState == .notInFullscreen, let c = self.container, c.window != nil,
                              self.observed === wv else { return }
                        WebViewHost.attach(wv, to: c)
                    }
                }
            }
        }
    }
}

/// Glass Mode's layer behind a clear page: frosted Liquid Glass (the desktop's colours come through, softened)
/// washed with the page's own colour, so text keeps its contrast whatever is behind the window.
final class GlassBacking: NSView {
    static var style: NSGlassEffectView.Style = .regular
    /// false: no glass of its own, only the wash: the page sits straight on the window's glass, like the sidebar.
    static var ownGlass = false
    private let glass = NSGlassEffectView()
    private let wash = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.style = Self.style
        glass.cornerRadius = 0
        wash.wantsLayer = true
        glass.frame = bounds; glass.autoresizingMask = [.width, .height]
        wash.frame = bounds; wash.autoresizingMask = [.width, .height]
        addSubview(glass)
        addSubview(wash)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func show(_ color: NSColor?, fill: Double) {
        isHidden = color == nil
        guard let color else { return }
        if glass.style != Self.style { glass.style = Self.style }
        glass.isHidden = !Self.ownGlass
        // The glass follows the page, not the app: a dark site gets dark frosted glass even in Light Mode.
        let dark = GlassColor.luminance(color) < 0.25
        let want = NSAppearance(named: dark ? .darkAqua : .aqua)
        if glass.appearance?.name != want?.name { glass.appearance = want }
        let c = color.withAlphaComponent(fill).cgColor
        if wash.layer?.backgroundColor != c {
            CATransaction.begin(); CATransaction.setAnimationDuration(0.35)
            wash.layer?.backgroundColor = c
            CATransaction.commit()
        }
    }
}

/// Control Center–style clear Liquid Glass over whatever is behind the window.
/// `opacity` (0…1) fills the glass with the window color: the user's slider.
struct BehindWindowBlur: NSViewRepresentable {
    var opacity: Double
    var color: NSColor
    var tint: NSColor?
    var cornerRadius: CGFloat = 16

    func makeNSView(context: Context) -> NSGlassEffectView {
        let v = NSGlassEffectView()
        v.style = .clear
        v.cornerRadius = 16
        let fill = NSView()
        fill.wantsLayer = true
        v.contentView = fill
        return v
    }

    func updateNSView(_ v: NSGlassEffectView, context: Context) {
        if let l = v.contentView?.layer {
            let fill = color.withAlphaComponent(opacity).cgColor
            // A jump (intro → tour → browsing) fades; the slider's small steps apply at once.
            if let old = l.backgroundColor, abs(old.alpha - fill.alpha) > 0.2 {
                let a = CABasicAnimation(keyPath: "backgroundColor")
                a.fromValue = old
                a.toValue = fill
                a.duration = 0.9
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(a, forKey: "fill")
            }
            l.backgroundColor = fill
        }
        v.tintColor = tint
        v.cornerRadius = cornerRadius
    }
}

/// Makes the hosting NSWindow see-through with a transparent title bar.
struct WindowConfigurator: NSViewRepresentable {
    static let lights = TrafficLights()

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.isOpaque = false
            w.backgroundColor = .clear
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.isMovableByWindowBackground = true
            Self.lights.attach(w)                 // align red/yellow/green with Cam's buttons
            BrowserModel.current?.welcomeIfNew(w)
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

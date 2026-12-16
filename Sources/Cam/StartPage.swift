import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The start page shown in a new tab: greeting, search, favorites, frequently visited.
// Native SwiftUI (no web page): opens instantly, idle CPU stays at zero, nothing is fetched
// except the sites' own favicons. By default the window glass shows the user's own wallpaper;
// the content sits on a Liquid Glass card so it stays readable on any wallpaper.

enum StartBackground: String, CaseIterable, Identifiable {
    case glass, sunrise, mountain, dusk, photo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .glass: return L("Glass")
        case .sunrise: return L("Sunrise")
        case .mountain: return L("Mountain")
        case .dusk: return L("Dusk")
        case .photo: return L("Photo")
        }
    }
}

enum NewTabMode: String, CaseIterable, Identifiable {
    case startPage, blank, website
    var id: String { rawValue }
    var title: String {
        switch self {
        case .startPage: return L("Start page")
        case .blank: return L("Blank page")
        case .website: return L("A website")
        }
    }
}

/// Start-page preferences (saved) and its transient view state (no @State: SwiftUI macros need Xcode).
@MainActor @Observable
final class StartPageSettings {
    static let shared = StartPageSettings()
    private let d = UserDefaults.standard

    var showGreeting: Bool { didSet { d.set(showGreeting, forKey: "start.greeting") } }
    var showSearch: Bool { didSet { d.set(showSearch, forKey: "start.search") } }
    var showFavorites: Bool { didSet { d.set(showFavorites, forKey: "start.favorites") } }
    var showFrequent: Bool { didSet { d.set(showFrequent, forKey: "start.frequent") } }
    var background: StartBackground { didSet { d.set(background.rawValue, forKey: "start.background") } }
    var hiddenHosts: [String] { didSet { d.set(hiddenHosts, forKey: "start.hidden") } }
    var newTabMode: NewTabMode { didSet { d.set(newTabMode.rawValue, forKey: "start.newTabMode") } }
    var newTabURL: String { didSet { d.set(newTabURL, forKey: "start.newTabURL") } }

    // Transient view state.
    var query = ""
    let suggester = Suggester()
    var customizeOpen = false
    var addOpen = false
    var addURL = ""
    var photo: NSImage?

    static var photoFile: URL { AppIdentity.supportDir.appendingPathComponent("start-background") }

    private init() {
        let d = UserDefaults.standard
        func flag(_ k: String) -> Bool { d.object(forKey: k) as? Bool ?? true }
        showGreeting = flag("start.greeting")
        showSearch = flag("start.search")
        showFavorites = flag("start.favorites")
        showFrequent = flag("start.frequent")
        background = StartBackground(rawValue: d.string(forKey: "start.background") ?? "") ?? .glass
        hiddenHosts = d.stringArray(forKey: "start.hidden") ?? []
        newTabMode = NewTabMode(rawValue: d.string(forKey: "start.newTabMode") ?? "") ?? .startPage
        newTabURL = d.string(forKey: "start.newTabURL") ?? ""
        if background == .photo { photo = NSImage(contentsOf: Self.photoFile) }
    }

    /// The address a new tab should load, if the user chose "A website".
    var newTabTarget: URL? {
        guard newTabMode == .website else { return nil }
        return AddressResolver.webURL(for: newTabURL)
    }

    func choosePhoto() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.message = L("Choose a photo for the start page")
        guard p.runModal() == .OK, let url = p.url, let data = try? Data(contentsOf: url), let img = NSImage(data: data) else { return }
        try? FileManager.default.createDirectory(at: AppIdentity.supportDir, withIntermediateDirectories: true)
        try? data.write(to: Self.photoFile, options: .atomic)
        photo = img
        background = .photo
    }

    static func host(_ url: String) -> String {
        var h = URL(string: url)?.host?.lowercased() ?? url
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }
}

struct StartPageView: View {
    @Bindable var model: BrowserModel
    @Bindable var s = StartPageSettings.shared
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            StartBackgroundView(kind: s.background, photo: s.photo)
            if s.newTabMode != .blank {
                GeometryReader { g in
                    ScrollView(.vertical, showsIndicators: false) {
                        content
                            .frame(maxWidth: 620)
                            .padding(.vertical, 40)
                            .frame(maxWidth: .infinity, minHeight: g.size.height * 0.9)   // optically centred, a bit high
                    }
                }
            }
        }
        .overlay(alignment: .bottomTrailing) { customizeButton.padding(14) }
        // The view is rebuilt per tab; half-typed text must not follow you into another (or private) tab.
        .onAppear { s.query = ""; s.suggester.clear() }
    }

    // MARK: content

    private var favorites: [Bookmark] { Array(model.bookmarks.items.prefix(12)) }

    private var frequent: [HistoryEntry] {
        let favHosts = Set(model.bookmarks.items.map { StartPageSettings.host($0.url) })
        let hidden = Set(s.hiddenHosts)
        return model.history.topSites(limit: 24)
            .filter { let h = StartPageSettings.host($0.url); return !hidden.contains(h) && !favHosts.contains(h) }
            .prefix(12).map { $0 }
    }

    private var isNewUser: Bool { model.bookmarks.items.isEmpty && model.history.topSites(limit: 1).isEmpty }

    @ViewBuilder private var content: some View {
        let anything = s.showGreeting || s.showSearch || s.showFavorites || s.showFrequent
        if anything {
            VStack(spacing: 22) {
                if s.showGreeting {
                    Text(Self.greeting())
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if s.showSearch {
                    VStack(spacing: 8) {
                        searchField
                        if !s.suggester.rows.isEmpty {
                            SuggestionList(suggester: s.suggester) { row in
                                if let u = row.target { load(u) }
                            }
                        }
                    }
                }
                if isNewUser && (s.showFavorites || s.showFrequent) {
                    importCard
                } else {
                    if s.showFavorites { favoritesSection }
                    if s.showFrequent && !frequent.isEmpty { frequentSection }
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 26)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 24)
        }
    }

    static func greeting(now: Date = Date()) -> String {
        let h = Calendar.current.component(.hour, from: now)
        let hello = h < 5 ? L("Good night") : h < 12 ? L("Good morning") : h < 18 ? L("Good afternoon") : L("Good evening")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE, d MMMM"
        return "\(hello) · \(f.string(from: now))"
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search or enter address", text: $s.query)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .pointerStyle(.horizontalText)
                .focused($searchFocused)
                .onSubmit(go)
                .onKeyPress(.downArrow) { s.suggester.move(1) ? .handled : .ignored }
                .onKeyPress(.upArrow) { s.suggester.move(-1) ? .handled : .ignored }
                .onKeyPress(.escape) { s.query = ""; return .handled }
                .onChange(of: s.query) { _, text in
                    s.suggester.update(text, model: model, isPrivate: model.selected?.isPrivate ?? false)
                }
                .onChange(of: searchFocused) { _, focused in if !focused { s.suggester.clear() } }
            if AI.isConfigured {
                Button { askSpark() } label: {
                    Label("Ask Spark", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                }
                .buttonStyle(.pressable)
                .glassEffect(.regular.tint(AgentPalette.orange.opacity(0.25)).interactive(), in: Capsule())
                .help("Ask Spark a question (no page is sent)")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .fieldClick(focused: searchFocused, trailing: AI.isConfigured ? 122 : 0) { searchFocused = true }
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private func go() {
        let q = s.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let u = s.suggester.highlighted?.target ?? AddressResolver.url(for: q) else { return }
        load(u)
    }

    private func load(_ url: URL) {
        s.query = ""
        s.suggester.clear()
        model.selected?.load(url)
    }

    private func askSpark() {
        let q = s.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        s.query = ""
        Task { await model.ask(q) }
    }

    private func sectionTitle(_ t: LocalizedStringKey) -> some View {
        Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private let columns = Array(repeating: GridItem(.flexible(minimum: 64, maximum: 92), spacing: 12), count: 6)

    private var favoritesSection: some View {
        VStack(spacing: 10) {
            sectionTitle("Favorites")
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(favorites) { b in
                    SiteTile(title: b.title, url: b.url, open: { open(b.url, newTab: false) })
                        .contextMenu {
                            Button("Open in New Tab") { open(b.url, newTab: true) }
                            Button("Remove from Favorites") { model.bookmarks.remove(b) }
                        }
                        .draggable(b.id.uuidString)
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first, let from = model.bookmarks.items.firstIndex(where: { $0.id.uuidString == id }),
                                  let to = model.bookmarks.items.firstIndex(of: b), from != to else { return false }
                            model.bookmarks.move(model.bookmarks.items[from], by: to - from)
                            return true
                        }
                }
                addTile
            }
        }
    }

    private var addTile: some View {
        Button { s.addURL = ""; s.addOpen = true } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                    .frame(width: 56, height: 56)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                Text("Add").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.pressable)
        .popover(isPresented: $s.addOpen, arrowEdge: .bottom) {
            HStack {
                TextField("example.com", text: $s.addURL).textFieldStyle(.roundedBorder).frame(width: 220)
                    .onSubmit(addFavorite)
                Button("Add", action: addFavorite).disabled(AddressResolver.webURL(for: s.addURL) == nil)
            }
            .padding(12)
        }
        .help("Add a favorite")
    }

    private func addFavorite() {
        guard let u = AddressResolver.webURL(for: s.addURL) else { return }
        _ = model.bookmarks.importItems([(title: StartPageSettings.host(u.absoluteString), url: u.absoluteString)])
        s.addOpen = false
    }

    private var frequentSection: some View {
        VStack(spacing: 10) {
            sectionTitle("Frequently visited")
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(frequent) { e in
                    SiteTile(title: StartPageSettings.host(e.url), url: e.url, open: { open(e.url, newTab: false) })
                        .contextMenu {
                            Button("Open in New Tab") { open(e.url, newTab: true) }
                            Button("Add to Favorites") {
                                _ = model.bookmarks.importItems([(title: e.title.isEmpty ? StartPageSettings.host(e.url) : e.title, url: e.url)])
                            }
                            Button("Remove") { s.hiddenHosts.append(StartPageSettings.host(e.url)) }
                        }
                }
            }
        }
    }

    private func open(_ url: String, newTab: Bool) {
        guard let u = URL(string: url) else { return }
        if newTab { model.newTab(url: u, select: false) } else { model.selected?.load(u) }
    }

    private var importCard: some View {
        let present = SourceBrowser.available
        return VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 26, weight: .light)).foregroundStyle(.secondary)
            Text("Bring your sites with you").font(.system(size: 15, weight: .semibold))
            Text("Import bookmarks and history from your old browser. Your favorites and most visited sites will show up here.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Menu {
                ForEach(present) { b in
                    Button(b.name) { Task { await Importer.runWithFeedback(b, into: model) } }
                }
                Divider()
                Button("Bookmarks File (HTML)…") { _ = Importer.importBookmarksHTMLFile(into: model) }
                SettingsLink { Text("Passwords and More…") }
            } label: { Text("Import from…") }
            .menuStyle(.button)
            .buttonStyle(.glass)
            .fixedSize()
        }
        .padding(.vertical, 6)
    }

    // MARK: customize

    private var customizeButton: some View {
        Button { s.customizeOpen.toggle() } label: {
            Label("Customize", systemImage: "slider.horizontal.3")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .buttonStyle(.pressable)
        .glassEffect(.regular.interactive(), in: Capsule())
        .popover(isPresented: $s.customizeOpen, arrowEdge: .top) { CustomizeStartPage() }
    }
}

struct CustomizeStartPage: View {
    @Bindable var s = StartPageSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Customize start page").font(.system(size: 13, weight: .semibold))
            Toggle("Greeting and date", isOn: $s.showGreeting)
            Toggle("Search field", isOn: $s.showSearch)
            Toggle("Favorites", isOn: $s.showFavorites)
            Toggle("Frequently visited", isOn: $s.showFrequent)
            if !s.hiddenHosts.isEmpty {
                Button("Show \(s.hiddenHosts.count) removed sites again") { s.hiddenHosts = [] }
                    .buttonStyle(.link).font(.system(size: 11))
            }
            Divider()
            Text("Background").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(StartBackground.allCases) { kind in
                    Button {
                        if kind == .photo { s.choosePhoto() } else { s.background = kind }
                    } label: {
                        VStack(spacing: 4) {
                            StartBackgroundView(kind: kind, photo: s.photo, thumbnail: true)
                                .frame(width: 52, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(s.background == kind ? Color.accentColor : .secondary.opacity(0.3),
                                                  lineWidth: s.background == kind ? 2 : 0.5))
                            Text(kind.title).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Glass shows your own wallpaper through the window.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(14)
        .frame(width: 330)
    }
}

/// A favorite or frequently visited site: its icon (from the site itself) on glass.
struct SiteTile: View {
    let title: String
    let url: String
    let open: () -> Void

    var body: some View {
        let host = StartPageSettings.host(url)
        Button(action: open) {
            VStack(spacing: 6) {
                AsyncImage(url: URL(string: "https://\(host)/favicon.ico")) { phase in
                    if let img = phase.image {
                        img.resizable().interpolation(.high).scaledToFit()
                    } else {
                        Text(String(host.prefix(1)).uppercased())
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 28, height: 28)
                .frame(width: 56, height: 56)
                .hoverLight(16)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(title)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 84)
            }
        }
        .buttonStyle(.pressable)
        .help(url)
    }
}

/// The start page's backdrop. `.glass` draws nothing: the window glass (and the user's wallpaper)
/// shows through. The scenes are drawn from shapes, in the same style as the app icon.
struct StartBackgroundView: View {
    let kind: StartBackground
    let photo: NSImage?
    var thumbnail = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            switch kind {
            case .glass:
                if thumbnail {
                    Rectangle().fill(.ultraThinMaterial)
                } else {
                    Color.clear
                }
            case .sunrise:
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(hex: 0xFF8F66), Color(hex: 0xFFD3A0), Color(hex: 0xFFE4BD)], startPoint: .top, endPoint: .bottom)
                    Circle().fill(Color(hex: 0xFF6A33)).frame(width: min(w, h) * 0.32)
                        .shadow(color: Color(hex: 0xFFB070).opacity(0.8), radius: thumbnail ? 2 : 40)
                        .position(x: w / 2, y: h * 0.58)
                    LinearGradient(colors: [Color(hex: 0x2F74A8), Color(hex: 0x163C61)], startPoint: .top, endPoint: .bottom)
                        .frame(height: h * 0.42).offset(y: h * 0.58)
                }
            case .mountain:
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x8FC6EA), Color(hex: 0xE6F4FC)], startPoint: .top, endPoint: .bottom)
                    Circle().fill(Color(hex: 0xFFF6CF)).frame(width: min(w, h) * 0.12).position(x: w / 2, y: h * 0.2)
                    Path { p in p.move(to: CGPoint(x: 0, y: h * 0.8)); p.addLine(to: CGPoint(x: w * 0.18, y: h * 0.6))
                        p.addLine(to: CGPoint(x: w * 0.32, y: h * 0.7)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.56))
                        p.addLine(to: CGPoint(x: w * 0.68, y: h * 0.7)); p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.6))
                        p.addLine(to: CGPoint(x: w, y: h * 0.8)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)) }
                        .fill(Color(hex: 0xA7C2D6))
                    Path { p in p.move(to: CGPoint(x: w * 0.2, y: h)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.34)); p.addLine(to: CGPoint(x: w * 0.8, y: h)) }
                        .fill(Color(hex: 0x587B98))
                    Path { p in p.move(to: CGPoint(x: w * 0.5, y: h * 0.34)); p.addLine(to: CGPoint(x: w * 0.43, y: h * 0.48))
                        p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.45)); p.addLine(to: CGPoint(x: w * 0.57, y: h * 0.48)) }
                        .fill(.white)
                }
            case .dusk:
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x3E4F86), Color(hex: 0x8B83AE), Color(hex: 0xF0B79C)], startPoint: .top, endPoint: .bottom)
                    Circle().fill(Color(hex: 0xFBF3E2)).frame(width: min(w, h) * 0.1).position(x: w / 2, y: h * 0.22)
                    Path { p in p.move(to: CGPoint(x: 0, y: h * 0.82)); p.addQuadCurve(to: CGPoint(x: w * 0.5, y: h * 0.78), control: CGPoint(x: w * 0.25, y: h * 0.68))
                        p.addQuadCurve(to: CGPoint(x: w, y: h * 0.82), control: CGPoint(x: w * 0.75, y: h * 0.68))
                        p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)) }
                        .fill(Color(hex: 0x1C3535))
                }
            case .photo:
                if let photo {
                    Image(nsImage: photo).resizable().scaledToFill().frame(width: w, height: h).clipped()
                } else {
                    Rectangle().fill(.ultraThinMaterial).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                }
            }
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

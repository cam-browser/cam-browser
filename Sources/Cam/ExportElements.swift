#if DEBUG
import SwiftUI

// Debug builds only: draws Cam's own interface pieces from the real views, each alone on a clear
// background at four times the size, for videos and the website. Never part of a release build.
//   CAM_EXPORT_DIR=/some/folder .build/debug/Cam

@MainActor
enum ElementExport {
    static func runIfAsked(model: BrowserModel) {
        guard let dir = ProcessInfo.processInfo.environment["CAM_EXPORT_DIR"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            export(to: URL(fileURLWithPath: dir, isDirectory: true), model: model)
            exit(0)
        }
    }

    private static func save<V: View>(_ name: String, _ view: V, dark: Bool, to dir: URL) {
        let r = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
        r.scale = 4
        r.isOpaque = false
        guard let img = r.cgImage else { print("could not draw \(name)"); return }
        let rep = NSBitmapImageRep(cgImage: img)
        let url = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("\(url.lastPathComponent)  \(img.width)x\(img.height)")
    }

    private static func tab(_ model: BrowserModel, _ title: String, _ url: String, space: Space, pinned: Bool = false, folder: TabFolder? = nil) -> Tab {
        let t = Tab(configuration: model.configuration, restoring: URL(string: url), title: title, space: space.id)
        t.pinned = pinned
        t.pinnedURL = pinned ? URL(string: url) : nil
        t.folderID = folder?.id
        return t
    }

    static func export(to dir: URL, model: BrowserModel) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A made-up day: four spaces, pinned sites, folders, a few open tabs.
        var home = Space(name: "Home", symbol: "house.fill")
        var work = Space(name: "Work", symbol: "briefcase.fill"); work.colorHex = "#F26B3A"
        var trip = Space(name: "Lisbon trip", symbol: "airplane"); trip.colorHex = "#5AA9E6"
        var study = Space(name: "Reading", symbol: "book.fill"); study.colorHex = "#7BC8A4"
        home.colorHex = nil
        let docs = TabFolder(spaceID: work.id, name: "Docs")
        var later = TabFolder(spaceID: work.id, name: "Read later"); later.collapsed = true
        let mail = tab(model, "Inbox", "https://mail.example.com/", space: work, pinned: true)
        let board = tab(model, "Launch board", "https://tasks.example.com/", space: work, pinned: true)
        let d1 = tab(model, "Swift documentation", "https://www.swift.org/documentation/", space: work, pinned: true, folder: docs)
        let d2 = tab(model, "WebKit: WKWebView", "https://developer.apple.com/documentation/webkit", space: work, pinned: true, folder: docs)
        let l1 = tab(model, "An essay to read", "https://example.org/essay", space: work, pinned: true, folder: later)
        let l2 = tab(model, "Another one", "https://example.org/two", space: work, pinned: true, folder: later)
        let o1 = tab(model, "Liquid Glass - Wikipedia", "https://en.wikipedia.org/wiki/Liquid_Glass", space: work)
        let o2 = tab(model, "cam-browser/cam-browser", "https://github.com/cam-browser/cam-browser", space: work)
        let o3 = tab(model, "Lo-fi beats to browse to", "https://music.example.com/lofi", space: work)
        let h1 = tab(model, "Weekend plans", "https://notes.example.com/weekend", space: home)
        o3.isPlayingAudio = true
        model.spaces = [home, work, trip, study]
        model.folders = [docs, later]
        model.tabs = [mail, board, d1, d2, l1, l2, o1, o2, o3, h1]
        model.spaceID = work.id
        model.selectedID = o1.id
        model.splits = []

        for dark in [false, true] {
            let glass = Color(nsColor: GlassColor.base(page: work.color, night: 0, dark: dark))

            save("space-dock", ExportDock(spaces: model.spaces, current: work.id).frame(width: 250).padding(10), dark: dark, to: dir)
            save("space-header", ExportHeader(space: work).frame(width: 250).padding(6), dark: dark, to: dir)
            save("sidebar-space", ExportSidebar(model: model, space: work, selected: o1.id, split: nil)
                .padding(12).frame(width: 274)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(glass)), dark: dark, to: dir)
            save("sidebar-space-clear", ExportSidebar(model: model, space: work, selected: o1.id, split: nil)
                .padding(12).frame(width: 274), dark: dark, to: dir)
            save("row-pinned", ExportRow(tab: mail, selected: false).frame(width: 250), dark: dark, to: dir)
            save("row-selected", ExportRow(tab: o1, selected: true).frame(width: 250), dark: dark, to: dir)
            save("row-folder-open", FolderLabel(folder: docs, count: 2).frame(width: 250), dark: dark, to: dir)
            save("row-folder-closed", FolderLabel(folder: later, count: 2).frame(width: 250), dark: dark, to: dir)
            save("now-playing", NowPlayingContent(model: model, tab: o3).frame(width: 250)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.10)))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 0.5) },
                 dark: dark, to: dir)

            // The command bar in four moments.
            for (name, text, site, forSplit) in [("command-bar-empty", "", nil as SiteSearch?, false), ("command-bar-typed", "spl", nil, false),
                                                 ("command-bar-site", "lo-fi", SiteSearch.all[0], false),
                                                 ("command-bar-ask", "what is liquid glass made of", nil, false),
                                                 ("command-bar-split", "wikipedia.org", nil, true)] {
                model.bar.text = text
                model.bar.site = site
                model.bar.forSplit = forSplit
                model.refreshBar()
                save(name, ExportCommandBar(bar: model.bar, fill: glass), dark: dark, to: dir)
            }
            model.bar.text = ""; model.bar.site = nil; model.bar.forSplit = false

            // A Peek's bar (the page goes underneath) with and without Spark's summary.
            model.peekSummary = ""
            save("peek-bar", ExportPeek(model: model, tab: o1, fill: glass), dark: dark, to: dir)
            model.peekSummary = "An encyclopedia entry on Apple's Liquid Glass design language: where it came from, how it looks and which systems use it."
            save("peek-bar-summary", ExportPeek(model: model, tab: o1, fill: glass), dark: dark, to: dir)
            model.peekSummary = ""

            save("split-frame", ExportSplit(), dark: dark, to: dir)
            save("toast-archived", ExportToast(text: "3 tabs archived"), dark: dark, to: dir)
            save("toast-hidden", ExportToast(text: "Hidden. It stays hidden on this site."), dark: dark, to: dir)
            save("toast-tidied", ExportToast(text: "Tidied into 2 folders"), dark: dark, to: dir)
            for s in model.spaces {
                save("space-icon-\(s.name.lowercased().replacingOccurrences(of: " ", with: "-"))",
                     SpaceIcon(space: s, size: 40).foregroundStyle(s.color.map { AnyShapeStyle(Color(nsColor: $0)) } ?? AnyShapeStyle(.primary)).padding(10), dark: dark, to: dir)
            }
        }
    }
}

/// A tab row as the sidebar draws it; the selected one gets a plain light fill where the app has glass.
private struct ExportRow: View {
    let tab: Tab
    let selected: Bool

    var body: some View {
        TabRowLabel(tab: tab, selected: selected)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(selected ? 0.38 : 0)))
    }
}

private struct ExportSidebar: View {
    let model: BrowserModel
    let space: Space
    let selected: UUID
    let split: SplitPair?

    var body: some View {
        VStack(spacing: 4) {
            ExportHeader(space: space)
            ForEach(model.pinnedTabs(in: space.id)) { ExportRow(tab: $0, selected: $0.id == selected) }
            ForEach(model.folders(in: space.id)) { f in
                FolderLabel(folder: f, count: model.tabs.filter { $0.folderID == f.id }.count)
                if !f.collapsed {
                    ForEach(model.tabs.filter { $0.folderID == f.id }) { ExportRow(tab: $0, selected: $0.id == selected).padding(.leading, 14) }
                }
            }
            Divider().opacity(0.4).padding(.vertical, 2)
            ForEach(model.openTabs(in: space.id)) { ExportRow(tab: $0, selected: $0.id == selected) }
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 18)
                Text("New Tab").font(.system(size: 13))
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 34).foregroundStyle(.secondary)
            ExportDock(spaces: model.spaces, current: space.id).padding(.top, 10)
        }
    }
}

private struct ExportHeader: View {
    let space: Space
    var body: some View {
        HStack(spacing: 6) {
            SpaceHeaderLabel(space: space)
            Spacer(minLength: 0)
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 18)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.vertical, 3)
    }
}

private struct ExportDock: View {
    let spaces: [Space]
    let current: UUID
    var body: some View {
        HStack(spacing: 4) {
            ForEach(spaces) { SpaceDockIcon(space: $0, current: $0.id == current) }
            Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 24)
            Spacer(minLength: 0)
        }
        .frame(height: 26)
    }
}

private struct ExportCommandBar: View {
    let bar: CommandBar
    let fill: Color

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: bar.forSplit ? "rectangle.split.2x1" : "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                if let site = bar.site {
                    Text(site.name).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.3)))
                }
                if bar.text.isEmpty {
                    Text(bar.forSplit ? "What goes beside this page?" : "Search, enter an address, or type a command")
                        .font(.system(size: 17)).foregroundStyle(.tertiary)
                } else {
                    Text(bar.text).font(.system(size: 17))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            if !bar.rows.isEmpty {
                Divider().opacity(0.4)
                CommandBarRows(rows: bar.rows, index: bar.index)
            }
        }
        .frame(width: 620)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(fill))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5) }
    }
}

private struct ExportPeek: View {
    let model: BrowserModel
    let tab: Tab
    let fill: Color

    var body: some View {
        VStack(spacing: 0) {
            PeekBar(model: model, tab: tab).background(fill)
            Color.clear.frame(height: 420)          // the page goes here
        }
        .frame(width: 760)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.35), lineWidth: 1) }
    }
}

/// Two panes and the handle between them; the left one is the current tab.
private struct ExportSplit: View {
    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 2)
            Capsule().fill(.primary.opacity(0.35)).frame(width: 3, height: 36).frame(width: 8)
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.25), lineWidth: 1)
        }
        .frame(width: 860, height: 520)
    }
}

private struct ExportToast: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 15, weight: .semibold, design: .rounded))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Capsule().fill(.primary.opacity(0.12)))
            .overlay { Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.5) }
            .padding(6)
    }
}
#endif

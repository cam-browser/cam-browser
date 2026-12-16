import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// One "Merge" recipe: a name in the menu and the instruction sent to the AI.
struct MagnetTemplate: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var instruction: String
}

/// Merge templates the user can edit in Settings → AI (saved in UserDefaults as JSON).
@MainActor @Observable
final class MagnetTemplates {
    static let shared = MagnetTemplates()
    private static let key = "magnet.templates"

    var items: [MagnetTemplate] { didSet { save() } }

    static var defaults: [MagnetTemplate] {
        [MagnetTemplate(name: L("Summary"), instruction: L("Write a short, well-organised summary of these clips.")),
         MagnetTemplate(name: L("Comparison table"), instruction: L("Make a comparison table from these clips, then a one-line verdict.")),
         MagnetTemplate(name: L("Study notes"), instruction: L("Turn these clips into study notes: key ideas as bullet points, important terms in bold, and 3 review questions at the end.")),
         MagnetTemplate(name: L("Short video script"), instruction: L("Write a 30-second vertical video script from these clips: a 3-second hook, then scene by scene what to say and the on-screen text, a closing question for the comments, and the sources at the end."))]
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let list = try? JSONDecoder().decode([MagnetTemplate].self, from: data) {
            items = list
        } else {
            items = Self.defaults
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func resetToDefaults() { items = Self.defaults }

    func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    /// A field of one template, found by its id each time: a row that is on its way out
    /// (deleted, or replaced by the defaults) reads its last value and writes nowhere.
    func text(_ t: MagnetTemplate, _ field: WritableKeyPath<MagnetTemplate, String>) -> Binding<String> {
        Binding(get: { (self.items.first { $0.id == t.id } ?? t)[keyPath: field] },
                set: { new in
                    guard let i = self.items.firstIndex(where: { $0.id == t.id }), self.items[i][keyPath: field] != new else { return }
                    self.items[i][keyPath: field] = new
                })
    }
}

/// Sidebar Magnet panel: cards, drop target, "find more sources" and "merge".
struct MagnetPanel: View {
    @Bindable var model: BrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "paperclip").font(.system(size: 11, weight: .semibold)).foregroundStyle(AgentPalette.orange)
                Text("Magnet").font(.system(size: 12, weight: .semibold))
                if !model.magnet.items.isEmpty {
                    Text("\(model.magnet.items.count)").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }
                Spacer()
                if !model.magnet.items.isEmpty {
                    Button("Clear") { model.magnet.clear() }
                        .buttonStyle(.pressable).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }

            if model.magnet.items.isEmpty {
                Text("Drag text, images or links here, right-click → Add to Magnet, or press ⌘⇧M.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
                    .multilineTextAlignment(.center)
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.magnet.items) { item in
                            MagnetCard(item: item, model: model)
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                    }
                }
                .frame(maxHeight: 240)
            }

            if model.magnetBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(model.magnetStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else if !model.magnet.items.isEmpty {
                HStack(spacing: 6) {
                    Button { Task { await model.researchMagnet() } } label: {
                        Label("More sources", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.glass)
                    .disabled(!AI.canSearchWeb)
                    .help(AI.canSearchWeb ? L("Spark searches the web for more sources on this topic")
                                          : L("Web search needs Claude, OpenAI or OpenRouter (Settings → AI)."))
                    Menu {
                        ForEach(MagnetTemplates.shared.items) { t in
                            Button(t.name) { Task { await model.mergeMagnet(t.instruction) } }
                        }
                        Divider()
                        Button("Custom…") { model.magnetCustomOpen = true }
                    } label: {
                        Label("Merge", systemImage: "sparkles")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.glassProminent)
                    .tint(AgentPalette.orange)
                    .fixedSize()
                }
                .controlSize(.small)
                if model.magnetCustomOpen {
                    HStack(spacing: 6) {
                        TextField("What should Spark make?", text: $model.magnetCustom)
                            .textFieldStyle(.roundedBorder).font(.system(size: 12))
                            .onSubmit { runCustom() }
                        Button { runCustom() } label: { Image(systemName: "arrow.up.circle.fill") }
                            .buttonStyle(.pressable)
                    }
                }
            }
        }
        .padding(10)
        .glassEffect(.regular.tint(AgentPalette.orange.opacity(0.08)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onDrop(of: [.image, .url, .plainText], isTargeted: nil) { MagnetDrop.handle($0, model: model) }
        .animation(Motion.smooth, value: model.magnetBusy)
        .animation(Motion.smooth, value: model.magnetCustomOpen)
    }

    private func runCustom() {
        let text = model.magnetCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.magnetCustomOpen = false
        model.magnetCustom = ""
        Task { await model.mergeMagnet(text) }
    }
}

/// One collected piece.
struct MagnetCard: View {
    let item: MagnetItem
    let model: BrowserModel

    var body: some View {
        let host = URL(string: item.linkURL ?? item.pageURL)?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
        VStack(alignment: .leading, spacing: 5) {
            switch item.kind {
            case .text:
                if let h = item.linkTitle, !h.isEmpty {
                    Text(h).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(item.text).font(.system(size: 11.5)).lineLimit(4)
            case .image:
                if let f = item.imageFile, let img = NSImage(contentsOf: MagnetStore.imageURL(f)) {
                    Image(nsImage: img).resizable().scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: 90).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if !item.text.isEmpty { Text(item.text).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2) }
            case .link:
                Text(item.linkTitle ?? item.linkURL ?? "").font(.system(size: 11.5, weight: .medium)).lineLimit(2)
                if !item.text.isEmpty { Text(item.text).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(3) }
            }
            HStack(spacing: 4) {
                if item.foundBySpark {
                    Text("✨ Spark found").font(.system(size: 9, weight: .semibold)).foregroundStyle(AgentPalette.orange)
                }
                Text(host).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Button { model.magnet.remove(item) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14, height: 14)
                }
                .buttonStyle(.pressable).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.18)))
        .contextMenu {
            if let u = URL(string: item.linkURL ?? item.pageURL) {
                Button("Open Source") { model.newTab(url: u) }
            }
            Button("Move Up") { model.magnet.move(item, by: -1) }
            Button("Move Down") { model.magnet.move(item, by: 1) }
            Divider()
            Button("Remove") { model.magnet.remove(item) }
        }
    }
}

enum MagnetDrop {
    /// Text, links or images dragged from a page (or Finder) onto the Magnet.
    @MainActor static func handle(_ providers: [NSItemProvider], model: BrowserModel) -> Bool {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let img = NSImage(data: data), let tiff = img.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                    Task { @MainActor in model.addDroppedToMagnet(imageData: png); model.magnetOpen = true }
                }
                return true
            }
            if p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    Task { @MainActor in model.addDroppedToMagnet(url: url) }
                }
                return true
            }
            if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    Task { @MainActor in model.addDroppedToMagnet(text: s) }
                }
                return true
            }
        }
        return false
    }
}

/// The merged note: rendered preview + copy / Notes / file.
struct MagnetResultView: View {
    @Bindable var model: BrowserModel
    let markdown: String

    var body: some View {
        VStack(spacing: 0) {
            HTMLView(html: Markdown.page(markdown, dark: model.glassIsDark || model.systemDark))
                .frame(minWidth: 620, minHeight: 460)
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(AgentPalette.orange)
                Text("Spark's note").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(markdown, forType: .string)
                    model.showToast(L("Copied"))
                }
                Button("Save to Notes") {
                    if let err = MagnetExport.saveToNotes(markdown) { model.showToast("⚠️ " + err) }
                    else { model.showToast(L("Saved to Notes")) }
                }
                Button("Save as File…") { MagnetExport.saveAsFile(markdown) }
                Button("Close") { model.magnetResult = nil }
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.regular)
            .padding(12)
        }
    }
}

/// Read-only HTML preview.
struct HTMLView: NSViewRepresentable {
    let html: String
    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false   // the note is AI output: display only
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.setValue(false, forKey: "drawsBackground")
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) { w.loadHTMLString(html, baseURL: MagnetStore.dir) }
}

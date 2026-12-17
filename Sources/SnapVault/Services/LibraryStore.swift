import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class LibraryStore: ObservableObject {
    @Published var items: [CaptureItem] = []
    @Published var selectedID: UUID?
    @Published var searchQuery: String = ""
    @Published var statusToast: String?

    let storageDirectory: URL

    private var imageCache: [UUID: CGImage] = [:]
    private var renderedCache: [UUID: NSImage] = [:]
    private var undoStacks: [UUID: [([Annotation], NormalizedRect?)]] = [:]
    private var redoStacks: [UUID: [([Annotation], NormalizedRect?)]] = [:]
    private var toastTask: Task<Void, Never>?

    init() {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        self.storageDirectory = pictures.appendingPathComponent("SnapVault", isDirectory: true)
        ensureStorageDirectory()
        loadAll()
    }

    var selectedItem: CaptureItem? {
        guard let selectedID else { return items.first }
        return items.first(where: { $0.id == selectedID }) ?? items.first
    }

    var filteredItems: [CaptureItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let query = trimmed.lowercased()
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return items.filter { item in
            item.title.lowercased().contains(query)
                || item.mode.rawValue.lowercased().contains(query)
                || formatter.string(from: item.createdAt).lowercased().contains(query)
        }
    }

    func ensureStorageDirectory() {
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
    }

    func loadAll() {
        ensureStorageDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: storageDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var loaded: [CaptureItem] = []
        for file in files where file.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: file),
               let item = try? decoder.decode(CaptureItem.self, from: data) {
                let pngURL = storageDirectory.appendingPathComponent(item.originalFilename)
                if FileManager.default.fileExists(atPath: pngURL.path) {
                    loaded.append(item)
                }
            }
        }

        // Sort newest-first.
        loaded.sort { $0.createdAt > $1.createdAt }
        items = loaded
        if selectedID == nil || !items.contains(where: { $0.id == selectedID }) {
            selectedID = items.first?.id
        }
    }

    @discardableResult
    func addCapture(image: CGImage, mode: CaptureMode) -> CaptureItem {
        ensureStorageDirectory()
        let id = UUID()
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let title = "\(mode.rawValue) \(formatter.string(from: now))"

        let item = CaptureItem(
            id: id,
            createdAt: now,
            title: title,
            mode: mode,
            pixelWidth: image.width,
            pixelHeight: image.height,
            annotations: [],
            cropRect: nil
        )

        let originalURL = storageDirectory.appendingPathComponent(item.originalFilename)
        if let data = ImageRenderer.pngData(from: image) {
            try? data.write(to: originalURL, options: .atomic)
        }

        imageCache[id] = image
        items.insert(item, at: 0)
        selectedID = id
        persistMetadataAndRendered(item)
        showToast("Captured & saved to SnapVault")
        return item
    }

    func baseImage(for item: CaptureItem) -> CGImage? {
        if let cached = imageCache[item.id] {
            return cached
        }
        let url = storageDirectory.appendingPathComponent(item.originalFilename)
        guard let nsImg = NSImage(contentsOf: url),
              let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        imageCache[item.id] = cgImg
        return cgImg
    }

    func renderedNSImage(for item: CaptureItem) -> NSImage? {
        if let cached = renderedCache[item.id] {
            return cached
        }
        guard let base = baseImage(for: item) else { return nil }
        let rendered = item.hasEdits ? ImageRenderer.render(baseImage: base, item: item) : base
        let nsImg = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
        renderedCache[item.id] = nsImg
        return nsImg
    }

    func renderedFileURL(for item: CaptureItem) -> URL {
        let editedURL = storageDirectory.appendingPathComponent(item.renderedFilename)
        if item.hasEdits && FileManager.default.fileExists(atPath: editedURL.path) {
            return editedURL
        }
        return storageDirectory.appendingPathComponent(item.originalFilename)
    }

    /// Creates an NSItemProvider backed by a clean, human-readable PNG filename
    /// for drag-and-drop into Slack, Mail, Notes, Chrome, Figma, or Finder.
    func dragItemProvider(for item: CaptureItem) -> NSItemProvider {
        let sourceURL = renderedFileURL(for: item)
        let safeTitle = item.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapVaultDrag", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let friendlyURL = tempDir.appendingPathComponent("\(safeTitle).png")
        try? FileManager.default.removeItem(at: friendlyURL)

        if (try? FileManager.default.copyItem(at: sourceURL, to: friendlyURL)) != nil,
           let provider = NSItemProvider(contentsOf: friendlyURL) {
            provider.suggestedName = "\(safeTitle).png"
            return provider
        }
        if let provider = NSItemProvider(contentsOf: sourceURL) {
            provider.suggestedName = "\(safeTitle).png"
            return provider
        }
        return NSItemProvider()
    }

    func updateItem(_ id: UUID, recordUndo: Bool = true, mutate: (inout CaptureItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if recordUndo {
            let current = items[idx]
            undoStacks[id, default: []].append((current.annotations, current.cropRect))
            redoStacks[id] = []
        }
        mutate(&items[idx])
        renderedCache.removeValue(forKey: id)
        persistMetadataAndRendered(items[idx])
    }

    func canUndo(_ id: UUID) -> Bool {
        !(undoStacks[id]?.isEmpty ?? true)
    }

    func canRedo(_ id: UUID) -> Bool {
        !(redoStacks[id]?.isEmpty ?? true)
    }

    func undo(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let previous = undoStacks[id]?.popLast() else { return }
        let current = items[idx]
        redoStacks[id, default: []].append((current.annotations, current.cropRect))
        items[idx].annotations = previous.0
        items[idx].cropRect = previous.1
        renderedCache.removeValue(forKey: id)
        persistMetadataAndRendered(items[idx])
    }

    func redo(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let nextState = redoStacks[id]?.popLast() else { return }
        let current = items[idx]
        undoStacks[id, default: []].append((current.annotations, current.cropRect))
        items[idx].annotations = nextState.0
        items[idx].cropRect = nextState.1
        renderedCache.removeValue(forKey: id)
        persistMetadataAndRendered(items[idx])
    }

    func resetCrop(_ id: UUID) {
        updateItem(id) { $0.cropRect = nil }
        showToast("Crop reset")
    }

    func copyToClipboard(_ item: CaptureItem, toastMessage: String = "Copied image to clipboard") {
        guard let base = baseImage(for: item) else { return }
        let rendered = item.hasEdits ? ImageRenderer.render(baseImage: base, item: item) : base
        guard let png = ImageRenderer.pngData(from: rendered) else { return }

        let pb = NSPasteboard.general
        pb.clearContents()
        let pbItem = NSPasteboardItem()
        pbItem.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation {
            pbItem.setData(tiff, forType: .tiff)
        }
        pb.writeObjects([pbItem])
        showToast(toastMessage)
    }

    func exportImage(_ item: CaptureItem, defaultFormat: ExportFormat = .png, quality: Double = 0.9) {
        guard let base = baseImage(for: item) else { return }
        let rendered = item.hasEdits ? ImageRenderer.render(baseImage: base, item: item) : base

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [defaultFormat.contentType]
        panel.nameFieldStringValue = "\(item.title).\(defaultFormat.fileExtension)"

        let optionsState = ExportPanelState(format: defaultFormat, quality: quality) { newFormat in
            panel.allowedContentTypes = [newFormat.contentType]
            let currentName = panel.nameFieldStringValue
            let baseName = (currentName as NSString).deletingPathExtension
            let stem = baseName.isEmpty ? item.title : baseName
            panel.nameFieldStringValue = "\(stem).\(newFormat.fileExtension)"
        }

        let accessory = NSHostingView(rootView: ExportPanelAccessoryView(state: optionsState))
        accessory.frame = NSRect(x: 0, y: 0, width: 340, height: 64)
        panel.accessoryView = accessory

        if panel.runModal() == .OK, let dest = panel.url {
            let chosenFormat = optionsState.format
            guard let data = ImageRenderer.encode(rendered, as: chosenFormat, quality: optionsState.quality) else {
                showToast("Failed to encode \(chosenFormat.rawValue)")
                return
            }
            do {
                try data.write(to: dest, options: .atomic)
                showToast("Exported \(dest.lastPathComponent)")
            } catch {
                showToast("Export failed: \(error.localizedDescription)")
            }
        }
    }

    func exportPNG(_ item: CaptureItem) {
        exportImage(item, defaultFormat: .png, quality: 0.9)
    }

    func revealInFinder(_ item: CaptureItem) {
        let url = renderedFileURL(for: item)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openLibraryFolder() {
        ensureStorageDirectory()
        NSWorkspace.shared.open(storageDirectory)
    }

    func delete(_ item: CaptureItem) {
        let fm = FileManager.default
        try? fm.removeItem(at: storageDirectory.appendingPathComponent(item.originalFilename))
        try? fm.removeItem(at: storageDirectory.appendingPathComponent(item.renderedFilename))
        try? fm.removeItem(at: storageDirectory.appendingPathComponent(item.metadataFilename))
        imageCache.removeValue(forKey: item.id)
        renderedCache.removeValue(forKey: item.id)
        undoStacks.removeValue(forKey: item.id)
        redoStacks.removeValue(forKey: item.id)
        items.removeAll { $0.id == item.id }
        if selectedID == item.id {
            selectedID = items.first?.id
        }
        showToast("Deleted capture")
    }

    func showToast(_ message: String) {
        statusToast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.statusToast = nil
        }
    }

    private func persistMetadataAndRendered(_ item: CaptureItem) {
        ensureStorageDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let metaURL = storageDirectory.appendingPathComponent(item.metadataFilename)
        if let data = try? encoder.encode(item) {
            try? data.write(to: metaURL, options: .atomic)
        }

        let editedURL = storageDirectory.appendingPathComponent(item.renderedFilename)
        if item.hasEdits, let base = baseImage(for: item) {
            let rendered = ImageRenderer.render(baseImage: base, item: item)
            if let png = ImageRenderer.pngData(from: rendered) {
                try? png.write(to: editedURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: editedURL)
        }
    }
}

@MainActor
private final class ExportPanelState: ObservableObject {
    @Published var format: ExportFormat {
        didSet { onFormatChanged(format) }
    }
    @Published var quality: Double
    private let onFormatChanged: (ExportFormat) -> Void

    init(format: ExportFormat, quality: Double, onFormatChanged: @escaping (ExportFormat) -> Void) {
        self.format = format
        self.quality = quality
        self.onFormatChanged = onFormatChanged
    }
}

private struct ExportPanelAccessoryView: View {
    @ObservedObject var state: ExportPanelState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Format:")
                    .frame(width: 56, alignment: .trailing)
                Picker("", selection: $state.format) {
                    ForEach(ExportFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            if state.format.supportsQuality {
                HStack(spacing: 10) {
                    Text("Quality:")
                        .frame(width: 56, alignment: .trailing)
                    Slider(value: $state.quality, in: 0.3...1.0, step: 0.05)
                    Text("\(Int(round(state.quality * 100)))%")
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

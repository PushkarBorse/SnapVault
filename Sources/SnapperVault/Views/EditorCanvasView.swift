import AppKit
import SwiftUI

enum ResizeCorner: Equatable {
    case topLeft, topRight, bottomLeft, bottomRight
}

enum ActiveManipulation: Equatable {
    case move(id: UUID, originalStart: NormalizedPoint, originalEnd: NormalizedPoint)
    case resizeStart(id: UUID)
    case resizeEnd(id: UUID)
    case resizeCorner(id: UUID, corner: ResizeCorner, anchor: NormalizedPoint)
}

@MainActor
final class EditorState: ObservableObject {
    @Published var selectedTool: AnnotationTool = .rectangle
    @Published var selectedColor: CodableColor = .red
    @Published var lineWidth: Double = 4.0
    @Published var blurStyle: BlurStyle = .gaussian
    @Published var blurIntensity: Double = 24.0
    @Published var selectedAnnotationID: UUID?
    @Published var showTray: Bool = true

    // Canvas draft / move / resize / text callout state
    @Published var dragStart: NormalizedPoint?
    @Published var dragCurrent: NormalizedPoint?
    @Published var activeManipulation: ActiveManipulation?
    @Published var previewAnnotation: Annotation?
    @Published var pendingTextPoint: NormalizedPoint?
    @Published var editingTextAnnotationID: UUID?
    @Published var pendingTextValue: String = ""
    @Published var showTextPrompt: Bool = false

    // Double-click detection for editing text annotations
    var lastTapAnnotationID: UUID?
    var lastTapDate: Date?

    // Keyboard monitor for Delete/Backspace/Escape and single-key tool shortcuts
    private var keyMonitor: Any?

    func beginEditingText(_ annotation: Annotation) {
        editingTextAnnotationID = annotation.id
        pendingTextPoint = annotation.start
        pendingTextValue = annotation.text
        showTextPrompt = true
    }

    func installKeyMonitor(
        onDelete: @escaping () -> Void,
        onEscape: @escaping () -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onSelectTool: @escaping (AnnotationTool) -> Void
    ) {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Do not intercept keys while typing inside a text field or text view.
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView || responder is NSText {
                return event
            }
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let keyChar = event.charactersIgnoringModifiers?.lowercased()

            // Undo: Control+Z or Command+Z; Redo: Control+Shift+Z or Command+Shift+Z
            if keyChar == "z" && !mods.contains(.option) {
                let isCtrlOnly = mods == [.control]
                let isCmdOnly = mods == [.command]
                let isCtrlShift = mods == [.control, .shift]
                let isCmdShift = mods == [.command, .shift]
                if isCtrlOnly || isCmdOnly {
                    onUndo()
                    return nil
                }
                if isCtrlShift || isCmdShift {
                    onRedo()
                    return nil
                }
            }

            if event.keyCode == 51 || event.keyCode == 117 { // Delete or Forward Delete
                if self.selectedAnnotationID != nil {
                    onDelete()
                    return nil
                }
            } else if event.keyCode == 53 { // Escape
                if self.selectedAnnotationID != nil {
                    onEscape()
                    return nil
                }
            } else if mods.isEmpty, let chars = keyChar {
                // Single-key tool switching when no modifier keys are pressed.
                switch chars {
                case "v": onSelectTool(.select); return nil
                case "r": onSelectTool(.rectangle); return nil
                case "a": onSelectTool(.arrow); return nil
                case "h": onSelectTool(.highlighter); return nil
                case "t": onSelectTool(.text); return nil
                case "b": onSelectTool(.blur); return nil
                case "c": onSelectTool(.crop); return nil
                default: break
                }
            }
            return event
        }
    }

    func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

struct EditorCanvasView: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var editorState: EditorState
    @ObservedObject var settings: AppSettings
    let item: CaptureItem

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(nsColor: .underPageBackgroundColor)

                if let baseCG = store.baseImage(for: item) {
                    let imgSize = CGSize(width: baseCG.width, height: baseCG.height)
                    let baseNSImage = NSImage(cgImage: baseCG, size: NSSize(width: baseCG.width, height: baseCG.height))
                    let displaySize = fitSize(imageSize: imgSize, in: CGSize(width: max(100, geo.size.width - 40), height: max(100, geo.size.height - 40)))
                    let scaleBase = max(1.0, min(displaySize.width, displaySize.height) / 800.0)

                    ZStack(alignment: .topLeading) {
                        // Base image + main canvas drag/draw gesture
                        Image(nsImage: baseNSImage)
                            .resizable()
                            .frame(width: displaySize.width, height: displaySize.height)
                            .contentShape(Rectangle())
                            .gesture(makeCanvasDragGesture(displaySize: displaySize))

                        // Existing annotations (substituting live preview while moving/resizing)
                        ForEach(item.annotations) { annotation in
                            let displayed = (editorState.previewAnnotation?.id == annotation.id)
                                ? (editorState.previewAnnotation ?? annotation)
                                : annotation
                            AnnotationOverlayShape(
                                annotation: displayed,
                                baseCG: baseCG,
                                baseNSImage: baseNSImage,
                                canvasSize: displaySize,
                                scaleBase: scaleBase,
                                isSelected: editorState.selectedAnnotationID == annotation.id,
                                isDraft: false
                            )
                        }

                        // Live draft annotation while drawing a new shape/blur/crop
                        if let start = editorState.dragStart, let current = editorState.dragCurrent {
                            if editorState.selectedTool == .crop {
                                let rect = NormalizedRect.from(start: start, end: current)
                                CropOverlayView(cropRect: rect, canvasSize: displaySize)
                            } else if let kind = annotationKind(for: editorState.selectedTool) {
                                let draft = Annotation(
                                    kind: kind,
                                    start: start,
                                    end: current,
                                    color: editorState.selectedColor,
                                    lineWidth: editorState.lineWidth,
                                    blurStyle: kind == .blur ? editorState.blurStyle : nil,
                                    blurIntensity: kind == .blur ? editorState.blurIntensity : nil
                                )
                                AnnotationOverlayShape(
                                    annotation: draft,
                                    baseCG: baseCG,
                                    baseNSImage: baseNSImage,
                                    canvasSize: displaySize,
                                    scaleBase: scaleBase,
                                    isSelected: false,
                                    isDraft: true
                                )
                            }
                        } else if let crop = item.cropRect, crop.isValid {
                            CropOverlayView(cropRect: crop, canvasSize: displaySize)
                        }

                        // Interactive resize handles for the currently selected annotation
                        // (active in ALL tool modes so you can tweak corners/endpoints immediately!)
                        if let selID = editorState.selectedAnnotationID,
                           let baseSel = item.annotations.first(where: { $0.id == selID }) {
                            let activeAnn = (editorState.previewAnnotation?.id == selID)
                                ? (editorState.previewAnnotation ?? baseSel)
                                : baseSel
                            selectedHandlesLayer(for: activeAnn, original: baseSel, displaySize: displaySize)
                        }
                    }
                    .frame(width: displaySize.width, height: displaySize.height)
                    .overlay(CanvasCursorView(cursor: cursor(for: editorState.selectedTool)))
                    .coordinateSpace(name: "editorCanvas")
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
                    .contextMenu {
                        if let selID = editorState.selectedAnnotationID,
                           let selAnn = item.annotations.first(where: { $0.id == selID }) {
                            if selAnn.kind == .text {
                                Button("Edit Text…") {
                                    editorState.beginEditingText(selAnn)
                                }
                            }
                            Button("Delete Selected Annotation", role: .destructive) {
                                deleteSelectedAnnotation()
                            }
                            Divider()
                        }
                        Button("Copy Image") {
                            store.copyToClipboard(item)
                        }
                        Button("Save As…") {
                            store.exportImage(item, defaultFormat: settings.defaultExportFormat, quality: settings.exportQuality)
                        }
                        Menu("Export As") {
                            ForEach(ExportFormat.allCases) { format in
                                Button(format.rawValue) {
                                    store.exportImage(item, defaultFormat: format, quality: settings.exportQuality)
                                }
                            }
                        }
                        Button("Reveal in Finder") {
                            store.revealInFinder(item)
                        }
                        if item.cropRect != nil {
                            Divider()
                            Button("Reset Crop") {
                                store.resetCrop(item.id)
                            }
                        }
                        Divider()
                        Button("Delete Capture", role: .destructive) {
                            store.delete(item)
                        }
                    }
                } else {
                    Text("Unable to load screenshot image.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            editorState.installKeyMonitor(
                onDelete: { deleteSelectedAnnotation() },
                onEscape: { editorState.selectedAnnotationID = nil },
                onUndo: {
                    if let currentItemID = store.selectedItem?.id {
                        store.undo(currentItemID)
                    }
                },
                onRedo: {
                    if let currentItemID = store.selectedItem?.id {
                        store.redo(currentItemID)
                    }
                },
                onSelectTool: { tool in editorState.selectedTool = tool }
            )
        }
        .onDisappear {
            editorState.removeKeyMonitor()
        }
        .sheet(isPresented: $editorState.showTextPrompt) {
            VStack(alignment: .leading, spacing: 12) {
                Text(editorState.editingTextAnnotationID == nil ? "Add Text Callout" : "Edit Text Callout")
                    .font(.headline)
                TextField("Type callout text…", text: $editorState.pendingTextValue)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                    .onSubmit { commitTextAnnotation() }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        cancelTextPrompt()
                    }
                    Button(editorState.editingTextAnnotationID == nil ? "Add" : "Save") {
                        commitTextAnnotation()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(editorState.pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func selectedHandlesLayer(
        for activeAnn: Annotation,
        original: Annotation,
        displaySize: CGSize
    ) -> some View {
        let startPx = activeAnn.start.toPixelPoint(imageSize: displaySize)
        let endPx = activeAnn.end.toPixelPoint(imageSize: displaySize)
        let rect = activeAnn.boundingRect
        let px = rect.toPixelRect(imageSize: displaySize)

        switch activeAnn.kind {
        case .arrow:
            DraggableHandle(
                position: startPx,
                onDragChanged: { pt in
                    var updated = editorState.previewAnnotation ?? original
                    updated.start = NormalizedPoint.fromPixelPoint(pt, imageSize: displaySize)
                    editorState.previewAnnotation = updated
                },
                onDragEnded: { pt in
                    var updated = editorState.previewAnnotation ?? original
                    updated.start = NormalizedPoint.fromPixelPoint(pt, imageSize: displaySize)
                    commitPreviewAnnotation(updated)
                }
            )
            DraggableHandle(
                position: endPx,
                onDragChanged: { pt in
                    var updated = editorState.previewAnnotation ?? original
                    updated.end = NormalizedPoint.fromPixelPoint(pt, imageSize: displaySize)
                    editorState.previewAnnotation = updated
                },
                onDragEnded: { pt in
                    var updated = editorState.previewAnnotation ?? original
                    updated.end = NormalizedPoint.fromPixelPoint(pt, imageSize: displaySize)
                    commitPreviewAnnotation(updated)
                }
            )

        case .rectangle, .highlighter, .blur:
            let origRect = original.boundingRect
            let corners: [(CGPoint, NormalizedPoint)] = [
                (CGPoint(x: px.minX, y: px.minY), NormalizedPoint(x: origRect.maxX, y: origRect.maxY)),
                (CGPoint(x: px.maxX, y: px.minY), NormalizedPoint(x: origRect.minX, y: origRect.maxY)),
                (CGPoint(x: px.minX, y: px.maxY), NormalizedPoint(x: origRect.maxX, y: origRect.minY)),
                (CGPoint(x: px.maxX, y: px.maxY), NormalizedPoint(x: origRect.minX, y: origRect.minY))
            ]
            ForEach(0..<corners.count, id: \.self) { idx in
                let (pos, anchor) = corners[idx]
                DraggableHandle(
                    position: pos,
                    onDragChanged: { pt in
                        var updated = editorState.previewAnnotation ?? original
                        updated.start = anchor
                        updated.end = NormalizedPoint.fromPixelPoint(pt, imageSize: displaySize)
                        editorState.previewAnnotation = updated
                    },
                    onDragEnded: { pt in
                        var updated = editorState.previewAnnotation ?? original
                        updated.start = anchor
                        updated.end = NormalizedPoint.fromPixelPoint(pt, imageSize: displaySize)
                        commitPreviewAnnotation(updated)
                    }
                )
            }

        case .text:
            EmptyView()
        }
    }

    private func commitPreviewAnnotation(_ updated: Annotation) {
        if let currentItemID = store.selectedItem?.id {
            store.updateItem(currentItemID) { capture in
                if let idx = capture.annotations.firstIndex(where: { $0.id == updated.id }) {
                    capture.annotations[idx] = updated
                }
            }
        }
        editorState.previewAnnotation = nil
        editorState.activeManipulation = nil
    }

    private func deleteSelectedAnnotation() {
        guard let annID = editorState.selectedAnnotationID,
              let currentItemID = store.selectedItem?.id else { return }
        store.updateItem(currentItemID) { $0.annotations.removeAll { $0.id == annID } }
        editorState.selectedAnnotationID = nil
    }

    private func makeCanvasDragGesture(displaySize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("editorCanvas"))
            .onChanged { value in
                let start = NormalizedPoint.fromPixelPoint(value.startLocation, imageSize: displaySize)
                let current = NormalizedPoint.fromPixelPoint(value.location, imageSize: displaySize)

                if editorState.selectedTool == .text {
                    return
                }

                // In Select mode, OR when dragging the body of the currently selected annotation, move it.
                if editorState.selectedTool == .select {
                    handleMoveDragChanged(start: start, current: current, allowSelectingAny: true)
                    return
                }

                if editorState.activeManipulation != nil {
                    handleMoveDragChanged(start: start, current: current, allowSelectingAny: false)
                    return
                }

                // If user starts dragging inside an already-selected annotation's body (except crop), move it.
                if editorState.selectedTool != .crop,
                   editorState.dragStart == nil,
                   let selID = editorState.selectedAnnotationID,
                   let selAnn = item.annotations.first(where: { $0.id == selID }),
                   hitTestSingle(selAnn, at: start) {
                    editorState.activeManipulation = .move(
                        id: selID,
                        originalStart: selAnn.start,
                        originalEnd: selAnn.end
                    )
                    editorState.previewAnnotation = selAnn
                    handleMoveDragChanged(start: start, current: current, allowSelectingAny: false)
                    return
                }

                editorState.dragStart = start
                editorState.dragCurrent = current
            }
            .onEnded { value in
                let start = NormalizedPoint.fromPixelPoint(value.startLocation, imageSize: displaySize)
                let end = NormalizedPoint.fromPixelPoint(value.location, imageSize: displaySize)

                defer {
                    editorState.dragStart = nil
                    editorState.dragCurrent = nil
                    editorState.activeManipulation = nil
                    editorState.previewAnnotation = nil
                }

                if editorState.activeManipulation != nil || editorState.selectedTool == .select {
                    handleMoveDragEnded(start: start, end: end)
                    return
                }

                if editorState.selectedTool == .text {
                    // Clicking an existing text callout in Text mode opens it for editing instead of stacking a new one.
                    if let hitID = hitTestAnnotation(at: start),
                       let hitAnn = item.annotations.first(where: { $0.id == hitID && $0.kind == .text }) {
                        editorState.selectedAnnotationID = hitID
                        editorState.beginEditingText(hitAnn)
                        return
                    }
                    editorState.editingTextAnnotationID = nil
                    editorState.pendingTextPoint = start
                    editorState.pendingTextValue = ""
                    editorState.showTextPrompt = true
                    return
                }

                let dist = hypot(end.x - start.x, end.y - start.y)
                if dist <= 0.006 {
                    // Short click in a drawing tool selects an existing annotation under the cursor (or deselects).
                    let hitID = hitTestAnnotation(at: end)
                    editorState.selectedAnnotationID = hitID
                    if let hitID, let hitAnn = item.annotations.first(where: { $0.id == hitID }) {
                        syncToolbarToAnnotation(hitAnn)
                    }
                    return
                }

                if editorState.selectedTool == .crop {
                    let rect = NormalizedRect.from(start: start, end: end)
                    if rect.isValid {
                        store.updateItem(item.id) { $0.cropRect = rect }
                        store.showToast("Crop applied (auto-saved)")
                    }
                    return
                }

                if let kind = annotationKind(for: editorState.selectedTool) {
                    let newAnnotation = Annotation(
                        kind: kind,
                        start: start,
                        end: end,
                        color: editorState.selectedColor,
                        lineWidth: editorState.lineWidth,
                        blurStyle: kind == .blur ? editorState.blurStyle : nil,
                        blurIntensity: kind == .blur ? editorState.blurIntensity : nil
                    )
                    store.updateItem(item.id) { $0.annotations.append(newAnnotation) }
                    editorState.selectedAnnotationID = newAnnotation.id
                }
            }
    }

    private func handleMoveDragChanged(
        start: NormalizedPoint,
        current: NormalizedPoint,
        allowSelectingAny: Bool
    ) {
        if editorState.activeManipulation == nil, allowSelectingAny {
            if let hitID = hitTestAnnotation(at: start),
               let hitAnn = item.annotations.first(where: { $0.id == hitID }) {
                editorState.selectedAnnotationID = hitID
                syncToolbarToAnnotation(hitAnn)
                editorState.activeManipulation = .move(
                    id: hitID,
                    originalStart: hitAnn.start,
                    originalEnd: hitAnn.end
                )
                editorState.previewAnnotation = hitAnn
            } else {
                return
            }
        }

        guard case .move(_, let origStart, let origEnd) = editorState.activeManipulation,
              var updated = editorState.previewAnnotation else { return }

        let rawDX = current.x - start.x
        let rawDY = current.y - start.y
        let minX = min(origStart.x, origEnd.x)
        let maxX = max(origStart.x, origEnd.x)
        let minY = min(origStart.y, origEnd.y)
        let maxY = max(origStart.y, origEnd.y)
        let dx = max(-minX, min(1.0 - maxX, rawDX))
        let dy = max(-minY, min(1.0 - maxY, rawDY))
        updated.start = NormalizedPoint(x: origStart.x + dx, y: origStart.y + dy)
        updated.end = NormalizedPoint(x: origEnd.x + dx, y: origEnd.y + dy)
        editorState.previewAnnotation = updated
    }

    private func handleMoveDragEnded(start: NormalizedPoint, end: NormalizedPoint) {
        let movedDist = hypot(end.x - start.x, end.y - start.y)

        if let finalAnn = editorState.previewAnnotation, movedDist > 0.002 {
            store.updateItem(item.id) { capture in
                if let idx = capture.annotations.firstIndex(where: { $0.id == finalAnn.id }) {
                    capture.annotations[idx] = finalAnn
                }
            }
            editorState.lastTapAnnotationID = nil
            editorState.lastTapDate = nil
            return
        }

        // Click (no drag): select or double-click to edit text.
        let hitID = hitTestAnnotation(at: end)
        editorState.selectedAnnotationID = hitID

        if let hitID, let ann = item.annotations.first(where: { $0.id == hitID }) {
            syncToolbarToAnnotation(ann)
            let now = Date()
            if ann.kind == .text,
               editorState.lastTapAnnotationID == hitID,
               let lastDate = editorState.lastTapDate,
               now.timeIntervalSince(lastDate) < 0.4 {
                editorState.lastTapAnnotationID = nil
                editorState.lastTapDate = nil
                editorState.beginEditingText(ann)
            } else {
                editorState.lastTapAnnotationID = hitID
                editorState.lastTapDate = now
            }
        } else {
            editorState.lastTapAnnotationID = nil
            editorState.lastTapDate = nil
        }
    }

    private func syncToolbarToAnnotation(_ annotation: Annotation) {
        editorState.selectedColor = annotation.color
        editorState.lineWidth = annotation.lineWidth
        if annotation.kind == .blur {
            editorState.blurStyle = annotation.effectiveBlurStyle
            editorState.blurIntensity = annotation.effectiveBlurIntensity
        }
    }

    private func commitTextAnnotation() {
        let trimmed = editorState.pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancelTextPrompt()
            return
        }

        if let editID = editorState.editingTextAnnotationID {
            store.updateItem(item.id) { capture in
                if let idx = capture.annotations.firstIndex(where: { $0.id == editID }) {
                    capture.annotations[idx].text = trimmed
                }
            }
            editorState.selectedAnnotationID = editID
        } else if let pt = editorState.pendingTextPoint {
            let estWidth = min(0.45, max(0.10, Double(trimmed.count) * 0.013 + 0.04))
            let ann = Annotation(
                kind: .text,
                start: pt,
                end: NormalizedPoint(x: min(1, pt.x + estWidth), y: min(1, pt.y + 0.055)),
                color: editorState.selectedColor,
                lineWidth: editorState.lineWidth,
                text: trimmed
            )
            store.updateItem(item.id) { $0.annotations.append(ann) }
            editorState.selectedAnnotationID = ann.id
        }

        cancelTextPrompt()
    }

    private func cancelTextPrompt() {
        editorState.showTextPrompt = false
        editorState.editingTextAnnotationID = nil
        editorState.pendingTextPoint = nil
        editorState.pendingTextValue = ""
    }

    private func hitTestAnnotation(at pt: NormalizedPoint) -> UUID? {
        for ann in item.annotations.reversed() {
            if hitTestSingle(ann, at: pt) {
                return ann.id
            }
        }
        return nil
    }

    private func hitTestSingle(_ ann: Annotation, at pt: NormalizedPoint) -> Bool {
        switch ann.kind {
        case .arrow:
            return distanceFromPoint(pt, toSegmentStart: ann.start, end: ann.end) <= 0.03

        case .text:
            let estWidth = max(ann.boundingRect.width, min(0.5, Double(ann.text.count) * 0.013 + 0.05))
            let estHeight = max(ann.boundingRect.height, 0.055)
            let pad = 0.015
            return pt.x >= ann.start.x - pad && pt.x <= ann.start.x + estWidth + pad &&
                pt.y >= ann.start.y - pad && pt.y <= ann.start.y + estHeight + pad

        case .rectangle, .highlighter, .blur:
            let rect = ann.boundingRect
            let pad = 0.02
            return pt.x >= rect.minX - pad && pt.x <= rect.maxX + pad &&
                pt.y >= rect.minY - pad && pt.y <= rect.maxY + pad
        }
    }

    private func distanceFromPoint(
        _ p: NormalizedPoint,
        toSegmentStart a: NormalizedPoint,
        end b: NormalizedPoint
    ) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 1e-8 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(p.x - projX, p.y - projY)
    }

    private func annotationKind(for tool: AnnotationTool) -> AnnotationKind? {
        switch tool {
        case .rectangle: return .rectangle
        case .arrow: return .arrow
        case .highlighter: return .highlighter
        case .blur: return .blur
        case .text: return .text
        case .select, .crop: return nil
        }
    }

    private func cursor(for tool: AnnotationTool) -> NSCursor {
        switch tool {
        case .select:
            return .arrow
        case .text:
            return .iBeam
        case .rectangle, .arrow, .highlighter, .blur, .crop:
            return .crosshair
        }
    }

    private func fitSize(imageSize: CGSize, in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let ratio = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
    }
}

private struct CanvasCursorView: NSViewRepresentable {
    let cursor: NSCursor

    func makeNSView(context: Context) -> CursorNSView {
        let view = CursorNSView()
        view.cursor = cursor
        return view
    }

    func updateNSView(_ nsView: CursorNSView, context: Context) {
        if nsView.cursor !== cursor {
            nsView.cursor = cursor
            nsView.applyCursorIfInside()
        }
    }

    final class CursorNSView: NSView {
        var cursor: NSCursor = .arrow
        private var trackingAreaRef: NSTrackingArea?
        private var isMouseInside = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingAreaRef {
                removeTrackingArea(existing)
            }
            let options: NSTrackingArea.Options = [
                .mouseEnteredAndExited,
                .mouseMoved,
                .cursorUpdate,
                .activeInKeyWindow,
                .inVisibleRect
            ]
            let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
            addTrackingArea(area)
            trackingAreaRef = area
        }

        override func mouseEntered(with event: NSEvent) {
            isMouseInside = true
            cursor.set()
        }

        override func mouseMoved(with event: NSEvent) {
            isMouseInside = true
            cursor.set()
        }

        override func cursorUpdate(with event: NSEvent) {
            isMouseInside = true
            cursor.set()
        }

        override func mouseExited(with event: NSEvent) {
            isMouseInside = false
            NSCursor.arrow.set()
        }

        func applyCursorIfInside() {
            if isMouseInside {
                cursor.set()
            }
        }
    }
}

private struct DraggableHandle: View {
    let position: CGPoint
    let onDragChanged: (CGPoint) -> Void
    let onDragEnded: (CGPoint) -> Void

    var body: some View {
        Circle()
            .fill(Color.white)
            .frame(width: 12, height: 12)
            .overlay(
                Circle()
                    .stroke(Color.accentColor, lineWidth: 2)
            )
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .padding(6)
            .contentShape(Circle())
            .position(position)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("editorCanvas"))
                    .onChanged { value in onDragChanged(value.location) }
                    .onEnded { value in onDragEnded(value.location) }
            )
    }
}

private struct AnnotationOverlayShape: View {
    let annotation: Annotation
    let baseCG: CGImage
    let baseNSImage: NSImage
    let canvasSize: CGSize
    let scaleBase: CGFloat
    let isSelected: Bool
    let isDraft: Bool

    var body: some View {
        let start = annotation.start.toPixelPoint(imageSize: canvasSize)
        let end = annotation.end.toPixelPoint(imageSize: canvasSize)
        let rect = annotation.boundingRect.toPixelRect(imageSize: canvasSize)
        let stroke = max(2.0, CGFloat(annotation.lineWidth) * scaleBase)

        ZStack(alignment: .topLeading) {
            switch annotation.kind {
            case .rectangle:
                RoundedRectangle(cornerRadius: min(8, min(rect.width, rect.height) * 0.15))
                    .stroke(annotation.color.swiftUIColor, lineWidth: stroke)
                    .frame(width: max(1, rect.width), height: max(1, rect.height))
                    .position(x: rect.midX, y: rect.midY)

            case .arrow:
                ArrowShape(start: start, end: end, lineWidth: stroke)
                    .fill(annotation.color.swiftUIColor)

            case .highlighter:
                Rectangle()
                    .fill(annotation.color.swiftUIColor.opacity(0.36))
                    .blendMode(.multiply)
                    .frame(width: max(1, rect.width), height: max(1, rect.height))
                    .position(x: rect.midX, y: rect.midY)

            case .blur:
                let cornerRadius = min(6.0, min(rect.width, rect.height) * 0.15)
                ZStack {
                    if annotation.effectiveBlurStyle == .gaussian {
                        let previewRadius = max(3.0, CGFloat(annotation.effectiveBlurIntensity) * scaleBase * 0.55)
                        Image(nsImage: baseNSImage)
                            .resizable()
                            .frame(width: canvasSize.width, height: canvasSize.height)
                            .blur(radius: previewRadius, opaque: true)
                            .mask(
                                RoundedRectangle(cornerRadius: cornerRadius)
                                    .frame(width: max(1, rect.width), height: max(1, rect.height))
                                    .position(x: rect.midX, y: rect.midY)
                            )
                    } else {
                        let fullImgSize = CGSize(width: baseCG.width, height: baseCG.height)
                        let fullRect = annotation.boundingRect.toPixelRect(imageSize: fullImgSize)
                        let fullScale = max(1.0, min(fullImgSize.width, fullImgSize.height) / 800.0)
                        if let pixCG = ImageRenderer.redactedRegionImage(
                            from: baseCG,
                            topLeftRect: fullRect,
                            style: .pixelate,
                            intensity: annotation.effectiveBlurIntensity,
                            scaleBase: fullScale
                        ) {
                            Image(nsImage: NSImage(cgImage: pixCG, size: NSSize(width: pixCG.width, height: pixCG.height)))
                                .resizable()
                                .interpolation(.none)
                                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                                .frame(width: max(1, rect.width), height: max(1, rect.height))
                                .position(x: rect.midX, y: rect.midY)
                        }
                    }

                    if isDraft {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: max(1, rect.width), height: max(1, rect.height))
                            .position(x: rect.midX, y: rect.midY)
                    }
                }

            case .text:
                Text(annotation.text.isEmpty ? "Note" : annotation.text)
                    .font(.system(size: max(13, 18 * scaleBase), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(annotation.color.swiftUIColor, in: RoundedRectangle(cornerRadius: 7))
                    .offset(x: start.x, y: start.y)
            }

            // Selection outline (handles are rendered in the interactive top layer)
            if isSelected {
                switch annotation.kind {
                case .arrow:
                    EmptyView()

                case .rectangle, .highlighter, .blur:
                    Rectangle()
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .frame(width: max(12, rect.width), height: max(12, rect.height))
                        .position(x: rect.midX, y: rect.midY)

                case .text:
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .frame(width: max(40, rect.width + 8), height: max(28, rect.height + 8))
                        .offset(x: start.x - 4, y: start.y - 4)
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

private struct ArrowShape: Shape {
    let start: CGPoint
    let end: CGPoint
    let lineWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return path }

        let angle = atan2(dy, dx)
        let headLength = max(lineWidth * 4.2, min(length * 0.35, lineWidth * 6.0))
        let headAngle: CGFloat = .pi / 6.5

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.72,
            y: end.y - sin(angle) * headLength * 0.72
        )

        var line = Path()
        line.move(to: start)
        line.addLine(to: shaftEnd)
        path.addPath(line.strokedPath(StrokeStyle(lineWidth: lineWidth, lineCap: .round)))

        let leftWing = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let rightWing = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        path.move(to: end)
        path.addLine(to: leftWing)
        path.addLine(to: rightWing)
        path.closeSubpath()
        return path
    }
}

private struct CropOverlayView: View {
    let cropRect: NormalizedRect
    let canvasSize: CGSize

    var body: some View {
        let px = cropRect.toPixelRect(imageSize: canvasSize)
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: canvasSize))
                path.addRect(px)
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))

            Rectangle()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .frame(width: px.width, height: px.height)
                .offset(x: px.minX, y: px.minY)
        }
        .allowsHitTesting(false)
    }
}

import AppKit
import SwiftUI

@MainActor
final class EditorState: ObservableObject {
    @Published var selectedTool: AnnotationTool = .rectangle
    @Published var selectedColor: CodableColor = .red
    @Published var lineWidth: Double = 4.0
    @Published var blurStyle: BlurStyle = .gaussian
    @Published var blurIntensity: Double = 24.0
    @Published var selectedAnnotationID: UUID?
    @Published var showTray: Bool = true

    // Canvas draft / text callout state
    @Published var dragStart: NormalizedPoint?
    @Published var dragCurrent: NormalizedPoint?
    @Published var pendingTextPoint: NormalizedPoint?
    @Published var pendingTextValue: String = ""
    @Published var showTextPrompt: Bool = false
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
                        // Base image
                        Image(nsImage: baseNSImage)
                            .resizable()
                            .frame(width: displaySize.width, height: displaySize.height)

                        // Existing annotations
                        ForEach(item.annotations) { annotation in
                            AnnotationOverlayShape(
                                annotation: annotation,
                                baseCG: baseCG,
                                baseNSImage: baseNSImage,
                                canvasSize: displaySize,
                                scaleBase: scaleBase,
                                isSelected: editorState.selectedAnnotationID == annotation.id,
                                isDraft: false
                            )
                            .onTapGesture {
                                if editorState.selectedTool == .select {
                                    editorState.selectedAnnotationID = annotation.id
                                }
                            }
                        }

                        // Live draft annotation while dragging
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
                    }
                    .frame(width: displaySize.width, height: displaySize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
                    .contentShape(Rectangle())
                    .gesture(makeDragGesture(displaySize: displaySize))
                    .contextMenu {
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
                        Button("Delete", role: .destructive) {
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
        .sheet(isPresented: $editorState.showTextPrompt) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add Text Callout")
                    .font(.headline)
                TextField("Type callout text…", text: $editorState.pendingTextValue)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                    .onSubmit { commitTextAnnotation() }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        editorState.showTextPrompt = false
                        editorState.pendingTextPoint = nil
                        editorState.pendingTextValue = ""
                    }
                    Button("Add") {
                        commitTextAnnotation()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(editorState.pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
        }
    }

    private func makeDragGesture(displaySize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = NormalizedPoint.fromPixelPoint(value.startLocation, imageSize: displaySize)
                let current = NormalizedPoint.fromPixelPoint(value.location, imageSize: displaySize)

                if editorState.selectedTool == .select || editorState.selectedTool == .text {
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
                }

                if editorState.selectedTool == .select {
                    editorState.selectedAnnotationID = hitTestAnnotation(at: end)
                    return
                }

                if editorState.selectedTool == .text {
                    editorState.pendingTextPoint = start
                    editorState.pendingTextValue = ""
                    editorState.showTextPrompt = true
                    return
                }

                let dist = hypot(end.x - start.x, end.y - start.y)
                guard dist > 0.006 else { return }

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

    private func commitTextAnnotation() {
        let trimmed = editorState.pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let pt = editorState.pendingTextPoint else {
            editorState.showTextPrompt = false
            return
        }
        let ann = Annotation(
            kind: .text,
            start: pt,
            end: NormalizedPoint(x: min(1, pt.x + 0.15), y: min(1, pt.y + 0.05)),
            color: editorState.selectedColor,
            lineWidth: editorState.lineWidth,
            text: trimmed
        )
        store.updateItem(item.id) { $0.annotations.append(ann) }
        editorState.selectedAnnotationID = ann.id
        editorState.showTextPrompt = false
        editorState.pendingTextPoint = nil
        editorState.pendingTextValue = ""
    }

    private func hitTestAnnotation(at pt: NormalizedPoint) -> UUID? {
        for ann in item.annotations.reversed() {
            let rect = ann.boundingRect
            let pad = 0.02
            if pt.x >= rect.minX - pad && pt.x <= rect.maxX + pad &&
                pt.y >= rect.minY - pad && pt.y <= rect.maxY + pad {
                return ann.id
            }
        }
        return nil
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

    private func fitSize(imageSize: CGSize, in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let ratio = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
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

        Group {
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
                .allowsHitTesting(false)

            case .text:
                Text(annotation.text.isEmpty ? "Note" : annotation.text)
                    .font(.system(size: max(13, 18 * scaleBase), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(annotation.color.swiftUIColor, in: RoundedRectangle(cornerRadius: 7))
                    .position(x: start.x + 40, y: start.y + 14)
            }
        }
        .overlay {
            if isSelected {
                Rectangle()
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .frame(width: max(20, rect.width + 8), height: max(20, rect.height + 8))
                    .position(x: rect.midX, y: rect.midY)
            }
        }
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

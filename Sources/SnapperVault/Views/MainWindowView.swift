import SwiftUI

struct MainWindowView: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var editorState: EditorState
    @ObservedObject var settings: AppSettings
    let onRegionCapture: () -> Void
    let onScrollCapture: () -> Void
    let onFullScreenCapture: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()

            ZStack(alignment: .bottom) {
                if let item = store.selectedItem {
                    EditorCanvasView(
                        store: store,
                        editorState: editorState,
                        settings: settings,
                        item: item
                    )
                } else {
                    emptyStateView
                }

                if let toast = store.statusToast {
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }

            if editorState.showTray {
                Divider()
                captureTray
            }
        }
        .frame(minWidth: 880, minHeight: 600)
        .onChange(of: store.selectedID) { _, _ in
            editorState.selectedAnnotationID = nil
        }
    }

    private var topToolbar: some View {
        let selectedAnnotation: Annotation? = {
            guard let item = store.selectedItem,
                  let annID = editorState.selectedAnnotationID else { return nil }
            return item.annotations.first(where: { $0.id == annID })
        }()

        return VStack(spacing: 0) {
            // Row 1: Capture actions (left) & Export / App actions (right)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button(action: onRegionCapture) {
                        Label("Region", systemImage: "viewfinder")
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Region Capture (\(settings.combo(for: .regionCapture).displayString))")

                    Button(action: onScrollCapture) {
                        Label("Scroll", systemImage: "arrow.up.and.down.text.horizontal")
                    }
                    .buttonStyle(.bordered)
                    .help("Scroll Capture (\(settings.combo(for: .scrollCapture).displayString))")

                    Button(action: onFullScreenCapture) {
                        Label("Screen", systemImage: "macwindow")
                    }
                    .buttonStyle(.bordered)
                    .help("Full Screen Capture (\(settings.combo(for: .fullScreenCapture).displayString))")
                }

                Spacer(minLength: 12)

                if let item = store.selectedItem {
                    HStack(spacing: 6) {
                        Button {
                            store.undo(item.id)
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .disabled(!store.canUndo(item.id))
                        .keyboardShortcut("z", modifiers: [.command])
                        .help("Undo (⌘Z or ⌃Z)")

                        Button {
                            store.redo(item.id)
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                        }
                        .disabled(!store.canRedo(item.id))
                        .keyboardShortcut("z", modifiers: [.command, .shift])
                        .help("Redo (⌘⇧Z or ⌃⇧Z)")

                        Divider().frame(height: 20)

                        Button {
                            store.copyToClipboard(item)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("c", modifiers: [.command])
                        .help("Copy flattened PNG to clipboard (⌘C)")

                        Button {
                            store.exportImage(item, defaultFormat: settings.defaultExportFormat, quality: settings.exportQuality)
                        } label: {
                            Label("Save As", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                        .keyboardShortcut("s", modifiers: [.command])
                        .help("Export as PNG, JPEG, WebP, or PDF (⌘S)")

                        Label("Drag", systemImage: "arrow.up.forward.square")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
                            )
                            .help("Drag screenshot directly into Slack, Mail, Notes, or Finder")
                            .onDrag {
                                store.dragItemProvider(for: item)
                            }

                        Button {
                            store.revealInFinder(item)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.bordered)
                        .help("Reveal in Finder")
                    }

                    Divider().frame(height: 20)
                }

                HStack(spacing: 8) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(.borderless)
                    .help("Settings (⌘,)")

                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            editorState.showTray.toggle()
                        }
                    } label: {
                        Image(systemName: editorState.showTray ? "rectangle.bottomthird.inset.filled" : "rectangle.bottomthird.inset")
                    }
                    .buttonStyle(.borderless)
                    .help("Toggle Recent Captures Tray")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            // Row 2: Annotation tools, style controls, and active selection actions
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(AnnotationTool.allCases) { tool in
                        Button {
                            editorState.selectedTool = tool
                        } label: {
                            Image(systemName: tool.systemImage)
                                .frame(width: 26, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .tint(editorState.selectedTool == tool ? .accentColor : .secondary)
                        .help("\(tool.rawValue) (\(tool.shortcutHint))")
                    }
                }

                Divider().frame(height: 20)

                if editorState.selectedTool == .blur || selectedAnnotation?.kind == .blur {
                    // Blur / Pixelate style & strength controls
                    Picker("", selection: Binding(
                        get: { selectedAnnotation?.effectiveBlurStyle ?? editorState.blurStyle },
                        set: { newStyle in
                            editorState.blurStyle = newStyle
                            updateSelectedAnnotation { $0.blurStyle = newStyle }
                        }
                    )) {
                        ForEach(BlurStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                    .help("Redaction style: Gaussian Blur or Pixelate")

                    Picker("", selection: Binding(
                        get: { selectedAnnotation?.effectiveBlurIntensity ?? editorState.blurIntensity },
                        set: { newIntensity in
                            editorState.blurIntensity = newIntensity
                            updateSelectedAnnotation { $0.blurIntensity = newIntensity }
                        }
                    )) {
                        Text("Light").tag(12.0)
                        Text("Med").tag(24.0)
                        Text("Strong").tag(42.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 146)
                    .help("Blur / pixelate strength")
                } else {
                    // Color swatches
                    HStack(spacing: 5) {
                        ForEach(CodableColor.presets, id: \.self) { color in
                            let activeColor = selectedAnnotation?.color ?? editorState.selectedColor
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 16, height: 16)
                                .overlay(
                                    Circle()
                                        .stroke(activeColor == color ? Color.accentColor : Color.gray.opacity(0.4), lineWidth: activeColor == color ? 2.5 : 1)
                                )
                                .onTapGesture {
                                    editorState.selectedColor = color
                                    updateSelectedAnnotation { $0.color = color }
                                }
                        }
                    }

                    // Stroke width
                    Picker("", selection: Binding(
                        get: { selectedAnnotation?.lineWidth ?? editorState.lineWidth },
                        set: { newWidth in
                            editorState.lineWidth = newWidth
                            updateSelectedAnnotation { $0.lineWidth = newWidth }
                        }
                    )) {
                        Text("Thin").tag(2.5)
                        Text("Med").tag(4.0)
                        Text("Bold").tag(7.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                }

                Spacer(minLength: 12)

                if let item = store.selectedItem {
                    HStack(spacing: 6) {
                        if let selAnn = selectedAnnotation {
                            if selAnn.kind == .text {
                                Button {
                                    editorState.beginEditingText(selAnn)
                                } label: {
                                    Label("Edit Text", systemImage: "pencil")
                                }
                                .buttonStyle(.bordered)
                                .help("Edit text callout (or double-click in Select mode)")
                            }

                            Button(role: .destructive) {
                                store.updateItem(item.id) { $0.annotations.removeAll { $0.id == selAnn.id } }
                                editorState.selectedAnnotationID = nil
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                            .help("Delete selected annotation (⌫)")
                        }

                        if item.cropRect != nil {
                            Button("Reset Crop") {
                                store.resetCrop(item.id)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }

    private var captureTray: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("Recent Captures (\(store.filteredItems.count))", systemImage: "photo.on.rectangle.angled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                TextField("Search captures…", text: $store.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 220)

                Spacer()

                Button {
                    store.openLibraryFolder()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                        .font(.system(size: 11))
                }
                .buttonStyle(.link)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 4)

            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(spacing: 10) {
                    ForEach(store.filteredItems) { item in
                        CaptureThumbnailCard(
                            store: store,
                            item: item,
                            isSelected: store.selectedItem?.id == item.id
                        )
                        .onTapGesture {
                            store.selectedID = item.id
                        }
                        .onDrag {
                            store.dragItemProvider(for: item)
                        }
                        .contextMenu {
                            Button("Copy Image") { store.copyToClipboard(item) }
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
                            Button("Reveal in Finder") { store.revealInFinder(item) }
                            Divider()
                            Button("Delete", role: .destructive) { store.delete(item) }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .frame(height: 122)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("No Screenshots Yet")
                .font(.title2.bold())
            Text("Press \(settings.combo(for: .regionCapture).displayString) for Region Capture, \(settings.combo(for: .scrollCapture).displayString) for Scroll Capture, or \(settings.combo(for: .fullScreenCapture).displayString) for Full Screen.\nAll captures auto-save to ~/Pictures/SnapperVault.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Region Capture", action: onRegionCapture)
                    .buttonStyle(.borderedProminent)
                Button("Scroll Capture", action: onScrollCapture)
                    .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func updateSelectedAnnotation(_ mutate: (inout Annotation) -> Void) {
        guard let item = store.selectedItem,
              let annID = editorState.selectedAnnotationID else { return }
        store.updateItem(item.id) { capture in
            if let idx = capture.annotations.firstIndex(where: { $0.id == annID }) {
                mutate(&capture.annotations[idx])
            }
        }
    }
}

private struct CaptureThumbnailCard: View {
    @ObservedObject var store: LibraryStore
    let item: CaptureItem
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                if let nsImage = store.renderedNSImage(for: item) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 140, height: 82)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.15))
                        .frame(width: 140, height: 82)
                }

                if item.hasEdits {
                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2.5 : 1)
            )

            Text(item.title)
                .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 140, alignment: .leading)
        }
    }
}

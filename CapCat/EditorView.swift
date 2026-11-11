import SwiftUI
import UniformTypeIdentifiers

/// Opens each capture in its own editor window.
enum EditorWindowManager {
    private static var windows: [NSWindow] = []

    static func open(image: CGImage, scale: CGFloat) {
        let model = EditorModel(image: image, pixelScale: scale)
        let visible = (NSScreen.main ?? NSScreen.underMouse).visibleFrame
        let imagePoints = CGSize(width: CGFloat(image.width) / model.pixelScale,
                                 height: CGFloat(image.height) / model.pixelScale)
        let size = NSSize(
            width: min(max(imagePoints.width + 96, 920), visible.width * 0.9),
            height: min(max(imagePoints.height + 190, 600), visible.height * 0.9)
        )

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "TesterCap Editor"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty unified toolbar makes the title bar tall enough to line up with our top bar.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: 520)

        let hosting = NSHostingController(rootView: EditorView(model: model) { [weak window] in
            window?.close()
        })
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()

        windows.append(window)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated {
                windows.removeAll { $0 === window }
            }
        }

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        if AppSettings.shared.autoRedactEnabled {
            Task {
                let count = await model.autoRedact()
                if count > 0 {
                    Toast.show("เบลอข้อมูลสำคัญอัตโนมัติ \(count) จุด • ⌘Z เพื่อยกเลิก", symbol: "eye.slash.fill", tint: .orange)
                }
            }
        }
    }
}

struct EditorView: View {
    @Bindable var model: EditorModel
    let onClose: () -> Void

    @FocusState private var textFieldFocused: Bool

    private static let swatches: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack(alignment: .top) {
                canvasArea
                toolPalette
                    .padding(.top, 12)
            }
            bottomBar
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
        .background { hiddenShortcuts }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("แก้ไขภาพ")
                    .font(.headline)
                Text("\(model.image.width) × \(model.image.height) px")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 84)

            Spacer()

            ControlGroup {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("ย้อนกลับ (⌘Z)")
                    .disabled(model.undoStack.isEmpty)
                    .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut("z", modifiers: .command))
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .help("ทำซ้ำ (⇧⌘Z)")
                    .disabled(model.redoStack.isEmpty)
                    .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut("z", modifiers: [.command, .shift]))
            }
            .fixedSize()

            Button { model.clearAll() } label: { Image(systemName: "trash") }
                .help("ล้างทั้งหมด")
                .disabled(model.annotations.isEmpty)

            Divider().frame(height: 22)

            if model.isAnalyzing {
                ProgressView().controlSize(.small)
            }

            Button(action: copyText) {
                Label("Copy Text", systemImage: "text.viewfinder")
            }
            .help("คัดลอกข้อความทั้งหมดในภาพ (OCR) (⌥⌘C)")
            .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut("c", modifiers: [.command, .option]))
            .disabled(model.isAnalyzing)

            Button(action: autoBlur) {
                Image(systemName: "eye.slash")
            }
            .help("เบลอข้อมูลสำคัญอัตโนมัติ (ตั้งค่าประเภทได้ใน Settings › ความเป็นส่วนตัว)")
            .disabled(model.isAnalyzing)

            dragOutHandle

            Divider().frame(height: 22)

            Button(action: saveAs) {
                Image(systemName: "square.and.arrow.down.on.square")
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .help("บันทึกเป็น… (⇧⌘S)")

            Button(action: save) {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.glass)
            .keyboardShortcut("s", modifiers: .command)
            .help("บันทึกลงโฟลเดอร์ (⌘S)")

            Button(action: copy) {
                Label("Copy", systemImage: "doc.on.doc.fill")
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut("c", modifiers: .command))
            .help("คัดลอกภาพ (⌘C)")
        }
        .controlSize(.large)
        .padding(.trailing, 14)
        .frame(height: 52)
    }

    /// Drag the finished image straight into Jira, Slack, Mail, etc.
    private var dragOutHandle: some View {
        Image(systemName: "hand.point.up.left.and.text")
            .font(.system(size: 14, weight: .medium))
            .frame(width: 30, height: 28)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            .help("ลากภาพไปวางในแอปอื่นได้เลย")
            .onDrag {
                let url = FileManager.default.temporaryDirectory.appending(path: "TesterCap-\(UUID().uuidString.prefix(6)).png")
                let rep = NSBitmapImageRep(cgImage: model.renderImage())
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: url)
                }
                return NSItemProvider(contentsOf: url) ?? NSItemProvider()
            }
    }

    // MARK: - Tool palette

    private var toolPalette: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(AnnotationTool.allCases) { tool in
                    toolButton(tool)
                }
            }

            Divider().frame(height: 22)

            HStack(spacing: 5) {
                ForEach(Self.swatches, id: \.self) { swatch($0) }
                ColorPicker("", selection: Binding(get: { model.color }, set: { model.setColor($0) }), supportsOpacity: false)
                    .labelsHidden()
                    .help("เลือกสีอื่น")
            }

            Divider().frame(height: 22)

            HStack(spacing: 2) {
                ForEach(StrokeSize.allCases) { sizeButton($0) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect()
    }

    private func toolButton(_ tool: AnnotationTool) -> some View {
        let isSelected = model.tool == tool
        return Button { model.selectTool(tool) } label: {
            Image(systemName: tool.symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 30)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.gradient)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(tool.shortcut.uppercased()))")
        .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut(KeyEquivalent(tool.shortcut), modifiers: []))
        .animation(.snappy(duration: 0.15), value: isSelected)
    }

    private func swatch(_ color: Color) -> some View {
        let isSelected = model.color == color
        return Button { model.setColor(color) } label: {
            Circle()
                .fill(color)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.black.opacity(0.2), lineWidth: 0.5))
                .padding(2.5)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: isSelected ? 2 : 0))
        }
        .buttonStyle(.plain)
    }

    private func sizeButton(_ size: StrokeSize) -> some View {
        let isSelected = model.size == size
        return Button { model.setSize(size) } label: {
            Circle()
                .fill(isSelected ? Color.white : Color.primary)
                .frame(width: size.indicatorSize, height: size.indicatorSize)
                .frame(width: 28, height: 30)
                .background {
                    if isSelected { RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.gradient) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("ขนาดเส้น")
    }

    // MARK: - Canvas

    private var canvasArea: some View {
        GeometryReader { geometry in
            let pixelSize = model.pixelSize
            let available = CGSize(width: geometry.size.width - 48, height: geometry.size.height - 96)
            // Show at native (point) size when it fits, otherwise scale down to fit.
            let scale = max(0.01, min(1 / model.pixelScale,
                                      available.width / pixelSize.width,
                                      available.height / pixelSize.height))
            let displaySize = CGSize(width: pixelSize.width * scale, height: pixelSize.height * scale)

            // Read observable state here so the Canvas redraws on change.
            let annotations = model.annotations
            let draft = model.draft
            let selected = model.selectedAnnotation
            let hiddenID = model.textDraft?.editingID
            let pixelated = model.pixelatedImage

            ZStack(alignment: .topLeading) {
                model.baseImage
                    .resizable()
                    .interpolation(.high)
                    .frame(width: displaySize.width, height: displaySize.height)

                Canvas { context, _ in
                    context.scaleBy(x: scale, y: scale)
                    AnnotationRenderer.draw(annotations, in: context, imageSize: pixelSize,
                                            pixelated: pixelated, hiding: hiddenID)
                    if let draft {
                        AnnotationRenderer.draw(draft, in: context, imageSize: pixelSize, pixelated: pixelated)
                    }
                    if let selected {
                        let outline = selected.bounds.insetBy(dx: -8 / scale, dy: -8 / scale)
                        context.stroke(Path(roundedRect: outline, cornerRadius: 4 / scale),
                                       with: .color(.accentColor),
                                       style: StrokeStyle(lineWidth: 1.5 / scale, dash: [5 / scale, 4 / scale]))
                    }
                }
                .frame(width: displaySize.width, height: displaySize.height)
                .allowsHitTesting(false)

                if let textDraft = model.textDraft {
                    textEditor(textDraft, scale: scale)
                }
            }
            .frame(width: displaySize.width, height: displaySize.height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.28), radius: 20, y: 8)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        model.dragChanged(start: value.startLocation / scale, location: value.location / scale)
                    }
                    .onEnded { value in
                        model.dragEnded(start: value.startLocation / scale, location: value.location / scale)
                    }
            )
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    (model.tool == .select ? NSCursor.openHand : model.tool == .text ? NSCursor.iBeam : NSCursor.crosshair).set()
                case .ended:
                    NSCursor.arrow.set()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 48)
        }
    }

    private func textEditor(_ draft: TextDraft, scale: CGFloat) -> some View {
        TextField("พิมพ์ข้อความ…", text: Binding(
            get: { model.textDraft?.text ?? "" },
            set: { model.textDraft?.text = $0 }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: max(10, draft.fontSize * scale), weight: .bold))
        .foregroundStyle(draft.color)
        .frame(minWidth: 180)
        .fixedSize()
        .padding(4)
        .background {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
        }
        .offset(x: draft.origin.x * scale - 5, y: draft.origin.y * scale - 5)
        .focused($textFieldFocused)
        .onSubmit { model.commitText() }
        .onExitCommand { model.commitText() }
        .onAppear { textFieldFocused = true }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Image(systemName: model.tool.symbol)
            Text(model.tool.hint)
            Spacer()
            Text("⌘C Copy  •  ⌘S Save  •  ⌘Z Undo  •  คีย์ลัดเครื่องมือ: V A R O L P H T N B")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
    }

    /// Invisible buttons that provide editor-only keyboard shortcuts.
    private var hiddenShortcuts: some View {
        ZStack {
            Button("ลบ") { model.deleteSelected() }
                .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut(.delete, modifiers: []))
            Button("ยกเลิกการเลือก") { model.selectedID = nil }
                .keyboardShortcut(model.isEditingText ? nil : KeyboardShortcut(.escape, modifiers: []))
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: - OCR actions

    private func copyText() {
        Task {
            let text = await model.recognizedText()
            guard !text.isEmpty else {
                Toast.show("ไม่พบข้อความในภาพ", symbol: "text.magnifyingglass", tint: .orange)
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            Toast.show("คัดลอกข้อความแล้ว (\(text.components(separatedBy: "\n").count) บรรทัด)", symbol: "text.viewfinder", tint: .green)
        }
    }

    private func autoBlur() {
        Task {
            let count = await model.autoRedact()
            if count > 0 {
                Toast.show("เบลอข้อมูลสำคัญ \(count) จุด", symbol: "eye.slash.fill", tint: .orange)
            } else {
                Toast.show("ไม่พบข้อมูลสำคัญเพิ่มเติม", symbol: "checkmark.shield.fill", tint: .green)
            }
        }
    }

    // MARK: - Export actions

    private func copy() {
        AppModel.shared.copy(model.renderImage(), scale: model.pixelScale)
        Toast.show("คัดลอกแล้ว — วางใน Jira / Slack ได้เลย", symbol: "doc.on.clipboard.fill")
        if AppSettings.shared.closeEditorAfterExport { onClose() }
    }

    private func save() {
        guard AppModel.shared.save(model.renderImage()) != nil else { return }
        Toast.show("บันทึกภาพแล้ว", symbol: "square.and.arrow.down.fill")
        if AppSettings.shared.closeEditorAfterExport { onClose() }
    }

    private func saveAs() {
        let panel = NSSavePanel()
        let format = AppSettings.shared.imageFormat
        panel.allowedContentTypes = [format == .png ? .png : .jpeg]
        panel.nameFieldStringValue = "Screenshot.\(format.fileExtension)"
        panel.directoryURL = AppSettings.shared.saveFolderURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if AppModel.shared.save(model.renderImage(), to: url) != nil {
            Toast.show("บันทึกภาพแล้ว", symbol: "square.and.arrow.down.fill")
        }
    }
}

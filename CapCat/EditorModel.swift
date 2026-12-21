import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// Inline text being typed onto the image.
struct TextDraft {
    var origin: CGPoint
    var text = ""
    var color: Color
    var fontSize: CGFloat
    /// Set when editing an existing text annotation.
    var editingID: UUID?
}

@Observable
final class EditorModel {
    let image: CGImage
    let pixelScale: CGFloat
    @ObservationIgnored let baseImage: Image
    @ObservationIgnored let pixelatedImage: Image?

    var annotations: [Annotation] = []
    var draft: Annotation?
    var textDraft: TextDraft?
    var tool: AnnotationTool = .arrow
    var color: Color = .red
    var size: StrokeSize = .medium
    var selectedID: UUID?
    /// Area being dragged with the OCR tool (image pixels). Never part of the exported image.
    private(set) var ocrSelection: CGRect?
    private(set) var isAnalyzing = false
    private(set) var undoStack: [[Annotation]] = []
    private(set) var redoStack: [[Annotation]] = []

    @ObservationIgnored private var gestureActive = false
    @ObservationIgnored private var moveOrigin: CGPoint?
    @ObservationIgnored private var didRecordMoveUndo = false

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    var isEditingText: Bool { textDraft != nil }
    var selectedAnnotation: Annotation? { annotations.first { $0.id == selectedID } }
    var nextStepNumber: Int { (annotations.filter { $0.tool == .step }.map(\.number).max() ?? 0) + 1 }

    init(image: CGImage, pixelScale: CGFloat) {
        self.image = image
        self.pixelScale = max(1, pixelScale)
        baseImage = Image(decorative: image, scale: 1)
        pixelatedImage = Self.makePixelated(image, blockSize: 9 * max(1, pixelScale)).map { Image(decorative: $0, scale: 1) }
    }

    // MARK: - Tool & style

    func selectTool(_ newTool: AnnotationTool) {
        commitText()
        tool = newTool
        ocrSelection = nil
        if newTool != .select { selectedID = nil }
    }

    /// Changing style also restyles the selected annotation.
    func setColor(_ newColor: Color) {
        color = newColor
        updateSelected { $0.color = newColor }
        if textDraft != nil { textDraft?.color = newColor }
    }

    func setSize(_ newSize: StrokeSize) {
        size = newSize
        updateSelected { annotation in
            annotation.lineWidth = newSize.lineWidth * pixelScale
            annotation.fontSize = (annotation.tool == .step ? newSize.stepRadius : newSize.fontSize) * pixelScale
        }
        if textDraft != nil { textDraft?.fontSize = newSize.fontSize * pixelScale }
    }

    private func updateSelected(_ change: (inout Annotation) -> Void) {
        guard let id = selectedID, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        change(&annotations[index])
    }

    // MARK: - Gestures (image pixel coordinates)

    func dragChanged(start: CGPoint, location: CGPoint) {
        if !gestureActive {
            gestureActive = true
            if textDraft != nil && tool != .text { commitText() }
        }

        switch tool {
        case .select:
            if moveOrigin == nil {
                moveOrigin = start
                didRecordMoveUndo = false
                selectedID = annotations.last { $0.hitTest(start) }?.id
            }
            guard let id = selectedID,
                  let index = annotations.firstIndex(where: { $0.id == id }),
                  let origin = moveOrigin else { return }
            let delta = CGSize(width: location.x - origin.x, height: location.y - origin.y)
            guard delta != .zero else { return }
            if !didRecordMoveUndo {
                pushUndo()
                didRecordMoveUndo = true
            }
            annotations[index].offset(by: delta)
            moveOrigin = location

        case .text, .step:
            break

        case .ocr:
            guard !isAnalyzing else { return }
            let imageBounds = CGRect(origin: .zero, size: pixelSize)
            ocrSelection = CGRect(x: min(start.x, location.x), y: min(start.y, location.y),
                                  width: abs(location.x - start.x), height: abs(location.y - start.y))
                .intersection(imageBounds)

        case .pen:
            if draft == nil {
                draft = makeAnnotation(at: start)
                draft?.points = [start]
            }
            draft?.points.append(location)
            draft?.end = location

        default:
            if draft == nil { draft = makeAnnotation(at: start) }
            draft?.end = constrained(location, from: start)
        }
    }

    func dragEnded(start: CGPoint, location: CGPoint) {
        gestureActive = false
        moveOrigin = nil

        switch tool {
        case .select:
            break

        case .text:
            beginText(at: location)

        case .ocr:
            guard !isAnalyzing, let rect = ocrSelection, rect.width >= 6, rect.height >= 6 else {
                if !isAnalyzing { ocrSelection = nil }
                return
            }
            Task { await copyText(in: rect) }

        case .step:
            pushUndo()
            var step = makeAnnotation(at: location)
            step.number = nextStepNumber
            annotations.append(step)

        default:
            guard let finished = draft else { return }
            draft = nil
            if finished.tool == .pen {
                guard finished.points.count > 2 else { return }
            } else if hypot(finished.end.x - finished.start.x, finished.end.y - finished.start.y) < 4 {
                return
            }
            pushUndo()
            annotations.append(finished)
        }
    }

    /// Holding Shift draws perfect circles/squares and snaps lines to 45°.
    private func constrained(_ location: CGPoint, from start: CGPoint) -> CGPoint {
        guard NSEvent.modifierFlags.contains(.shift) else { return location }
        let dx = location.x - start.x, dy = location.y - start.y
        switch tool {
        case .rectangle, .ellipse, .highlighter, .pixelate:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
        case .line, .arrow:
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        default:
            return location
        }
    }

    private func makeAnnotation(at point: CGPoint) -> Annotation {
        Annotation(
            tool: tool,
            start: point,
            end: point,
            color: color,
            lineWidth: size.lineWidth * pixelScale,
            fontSize: (tool == .step ? size.stepRadius : size.fontSize) * pixelScale
        )
    }

    // MARK: - Text

    private func beginText(at point: CGPoint) {
        commitText()
        if let existing = annotations.last(where: { $0.tool == .text && $0.hitTest(point) }) {
            textDraft = TextDraft(origin: existing.start, text: existing.text, color: existing.color,
                                  fontSize: existing.fontSize, editingID: existing.id)
        } else {
            textDraft = TextDraft(origin: point, color: color, fontSize: size.fontSize * pixelScale)
        }
    }

    func commitText() {
        guard let draft = textDraft else { return }
        textDraft = nil
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let id = draft.editingID, let index = annotations.firstIndex(where: { $0.id == id }) {
            pushUndo()
            if text.isEmpty {
                annotations.remove(at: index)
            } else {
                annotations[index].text = text
                annotations[index].color = draft.color
                annotations[index].fontSize = draft.fontSize
            }
        } else if !text.isEmpty {
            pushUndo()
            annotations.append(Annotation(tool: .text, start: draft.origin, end: draft.origin, color: draft.color,
                                          lineWidth: size.lineWidth * pixelScale, fontSize: draft.fontSize, text: text))
        }
    }

    // MARK: - History

    private func pushUndo() {
        undoStack.append(annotations)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo() {
        commitText()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
        selectedID = nil
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        selectedID = nil
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        pushUndo()
        annotations.removeAll { $0.id == id }
        selectedID = nil
    }

    func clearAll() {
        commitText()
        guard !annotations.isEmpty else { return }
        pushUndo()
        annotations.removeAll()
        selectedID = nil
    }

    // MARK: - OCR & auto-blur

    /// Pixelates sensitive text using the categories from Settings. Returns how many areas were added.
    /// All blurs are added as one undo step, and each can be moved or deleted like any annotation.
    @discardableResult
    func autoRedact() async -> Int {
        let settings = AppSettings.shared
        isAnalyzing = true
        defer { isAnalyzing = false }
        let rects = await Redactor.sensitiveRects(in: image, categories: settings.redactionCategories,
                                                  keywords: settings.redactionKeywordList)
        let existing = annotations.filter { $0.tool == .pixelate }.map(\.rect)
        let newRects = rects.filter { rect in !existing.contains { $0.contains(rect) } }
        guard !newRects.isEmpty else { return 0 }
        pushUndo()
        for rect in newRects {
            annotations.append(Annotation(
                tool: .pixelate,
                start: rect.origin,
                end: CGPoint(x: rect.maxX, y: rect.maxY),
                color: color,
                lineWidth: size.lineWidth * pixelScale,
                fontSize: size.fontSize * pixelScale
            ))
        }
        return newRects.count
    }

    /// Recognizes text inside `rect` (image pixels) and puts it on the clipboard.
    private func copyText(in rect: CGRect) async {
        isAnalyzing = true
        defer {
            isAnalyzing = false
            ocrSelection = nil
        }
        guard let crop = image.cropping(to: rect.integral),
              let lines = try? await TextRecognizer.recognize(crop) else { return }
        let text = TextRecognizer.plainText(from: lines)
        guard !text.isEmpty else {
            Toast.show(L("ไม่พบข้อความในพื้นที่ที่เลือก", "No text found in the selection"), symbol: "text.magnifyingglass", tint: .orange)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let preview = text.replacingOccurrences(of: "\n", with: " ").prefix(60)
        Toast.show(L("คัดลอกข้อความแล้ว: \(preview)", "Copied text: \(preview)"), symbol: "text.viewfinder", tint: .green)
    }

    // MARK: - Export

    /// Flattens the image and annotations into a single full-resolution image.
    func renderImage() -> CGImage {
        commitText()
        guard !annotations.isEmpty else { return image }
        let size = pixelSize
        let base = baseImage
        let pixelated = pixelatedImage
        let items = annotations
        let content = Canvas { context, _ in
            context.draw(base, in: CGRect(origin: .zero, size: size))
            AnnotationRenderer.draw(items, in: context, imageSize: size, pixelated: pixelated)
        }
        .frame(width: size.width, height: size.height)

        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        return renderer.cgImage ?? image
    }

    private static func makePixelated(_ image: CGImage, blockSize: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.pixellate()
        filter.inputImage = input.clampedToExtent()
        filter.scale = Float(blockSize)
        filter.center = .zero
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }
}

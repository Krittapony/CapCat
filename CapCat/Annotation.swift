import SwiftUI

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select, arrow, rectangle, ellipse, line, pen, highlighter, text, step, pixelate, ocr

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .pen: "scribble"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .step: "1.circle"
        case .pixelate: "checkerboard.rectangle"
        case .ocr: "text.viewfinder"
        }
    }

    var title: String {
        switch self {
        case .select: L("เลือก / ย้าย", "Select / Move")
        case .arrow: L("ลูกศร", "Arrow")
        case .rectangle: L("สี่เหลี่ยม", "Rectangle")
        case .ellipse: L("วงกลม", "Ellipse")
        case .line: L("เส้นตรง", "Line")
        case .pen: L("ปากกา", "Pen")
        case .highlighter: L("ไฮไลต์", "Highlight")
        case .text: L("ข้อความ", "Text")
        case .step: L("ลำดับขั้นตอน", "Step number")
        case .pixelate: L("เบลอข้อมูลสำคัญ", "Blur sensitive data")
        case .ocr: L("คัดลอกข้อความ", "Copy text")
        }
    }

    /// Single-key shortcut, active whenever no text is being typed.
    var shortcut: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .line: "l"
        case .pen: "p"
        case .highlighter: "h"
        case .text: "t"
        case .step: "n"
        case .pixelate: "b"
        case .ocr: "e"
        }
    }

    var hint: String {
        switch self {
        case .select: L("ลากเพื่อย้าย  กด Delete เพื่อลบ", "Drag to move, Delete to remove")
        case .arrow, .line: L("Shift = ล็อกมุม 45°", "Shift = snap to 45°")
        case .rectangle, .ellipse: L("Shift = วงกลม / สี่เหลี่ยมจัตุรัส", "Shift = perfect circle / square")
        case .pen: ""
        case .highlighter: ""
        case .text: L("คลิกเพื่อพิมพ์  กด ↩ ยืนยัน", "Click to type, ↩ to confirm")
        case .step: L("คลิกเพื่อวางหมายเลข", "Click to place a number")
        case .pixelate: ""
        case .ocr: L("ลากคลุมข้อความเพื่อคัดลอก", "Drag over text to copy it")
        }
    }
}

enum StrokeSize: Int, CaseIterable, Identifiable {
    case small, medium, large

    var id: Int { rawValue }

    /// Values in points; multiplied by the image's pixel scale when drawn.
    var lineWidth: CGFloat { [2.5, 4, 7][rawValue] }
    var fontSize: CGFloat { [14, 20, 30][rawValue] }
    var stepRadius: CGFloat { [11, 15, 21][rawValue] }
    var indicatorSize: CGFloat { [5, 9, 13][rawValue] }
}

/// One drawn shape. All coordinates are in image pixels.
struct Annotation: Identifiable {
    var id = UUID()
    var tool: AnnotationTool
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var color: Color
    var lineWidth: CGFloat
    /// Font size for text; circle radius for steps.
    var fontSize: CGFloat
    var text = ""
    var number = 0

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    var bounds: CGRect {
        switch tool {
        case .pen:
            let xs = points.map(\.x), ys = points.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return rect }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case .text:
            let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            let size = (text as NSString).size(withAttributes: [.font: font])
            return CGRect(origin: start, size: size)
        case .step:
            return CGRect(x: start.x - fontSize, y: start.y - fontSize, width: fontSize * 2, height: fontSize * 2)
        default:
            return rect
        }
    }

    func hitTest(_ point: CGPoint) -> Bool {
        let tolerance = max(lineWidth, 6) + 8
        switch tool {
        case .line, .arrow:
            return Self.distance(from: point, toSegment: start, end) <= tolerance
        case .pen:
            return zip(points, points.dropFirst()).contains { Self.distance(from: point, toSegment: $0, $1) <= tolerance }
        default:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    mutating func offset(by delta: CGSize) {
        start.x += delta.width
        start.y += delta.height
        end.x += delta.width
        end.y += delta.height
        points = points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// Draws annotations into a GraphicsContext. Shared by the live editor and the final export.
enum AnnotationRenderer {
    static func draw(_ annotations: [Annotation], in context: GraphicsContext, imageSize: CGSize,
                     pixelated: Image?, hiding hiddenID: UUID? = nil) {
        for annotation in annotations where annotation.id != hiddenID {
            draw(annotation, in: context, imageSize: imageSize, pixelated: pixelated)
        }
    }

    static func draw(_ a: Annotation, in context: GraphicsContext, imageSize: CGSize, pixelated: Image?) {
        let shading = GraphicsContext.Shading.color(a.color)
        let stroke = StrokeStyle(lineWidth: a.lineWidth, lineCap: .round, lineJoin: .round)

        switch a.tool {
        case .select, .ocr:
            break

        case .rectangle:
            context.stroke(Path(roundedRect: a.rect, cornerRadius: a.lineWidth), with: shading, style: stroke)

        case .ellipse:
            context.stroke(Path(ellipseIn: a.rect), with: shading, style: stroke)

        case .line:
            var path = Path()
            path.move(to: a.start)
            path.addLine(to: a.end)
            context.stroke(path, with: shading, style: stroke)

        case .arrow:
            drawArrow(a, in: context)

        case .pen:
            guard let first = a.points.first else { return }
            var path = Path()
            path.move(to: first)
            for point in a.points.dropFirst() { path.addLine(to: point) }
            context.stroke(path, with: shading, style: stroke)

        case .highlighter:
            var layer = context
            layer.blendMode = .multiply
            layer.fill(Path(roundedRect: a.rect, cornerRadius: 3), with: .color(a.color.opacity(0.4)))

        case .pixelate:
            guard let pixelated else { return }
            var layer = context
            layer.clip(to: Path(a.rect))
            layer.draw(pixelated, in: CGRect(origin: .zero, size: imageSize))

        case .text:
            var layer = context
            layer.addFilter(.shadow(color: .black.opacity(0.45), radius: a.fontSize * 0.1, x: 0, y: a.fontSize * 0.04))
            layer.draw(
                Text(a.text).font(.system(size: a.fontSize, weight: .bold)).foregroundStyle(a.color),
                at: a.start,
                anchor: .topLeading
            )

        case .step:
            let radius = a.fontSize
            let circle = CGRect(x: a.start.x - radius, y: a.start.y - radius, width: radius * 2, height: radius * 2)
            var layer = context
            layer.addFilter(.shadow(color: .black.opacity(0.35), radius: radius * 0.25, x: 0, y: radius * 0.08))
            layer.fill(Path(ellipseIn: circle), with: shading)
            context.stroke(Path(ellipseIn: circle.insetBy(dx: radius * 0.07, dy: radius * 0.07)),
                           with: .color(.white), lineWidth: radius * 0.13)
            context.draw(
                Text("\(a.number)").font(.system(size: radius * 1.1, weight: .heavy, design: .rounded)).foregroundStyle(.white),
                at: a.start,
                anchor: .center
            )
        }
    }

    private static func drawArrow(_ a: Annotation, in context: GraphicsContext) {
        let dx = a.end.x - a.start.x, dy = a.end.y - a.start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length, uy = dy / length
        let headLength = min(length, max(a.lineWidth * 4.5, 14))
        let halfWidth = headLength * 0.55
        let base = CGPoint(x: a.end.x - ux * headLength, y: a.end.y - uy * headLength)

        var shaft = Path()
        shaft.move(to: a.start)
        shaft.addLine(to: CGPoint(x: base.x + ux * headLength * 0.3, y: base.y + uy * headLength * 0.3))
        context.stroke(shaft, with: .color(a.color), style: StrokeStyle(lineWidth: a.lineWidth, lineCap: .round))

        var head = Path()
        head.move(to: a.end)
        head.addLine(to: CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth))
        head.addLine(to: CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth))
        head.closeSubpath()
        context.fill(head, with: .color(a.color))
        context.stroke(head, with: .color(a.color), style: StrokeStyle(lineWidth: a.lineWidth * 0.5, lineJoin: .round))
    }
}

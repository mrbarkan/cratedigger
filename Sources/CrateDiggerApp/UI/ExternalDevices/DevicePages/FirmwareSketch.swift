import SwiftUI

/// The menus of a firmware in a few strokes, on a screen of 320 by 240. No
/// project's own artwork is used.
struct FirmwareSketch: View {
    @Environment(\.carbon) private var theme
    /// `FirmwareGuide.Entry.id`.
    let id: String
    let width: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(4, width * 0.045), style: .continuous)
        Canvas { context, size in
            let pen = SketchPen(context: context, scale: size.width / 320)
            switch id {
            case "podbox": podBox(pen)
            case "rockpod": rockPod(pen)
            case "rockwheel": rockWheel(pen)
            default: rockbox(pen)
            }
        }
        .frame(width: width, height: width * 0.75)
        .background(theme.oledSurface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.7), lineWidth: max(1.5, width * 0.014)))
        .accessibilityHidden(true)
    }

    /// Rows with covers and round artist photos.
    private func podBox(_ pen: SketchPen) {
        pen.box(18, 18, 90, 12, oledFGo(0.75))
        pen.box(262, 18, 40, 10, oledFGo(0.3))
        let covers = [theme.orange, theme.sun, theme.indigo, theme.cyan]
        for (row, cover) in covers.enumerated() {
            let y = 46 + CGFloat(row) * 46
            if row == 1 { pen.box(8, y - 4, 304, 46, theme.orange.opacity(0.32), corner: 6) }
            pen.box(18, y, 38, 38, cover, corner: row == 2 ? 19 : 5)
            pen.box(70, y + 6, [150, 120, 170, 110][row], 11, oledFGo(0.9))
            pen.box(70, y + 23, [90, 100, 70, 84][row], 8, oledFGo(0.4))
        }
    }

    /// Covers that lean to both sides of the one in front.
    private func rockPod(_ pen: SketchPen) {
        pen.leaning(8, 44, -14, theme.indigo.opacity(0.7))
        pen.leaning(56, 44, -14, theme.cyan.opacity(0.85))
        pen.leaning(268, 44, 14, theme.red.opacity(0.7))
        pen.leaning(220, 44, 14, theme.sun.opacity(0.85))
        pen.box(105, 50, 110, 126, theme.orange, corner: 3)
        pen.box(121, 70, 78, 78, theme.sun.opacity(0.9), corner: 39)
        pen.box(100, 192, 120, 12, oledFGo(0.9))
        pen.box(125, 212, 70, 8, oledFGo(0.4))
    }

    /// A white menu on the left, a cover on the right.
    private func rockWheel(_ pen: SketchPen) {
        pen.box(0, 0, 320, 240, Color(white: 0.93), corner: 0)
        pen.box(0, 0, 320, 26, Color(white: 0.80), corner: 0)
        pen.box(118, 8, 84, 10, Color(white: 0.3))
        for (row, width) in [70, 92, 60, 84, 66, 78, 100].enumerated() {
            let y = 26 + CGFloat(row) * 30.6, isChosen = row == 2
            if isChosen { pen.box(0, y, 166, 30.6, theme.indigo, corner: 0) }
            pen.box(12, y + 10, CGFloat(width), 11, isChosen ? .white : Color(white: 0.28))
            pen.chevron(148, y + 9, isChosen ? .white : Color(white: 0.5))
        }
        pen.box(166, 26, 154, 214, theme.cyan, corner: 0)
        pen.box(196, 84, 96, 96, theme.sun, corner: 48)
        pen.box(232, 120, 24, 24, theme.cyan, corner: 12)
    }

    /// Plain lines with small symbols.
    private func rockbox(_ pen: SketchPen) {
        pen.box(0, 0, 320, 240, Color(red: 0.70, green: 0.79, blue: 0.86), corner: 0)
        pen.box(0, 0, 320, 24, Color(white: 0.15).opacity(0.25), corner: 0)
        pen.box(8, 7, 40, 10, Color(white: 0.12))
        for (row, width) in [62, 84, 110, 74, 96, 56, 120, 70].enumerated() {
            let y = 28 + CGFloat(row) * 26, isChosen = row == 0
            if isChosen { pen.box(0, y, 320, 26, Color(white: 0.12), corner: 0) }
            pen.box(12, y + 7, 13, 13, isChosen ? .white : Color(white: 0.3), corner: 2)
            pen.box(36, y + 8, CGFloat(width), 11, isChosen ? .white : Color(white: 0.16), corner: 1)
        }
    }
}

private struct SketchPen {
    let context: GraphicsContext
    let scale: CGFloat

    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color, corner: CGFloat = 4) {
        let place = CGRect(x: x * scale, y: y * scale, width: width * scale, height: height * scale)
        context.fill(Path(roundedRect: place, cornerRadius: corner * scale), with: .color(color))
    }

    /// A cover seen from the side; `lean` is how much shorter one edge is.
    func leaning(_ x: CGFloat, _ width: CGFloat, _ lean: CGFloat, _ color: Color) {
        let left = max(lean, 0), right = max(-lean, 0)
        var path = Path()
        path.addLines([CGPoint(x: x, y: 62 + left), CGPoint(x: x + width, y: 62 + right),
                       CGPoint(x: x + width, y: 164 - right), CGPoint(x: x, y: 164 - left)])
        path.closeSubpath()
        context.fill(path.applying(CGAffineTransform(scaleX: scale, y: scale)), with: .color(color))
    }

    func chevron(_ x: CGFloat, _ y: CGFloat, _ color: Color) {
        var path = Path()
        path.addLines([CGPoint(x: x, y: y), CGPoint(x: x + 6, y: y + 6), CGPoint(x: x, y: y + 12)])
        context.stroke(path.applying(CGAffineTransform(scaleX: scale, y: scale)), with: .color(color), lineWidth: 2.5 * scale)
    }
}

/// A sketch large enough to be taken for a photo.
struct FirmwareSketchPicture: View {
    let id: String
    let width: CGFloat

    var body: some View {
        VStack(spacing: 5) {
            FirmwareSketch(id: id, width: width)
            DeviceNote("A sketch, not a photo", size: 11)
        }
    }
}

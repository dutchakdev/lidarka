import CoreGraphics
import Foundation
import MeshCore
import UIKit

/// A plan with everything its picture needs; the texts are ready in the person's language and units.
struct PlanDrawing: Sendable {
    var plan: ModelPlan
    /// The model's picture under the lines.
    var showsPicture: Bool
    /// nil while the model's size is unknown: no dimension lines.
    var dimensions: Dimensions?
    /// «13,0 м²», in the middle of the room.
    var area: String?

    struct Dimensions: Equatable, Sendable {
        var width: String
        var height: String
    }

    /// The title block of the PDF.
    struct Title: Equatable, Sendable {
        var name: String
        /// «Вид зверху · розріз на висоті 1,20 м».
        var view: String
        /// «Масштаб 1:50 · A4».
        var scale: String
        /// «24 груд. 2026 р. · Lidarka».
        var origin: String
    }
}

/// Draws a plan as S14 shows it: thick black lines where the model is cut, the width above, the height
/// on the right, the area in the middle. The preview, the PNG and the PDF are the same drawing. Always
/// on white: it is a document, in the dark theme too.
enum PlanRenderer {
    /// Room round the drawing for its dimension lines, points.
    static let insets = UIEdgeInsets(top: 40, left: 14, bottom: 14, right: 40)
    private static let ink = UIColor(white: 0.07, alpha: 1)
    private static let grey = UIColor(white: 0.42, alpha: 1)

    /// A picture whose drawing is `longest` points on its longer side.
    static func image(_ drawing: PlanDrawing, longest: CGFloat, scale: CGFloat) -> UIImage {
        let plan = drawing.plan
        let factor = longest / CGFloat(max(plan.width, plan.height))
        let size = CGSize(width: CGFloat(plan.width) * factor, height: CGFloat(plan.height) * factor)
        let insets = drawing.dimensions == nil ? UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14) : insets
        let canvas = CGSize(
            width: (size.width + insets.left + insets.right).rounded(.up),
            height: (size.height + insets.top + insets.bottom).rounded(.up))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: canvas))
            draw(drawing, in: CGRect(origin: CGPoint(x: insets.left, y: insets.top), size: size), context: context.cgContext)
        }
    }

    /// One A4 page at a standard scale.
    static func pdf(_ drawing: PlanDrawing, sheet: PlanSheet, title: PlanDrawing.Title) -> Data {
        let point = 72 / 25.4
        let page = CGRect(x: 0, y: 0, width: sheet.pageWidth * point, height: sheet.pageHeight * point)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title.name, kCGPDFContextCreator as String: "Lidarka"]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { context in
            context.beginPage()
            let rect = CGRect(
                x: sheet.left * point, y: sheet.top * point, width: sheet.width * point, height: sheet.height * point)
            draw(drawing, in: rect, context: context.cgContext)
            draw(title, in: CGRect(
                x: PlanSheet.margin * point,
                y: (sheet.pageHeight - PlanSheet.margin - PlanSheet.titleHeight) * point,
                width: (sheet.pageWidth - 2 * PlanSheet.margin) * point, height: PlanSheet.titleHeight * point))
        }
    }

    // MARK: The drawing

    /// The plan edge to edge in `rect` (UIKit coordinates), its dimension lines outside.
    private static func draw(_ drawing: PlanDrawing, in rect: CGRect, context: CGContext) {
        let plan = drawing.plan
        let factor = plan.width > 0 ? rect.width / CGFloat(plan.width) : rect.height / CGFloat(max(plan.height, 1e-9))
        let place = { (point: SIMD2<Double>) in
            CGPoint(x: rect.minX + CGFloat(point.x) * factor, y: rect.maxY - CGFloat(point.y) * factor)
        }
        let isCut = !plan.section.isEmpty

        if drawing.showsPicture, let picture = ImageCoding.cgImage(plan.image) {
            context.saveGState()
            context.interpolationQuality = .high
            // Under a cut the picture steps back: the walls are what the plan is about.
            UIImage(cgImage: picture).draw(in: rect, blendMode: .normal, alpha: isCut ? 0.55 : 1)
            context.restoreGState()
        }
        stroke(plan.outline, place: place, colour: isCut ? grey : ink, width: isCut ? 0.5 : 1, context: context)
        stroke(plan.section, place: place, colour: ink, width: 2.4, context: context)

        if let dimensions = drawing.dimensions {
            dimension(
                dimensions.width, from: CGPoint(x: rect.minX, y: rect.minY - 14), to: CGPoint(x: rect.maxX, y: rect.minY - 14),
                context: context)
            dimension(
                dimensions.height, from: CGPoint(x: rect.maxX + 14, y: rect.minY), to: CGPoint(x: rect.maxX + 14, y: rect.maxY),
                context: context)
        }
        if let area = drawing.area, let room = plan.room {
            label(area, at: place(room.centre), font: .systemFont(ofSize: 15, weight: .bold))
        }
    }

    private static func stroke(
        _ lines: [PlanLine], place: (SIMD2<Double>) -> CGPoint, colour: UIColor, width: CGFloat, context: CGContext
    ) {
        guard !lines.isEmpty else { return }
        context.saveGState()
        context.setStrokeColor(colour.cgColor)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        for line in lines where line.points.count > 1 {
            context.addLines(between: line.points.map(place))
            if line.isClosed { context.closePath() }
            context.strokePath()
        }
        context.restoreGState()
    }

    /// A line with a tick at each end and its length beyond it: above when level, on the right (reading
    /// downwards) when upright.
    private static func dimension(_ text: String, from: CGPoint, to: CGPoint, context: CGContext) {
        let isLevel = from.y == to.y
        let tick: CGFloat = 4
        context.saveGState()
        context.setStrokeColor(ink.cgColor)
        context.setLineWidth(0.75)
        context.move(to: from)
        context.addLine(to: to)
        for end in [from, to] {
            context.move(to: CGPoint(x: end.x - (isLevel ? 0 : tick), y: end.y - (isLevel ? tick : 0)))
            context.addLine(to: CGPoint(x: end.x + (isLevel ? 0 : tick), y: end.y + (isLevel ? tick : 0)))
        }
        context.strokePath()

        let string = attributed(text, font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), colour: ink)
        let size = string.size()
        context.translateBy(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        if !isLevel { context.rotate(by: .pi / 2) }
        string.draw(at: CGPoint(x: -size.width / 2, y: -size.height - 4))
        context.restoreGState()
    }

    /// Text on a white tab, readable over the picture.
    private static func label(_ text: String, at centre: CGPoint, font: UIFont) {
        let string = attributed(text, font: font, colour: ink)
        let size = string.size()
        let box = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
        UIColor.white.withAlphaComponent(0.85).setFill()
        UIBezierPath(roundedRect: box.insetBy(dx: -6, dy: -3), cornerRadius: 6).fill()
        string.draw(at: box.origin)
    }

    // MARK: The title block

    /// The name over the view on the left; the scale over the date on the right.
    private static func draw(_ title: PlanDrawing.Title, in rect: CGRect) {
        ink.setFill()
        UIRectFill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 0.75))
        let left = rect.width * 0.62, gap: CGFloat = 12
        let rows: [(String, CGRect, UIFont, UIColor, NSTextAlignment)] = [
            (title.name, CGRect(x: rect.minX, y: rect.minY + 9, width: left, height: 18), .systemFont(ofSize: 13, weight: .bold), ink, .left),
            (title.view, CGRect(x: rect.minX, y: rect.minY + 28, width: left, height: 14), .systemFont(ofSize: 10), grey, .left),
            (title.scale, CGRect(x: rect.minX + left + gap, y: rect.minY + 9, width: rect.width - left - gap, height: 18),
             .systemFont(ofSize: 12, weight: .semibold), ink, .right),
            (title.origin, CGRect(x: rect.minX + left + gap, y: rect.minY + 28, width: rect.width - left - gap, height: 14),
             .systemFont(ofSize: 10), grey, .right),
        ]
        for (text, box, font, colour, alignment) in rows {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            paragraph.lineBreakMode = .byTruncatingTail
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: paragraph])
                .draw(in: box)
        }
    }

    private static func attributed(_ text: String, font: UIFont, colour: UIColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour])
    }
}

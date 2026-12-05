import SwiftUI

/// Diagonal hatching: raw data in `StorageMeter`, «no coverage» over the camera (sheets 6, 11, 16).
/// A pattern, so the meaning never rests on colour alone (brief §11).
public struct HatchPattern: View {
    let line: ColorToken
    let background: ColorToken?

    public init(line: ColorToken, background: ColorToken? = nil) {
        self.line = line
        self.background = background
    }

    public var body: some View {
        ZStack {
            if let background {
                Rectangle().fill(.token(background))
            }
            HatchLines(spacing: ControlMetrics.hatchSpacing)
                .stroke(.token(line), lineWidth: ControlMetrics.hatchLineWidth)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// 45° lines, `spacing` apart along the x axis, covering the whole rect.
struct HatchLines: Shape {
    var spacing: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard spacing > 0, rect.width > 0, rect.height > 0 else { return path }
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing + ControlMetrics.hatchLineWidth
        }
        return path
    }
}

#Preview {
    HatchPattern(line: .fgSecondary, background: .separator)
        .frame(width: 160, height: 24)
        .padding()
}

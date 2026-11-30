import SwiftUI

/// Curva de respuesta del EQ (polilínea de las 31 ganancias).
struct EQCurve: View {
    let gains: [Double]
    let range: ClosedRange<Double>
    let enabled: Bool

    var body: some View {
        Canvas { ctx, size in
            guard gains.count > 1 else { return }
            let maxAbs = max(abs(range.lowerBound), abs(range.upperBound))
            let w = size.width, h = size.height
            let stroke = enabled ? Theme.red : Color(white: 0.35)

            func point(_ i: Int) -> CGPoint {
                let x = w * CGFloat(i) / CGFloat(gains.count - 1)
                let norm = maxAbs > 0 ? CGFloat(gains[i] / maxAbs) : 0
                let y = h / 2 - norm * (h / 2 - 8)
                return CGPoint(x: x, y: min(max(y, 4), h - 4))
            }

            // Línea de 0 dB.
            var midline = Path()
            midline.move(to: CGPoint(x: 0, y: h / 2))
            midline.addLine(to: CGPoint(x: w, y: h / 2))
            ctx.stroke(midline, with: .color(Theme.border), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            var path = Path()
            for i in gains.indices {
                let p = point(i)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            ctx.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

            for i in gains.indices {
                let p = point(i)
                let r: CGFloat = 2.0
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(stroke))
            }
        }
    }
}

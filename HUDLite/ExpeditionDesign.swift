import SwiftUI

enum ExpeditionStyle {
    static let background = Color(hex: "0B121B")
    static let panel = Color(hex: "142230")
    static let line = Color(hex: "26394A")
    static let ink = Color(hex: "EAF2F4")
    static let muted = Color(hex: "95AABB")
    static let mint = Color(hex: "69E6BC")
    static let gold = Color(hex: "F3C878")
}

struct ExpeditionArt: View {
    var tint: Color = ExpeditionStyle.mint

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*w, y: y*h) }
            func line(_ points: [CGPoint], color: Color, width: CGFloat = 1) {
                var p = Path()
                p.addLines(points)
                context.stroke(p, with: .color(color), lineWidth: width)
            }
            for i in 0...16 {
                let x = CGFloat(i)/16
                line([point(x, 0), point(x, 1)], color: tint.opacity(0.055))
            }
            for i in 0...9 {
                let y = CGFloat(i)/9
                line([point(0,y), point(1,y)], color: tint.opacity(0.055))
            }
            let center = point(0.78, 0.34)
            for radius in [0.13, 0.19, 0.25] as [CGFloat] {
                let r = h * radius
                let circle = Path(ellipseIn: CGRect(x: center.x-r, y: center.y-r, width: r*2, height: r*2))
                context.stroke(circle, with: .color(tint.opacity(0.27)), lineWidth: 1)
            }
            for i in 0..<26 {
                let x = CGFloat((i*73+19)%101)/101
                let y = CGFloat((i*37+7)%49)/100
                let p = point(x,y)
                context.fill(Path(ellipseIn: CGRect(x:p.x, y:p.y, width:2, height:2)), with: .color(tint.opacity(0.55)))
            }
            let ridges: [[CGFloat]] = [
                [0.73,0.65,0.69,0.48,0.61,0.55,0.40,0.62,0.49,0.66,0.51,0.57,0.44,0.60,0.51,0.67,0.56],
                [0.82,0.72,0.79,0.61,0.70,0.54,0.68,0.59,0.75,0.61,0.70,0.53,0.69,0.62,0.78,0.64,0.72],
                [0.91,0.83,0.87,0.76,0.84,0.68,0.77,0.70,0.85,0.74,0.82,0.69,0.78,0.72,0.88,0.77,0.84]
            ]
            for (j, ridge) in ridges.enumerated() {
                let pts = ridge.enumerated().map { point(CGFloat($0.offset)/CGFloat(ridge.count-1), $0.element) }
                var shape = Path()
                shape.addLines(pts)
                shape.addLine(to: point(1,1)); shape.addLine(to: point(0,1)); shape.closeSubpath()
                let base = Color(hex: ["173B45", "14303A", "102530"][j])
                context.fill(shape, with: .color(base))
                line(pts, color: tint.opacity(0.58 - Double(j)*0.12))
                for k in stride(from: 1, to: pts.count-1, by: 2) {
                    line([pts[k], point(CGFloat(k+1)/16, min(1, ridge[k]+0.17)), point(CGFloat(k+2)/16, 1)],
                         color: tint.opacity(0.12))
                }
            }
            var route = Path()
            route.move(to: point(0.45,0.96))
            route.addQuadCurve(to: point(0.72,0.82), control: point(0.51,0.79))
            route.addQuadCurve(to: point(0.89,0.60), control: point(0.88,0.81))
            context.stroke(route, with: .color(ExpeditionStyle.gold.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            for p in [point(0.45,0.96), point(0.72,0.82), point(0.89,0.60)] {
                context.fill(Path(ellipseIn: CGRect(x:p.x-3,y:p.y-3,width:6,height:6)), with: .color(ExpeditionStyle.gold))
            }
        }
        .accessibilityHidden(true)
    }
}

struct ExpeditionPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ExpeditionStyle.panel, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(ExpeditionStyle.line, lineWidth: 1))
    }
}

extension View {
    func expeditionPanel() -> some View { modifier(ExpeditionPanel()) }
}

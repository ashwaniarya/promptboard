import SwiftUI
import PromptBoardKit

struct Hexagon: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        for corner in 0..<6 {
            let angle = CGFloat(corner) * .pi / 3 - .pi / 2
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            corner == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }
}

struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension Run.Seat {
    var color: Color {
        switch self {
        case .farLeft: Color(red: 0.62, green: 0.50, blue: 1.0)
        case .left: Color(red: 0.25, green: 0.78, blue: 0.74)
        case .center: Color(red: 0.96, green: 0.68, blue: 0.20)
        case .right: Color(red: 1.0, green: 0.46, blue: 0.40)
        case .farRight: Color(red: 1.0, green: 0.45, blue: 0.74)
        }
    }
}

enum RunColors {
    static let needsYou = Color(red: 1.0, green: 0.78, blue: 0.1)
    static let failed = Color(red: 0.95, green: 0.25, blue: 0.25)
}

struct RunShapeView: View {
    let shape: RunShape
    let color: Color
    var size: CGFloat = 12
    @State private var lit = true

    var body: some View {
        content
            .frame(width: shape.isWide ? nil : size, height: size)
            .accessibilityLabel(shape.accessibilityName)
    }

    @ViewBuilder
    private var content: some View {
        switch shape {
        case .hexagon:
            Hexagon().fill(color)
        case .pulsingCircle:
            Circle().fill(color).opacity(lit ? 1 : 0.35).pulsing($lit, period: 0.9)
        case .repeatPips(let filled, let total):
            HStack(spacing: 3) {
                Image(systemName: "repeat").font(.system(size: size - 2, weight: .semibold)).foregroundStyle(color)
                ForEach(0..<max(total, 1), id: \.self) { pip in
                    Circle().fill(pip < filled ? color : Color.clear)
                        .overlay(Circle().strokeBorder(color, lineWidth: 1))
                        .frame(width: 5, height: 5)
                }
            }
        case .amberDiamond:
            Diamond().fill(RunColors.needsYou).opacity(lit ? 1 : 0.2).pulsing($lit, period: 0.6)
        case .redSquare:
            Rectangle().fill(RunColors.failed).padding(1)
        case .hatchedRing:
            Circle().strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
        case .hollowRing:
            Circle().strokeBorder(color.opacity(0.7), lineWidth: 1.5)
        }
    }
}

private extension RunShape {
    var isWide: Bool {
        if case .repeatPips = self { return true }
        return false
    }

    var accessibilityName: String {
        switch self {
        case .hexagon: "done"
        case .pulsingCircle: "running"
        case .repeatPips(let filled, let total): "looping, pass \(filled) of \(total)"
        case .amberDiamond: "needs you"
        case .redSquare: "failed"
        case .hatchedRing: "stale"
        case .hollowRing: "pending"
        }
    }
}

private extension View {
    func pulsing(_ lit: Binding<Bool>, period: Double) -> some View {
        onAppear { withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) { lit.wrappedValue = false } }
    }
}

struct RunIdentityMark: View {
    let seat: Run.Seat
    let register: Run.Register
    let badge: Int?

    var body: some View {
        HStack(spacing: 3) {
            switch register {
            case .high: Triangle().fill(seat.color).frame(width: 12, height: 11)
            case .low: Circle().strokeBorder(seat.color, lineWidth: 1.8).frame(width: 12, height: 12)
            }
            if let badge {
                Text("\(badge)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(seat.color)
            }
        }
        .frame(minWidth: 16, alignment: .leading)
        .accessibilityLabel("seat \(seat.rawValue), \(register == .high ? "high" : "low") voice\(badge.map { ", run \($0)" } ?? "")")
    }
}

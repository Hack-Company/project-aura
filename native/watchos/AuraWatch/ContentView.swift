import SwiftUI

/// Aura's orb, the last thing she said, tap to talk. The animation adapts:
/// paused with the wrist down (always-on), fewer frames on older watches.
struct ContentView: View {
    @EnvironmentObject var link: AuraLink
    @Environment(\.isLuminanceReduced) private var dimmed

    /// Older or smaller watches (under 1 GB) draw fewer frames.
    private var interval: Double {
        ProcessInfo.processInfo.physicalMemory < 1_000_000_000 ? 1.0 / 8 : 1.0 / 20
    }

    var body: some View {
        VStack(spacing: 6) {
            TimelineView(.animation(minimumInterval: interval, paused: dimmed || link.phase == "idle")) { ctx in
                Orb(t: ctx.date.timeIntervalSinceReferenceDate, phase: link.phase, dimmed: dimmed)
            }
            .frame(width: 96, height: 96)
            .onTapGesture { link.activate() }
            Text(link.lastText)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .opacity(dimmed ? 0.6 : 1)
        }
        .padding(.horizontal, 6)
    }
}

/// Layered glowing light, cheap to draw (a few gradients per frame).
struct Orb: View {
    let t: Double
    let phase: String
    let dimmed: Bool

    private var tint: Color {
        switch phase {
        case "listening": return Color(red: 0.35, green: 0.85, blue: 1)
        case "thinking": return Color(red: 0.75, green: 0.5, blue: 1)
        case "speaking": return Color(red: 1, green: 0.75, blue: 0.45)
        default: return Color(red: 0.35, green: 0.66, blue: 1)
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let pulse = phase == "idle" ? 0 : 0.08 * sin(t * 4)
            let r = min(size.width, size.height) / 2 * (0.82 + pulse)
            for (i, k) in [1.0, 0.7, 0.42].enumerated() {
                let rr = r * k
                let off = CGFloat(sin(t * (1.3 + Double(i)) + Double(i))) * r * 0.06
                let rect = CGRect(x: c.x - rr + off, y: c.y - rr - off, width: rr * 2, height: rr * 2)
                ctx.fill(Path(ellipseIn: rect), with: .radialGradient(
                    Gradient(colors: [tint.opacity(dimmed ? 0.35 : 0.9 - Double(i) * 0.15), .clear]),
                    center: c, startRadius: 0, endRadius: rr))
            }
            let core = r * 0.22
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2)),
                     with: .color(.white.opacity(dimmed ? 0.4 : 0.95)))
        }
    }
}

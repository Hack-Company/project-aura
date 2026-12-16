import SwiftUI
import WatchKit

/// The five approved looks. Apple Watch has no third-party faces, so they
/// are Aura's own screen (and Aura sits on system faces as a complication).
enum FaceStyle: String, CaseIterable, Identifiable {
    case prism, plasma, fire, rift, aurora
    var id: String { rawValue }
    var title: String {
        switch self {
        case .prism: return "Nucleo prismatico"
        case .plasma: return "Plasma"
        case .fire: return "Fuoco"
        case .rift: return "Squarcio nello spazio"
        case .aurora: return "Aurora boreale"
        }
    }
    var glow: Color {
        switch self {
        case .prism: return Color(red: 0.6, green: 0.75, blue: 1)
        case .plasma: return Color(red: 0.75, green: 0.4, blue: 1)
        case .fire: return Color(red: 1, green: 0.6, blue: 0.25)
        case .rift: return Color(red: 0.88, green: 0.44, blue: 1)
        case .aurora: return Color(red: 0.3, green: 1, blue: 0.65)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var link: AuraLink
    @AppStorage("faceStyle") private var styleRaw = FaceStyle.prism.rawValue
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var picking = false

    private var style: FaceStyle { FaceStyle(rawValue: styleRaw) ?? .prism }

    /// Older watches (under 1 GB) keep the picture still: no animation cost.
    private var animate: Bool {
        !dimmed && ProcessInfo.processInfo.physicalMemory >= 1_000_000_000
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Image("face_\(style.rawValue)")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .opacity(dimmed ? 0.25 : 1)
                // A slow breath of light over the picture: two gradients,
                // a few frames a second, paused with the wrist down.
                TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !animate)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    let k = link.phase == "idle" ? 0.5 : 2.0
                    RadialGradient(
                        colors: [style.glow.opacity(0.10 + 0.08 * sin(t * k)), .clear],
                        center: .center, startRadius: 0, endRadius: geo.size.width * 0.55)
                        .blendMode(.screen)
                }
                .allowsHitTesting(false)
                Overlay(style: style, text: link.lastText, dimmed: dimmed)
                    .padding(.horizontal, 8)
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { link.activate() }
            .onLongPressGesture { picking = true }
        }
        .sheet(item: $link.reply) { r in ReplyView(reply: r).environmentObject(link) }
        .sheet(isPresented: $picking) {
            List {
                Button {
                    link.toggleFindPhone()
                    picking = false
                } label: {
                    Label(link.ringing ? "Ferma lo squillo" : "Trova il telefono",
                          systemImage: "iphone.radiowaves.left.and.right")
                }
                ForEach(FaceStyle.allCases) { s in
                Button {
                    styleRaw = s.rawValue
                    picking = false
                } label: {
                    HStack {
                        Image("face_\(s.rawValue)").resizable().scaledToFill()
                            .frame(width: 34, height: 34).clipShape(Circle())
                        Text(s.title)
                    }
                }
                }
            }
        }
    }
}

/// Time, date and Aura's last sentence, laid out as in the approved renders.
struct Overlay: View {
    let style: FaceStyle
    let text: String
    let dimmed: Bool

    private func time(_ size: CGFloat, _ weight: Font.Weight) -> some View {
        Text(Date(), style: .time)
            .font(.system(size: size, weight: weight, design: .default))
            .monospacedDigit()
            .shadow(color: .black.opacity(0.6), radius: 6)
    }

    private var date: some View {
        Text(Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).uppercased())
            .font(.system(size: 12, weight: .medium))
            .tracking(2)
            .opacity(0.8)
    }

    private var card: some View {
        Text(text)
            .font(.system(size: 13))
            .lineLimit(3)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial.opacity(dimmed ? 0 : 1), in: RoundedRectangle(cornerRadius: 16))
    }

    var body: some View {
        switch style {
        case .prism:
            VStack {
                HStack(alignment: .top) { date; Spacer(); time(36, .light) }
                Spacer()
                card
            }.padding(.vertical, 10)
        case .plasma:
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                date
                time(64, .bold)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
        case .fire:
            VStack(alignment: .leading) {
                time(40, .light)
                date
                Spacer()
                card
            }.padding(.vertical, 10)
        case .rift:
            VStack {
                date
                Spacer()
                time(50, .thin)
                Spacer()
                Text(text).font(.system(size: 11)).lineLimit(2).opacity(0.8)
            }.padding(.vertical, 12)
        case .aurora:
            VStack(spacing: 2) {
                Spacer()
                time(58, .thin)
                date
                Text(text).font(.system(size: 12)).lineLimit(2).opacity(0.85).padding(.top, 6)
            }.padding(.bottom, 14)
        }
    }
}

/// A chat message with Aura's proposed answer: "Invia" sends it, "Cambia"
/// opens dictation (or scribble) for another one.
struct ReplyView: View {
    @EnvironmentObject var link: AuraLink
    let reply: PendingReply
    @State private var other = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(reply.from) · \(reply.app)").font(.headline)
                Text(reply.text).font(.system(size: 14)).opacity(0.85)
                Text("Aura propone").font(.caption2).opacity(0.6).padding(.top, 4)
                Text("«\(reply.suggestion)»").font(.system(size: 14, weight: .medium))
                Button("Invia") { link.sendReply(reply.suggestion) }
                    .tint(.blue)
                TextField("Cambia", text: $other)
                    .onSubmit { link.sendReply(other) }
                ForEach(["Ti richiamo io", "Sto arrivando", "Ok!"], id: \.self) { q in
                    Button(q) { link.sendReply(q) }
                }
            }
        }
    }
}

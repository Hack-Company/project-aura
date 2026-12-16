import Foundation
import WatchConnectivity
import WatchKit

/// Watch side of the phone link (same paths as Wear OS, see
/// aura_core/lib/src/watch_protocol.dart).
final class AuraLink: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = AuraLink()

    @Published var lastText = "Tocca per parlare con Aura"
    @Published var phase = "idle"
    /// A chat message to answer from the wrist, with Aura's suggestion.
    @Published var reply: PendingReply?
    @Published var ringing = false

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// Tap on the watch = talk to Aura (the phone starts listening).
    func activate() {
        WKInterfaceDevice.current().play(.start)
        guard WCSession.default.isReachable else {
            lastText = "Il telefono non risponde"
            return
        }
        WCSession.default.sendMessage(["path": "/aura/activate", "data": "{}"], replyHandler: nil)
    }

    /// Sends [data] to the phone; queued for later if it is not reachable.
    private func send(_ path: String, _ data: [String: Any]) {
        let raw = (try? JSONSerialization.data(withJSONObject: data)) ?? Data("{}".utf8)
        let msg: [String: Any] = ["path": path, "data": String(decoding: raw, as: UTF8.self)]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(msg, replyHandler: nil) { _ in
                WCSession.default.transferUserInfo(msg)
            }
        } else {
            WCSession.default.transferUserInfo(msg)
        }
    }

    /// "Invia" / "Cambia": answers the pending message.
    func sendReply(_ text: String) {
        guard let r = reply, !text.isEmpty else { return }
        send("/aura/reply/send", ["id": r.id, "text": text])
        WKInterfaceDevice.current().play(.success)
        reply = nil
    }

    /// "Find my phone": rings it loudly, even in silent mode (again = stop).
    func toggleFindPhone() {
        ringing.toggle()
        send(ringing ? "/aura/find-phone" : "/aura/find-phone/stop", [:])
        if ringing {
            // The phone stops by itself after a minute.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.ringing = false }
        }
    }

    private func handle(_ msg: [String: Any]) {
        let path = msg["path"] as? String ?? ""
        let raw = (msg["data"] as? String ?? "{}").data(using: .utf8) ?? Data()
        let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        DispatchQueue.main.async {
            switch path {
            case "/aura/say":
                self.lastText = json["text"] as? String ?? ""
                if json["urgent"] as? Bool == true {
                    // Urgent: three strong taps, felt even in a meeting.
                    let d = WKInterfaceDevice.current()
                    d.play(.notification)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { d.play(.notification) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { d.play(.retry) }
                } else if json["proactive"] as? Bool == true {
                    WKInterfaceDevice.current().play(.click)
                }
            case "/aura/reply":
                self.reply = PendingReply(
                    id: json["id"] as? String ?? "",
                    from: json["from"] as? String ?? "",
                    app: json["app"] as? String ?? "",
                    text: json["text"] as? String ?? "",
                    suggestion: json["suggestion"] as? String ?? "")
                WKInterfaceDevice.current().play(.notification)
            case "/aura/phase":
                self.phase = json["phase"] as? String ?? "idle"
            default:
                break
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { handle(message) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { handle(userInfo) }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
}

struct PendingReply: Identifiable, Equatable {
    let id: String
    let from: String
    let app: String
    let text: String
    let suggestion: String
}

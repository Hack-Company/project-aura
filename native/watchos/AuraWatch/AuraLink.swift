import Foundation
import WatchConnectivity
import WatchKit

/// Watch side of the phone link (same paths as Wear OS, see
/// aura_core/lib/src/watch_protocol.dart).
final class AuraLink: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = AuraLink()

    @Published var lastText = "Tocca per parlare con Aura"
    @Published var phase = "idle"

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

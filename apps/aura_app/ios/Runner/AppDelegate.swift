import Flutter
import UIKit
import WatchConnectivity

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let watch = AuraWatchLink()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AuraWatchLink") {
      watch.attach(messenger: registrar.messenger())
    }
  }
}

/// iPhone side of the Apple Watch link: same channels and paths as the
/// Wear OS one (aura_core/lib/src/watch_protocol.dart).
///   watch -> phone  {"path": "/aura/activate", "data": "{}"}
///   phone -> watch  {"path": "/aura/say" | "/aura/phase", "data": "<json>"}
final class AuraWatchLink: NSObject, WCSessionDelegate, FlutterStreamHandler {
  private var events: FlutterEventSink?

  func attach(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "aura/watch", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "send",
              let args = call.arguments as? [String: Any],
              let path = args["path"] as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        result(self?.send(path: path, data: args["data"] as? String ?? "{}") ?? 0)
      }
    FlutterEventChannel(name: "aura/watch/events", binaryMessenger: messenger)
      .setStreamHandler(self)
    if WCSession.isSupported() {
      WCSession.default.delegate = self
      WCSession.default.activate()
    }
  }

  /// 1 when a paired watch with Aura got it, else 0 (never an error).
  private func send(path: String, data: String) -> Int {
    guard WCSession.isSupported() else { return 0 }
    let s = WCSession.default
    guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return 0 }
    let msg: [String: Any] = ["path": path, "data": data]
    if s.isReachable {
      s.sendMessage(msg, replyHandler: nil, errorHandler: nil)
    } else if path == "/aura/say" {
      // Watch asleep: queued, delivered in the background (taps included).
      s.transferUserInfo(msg)
    }
    return 1
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.events = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    events = nil
    return nil
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    let path = message["path"] as? String ?? ""
    let data = message["data"] as? String ?? "{}"
    DispatchQueue.main.async { [weak self] in
      self?.events?(["path": path, "data": data])
    }
  }

  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}

import AVFoundation
import Flutter
import UIKit
import WatchConnectivity

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let watch = AuraWatchLink()
  private let ringer = AuraRinger()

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
      watch.onFindPhone = { [weak self] on in
        if on { _ = self?.ringer.ring() } else { self?.ringer.stop() }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AuraPhoneActions") {
      ringer.attach(messenger: registrar.messenger())
    }
  }
}

/// "Find my phone" on iPhone (channel aura/actions, methods ring/stopRing).
/// The playback audio session ignores the silent switch, so the phone is
/// heard; the tone is synthesized, no sound file needed.
final class AuraRinger: NSObject {
  private var player: AVAudioPlayer?
  private var stopAt: DispatchWorkItem?

  func attach(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "aura/actions", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "ring": result(self?.ring() ?? "non ci sono riuscita")
        case "stopRing": self?.stop(); result("fatto")
        default: result(FlutterMethodNotImplemented)
        }
      }
  }

  func ring() -> String {
    stop()
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, options: [.duckOthers])
      try session.setActive(true)
      let p = try AVAudioPlayer(data: Self.tone())
      p.numberOfLoops = -1
      p.volume = 1
      p.play()
      player = p
      let item = DispatchWorkItem { [weak self] in self?.stop() }
      stopAt = item
      DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: item)
      return "il telefono sta suonando"
    } catch {
      return "non ci sono riuscita: \(error.localizedDescription)"
    }
  }

  func stop() {
    stopAt?.cancel()
    stopAt = nil
    player?.stop()
    player = nil
  }

  /// One second of a two-note chime (16-bit mono WAV, 22.05 kHz).
  static func tone() -> Data {
    let rate = 22050
    var pcm = [Int16]()
    for i in 0..<rate {
      let t = Double(i) / Double(rate)
      let f = t < 0.25 ? 1320.0 : (t < 0.5 ? 1760.0 : 0)
      let env = f == 0 ? 0 : sin(Double.pi * (t.truncatingRemainder(dividingBy: 0.25)) / 0.25)
      pcm.append(Int16(sin(2 * Double.pi * f * t) * env * 30000))
    }
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
    d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count * 2))
    d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
    u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
    d.append("data".data(using: .ascii)!); u32(UInt32(pcm.count * 2))
    pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
    return d
  }
}

/// iPhone side of the Apple Watch link: same channels and paths as the
/// Wear OS one (aura_core/lib/src/watch_protocol.dart).
///   watch -> phone  {"path": "/aura/activate", "data": "{}"}
///   phone -> watch  {"path": "/aura/say" | "/aura/phase", "data": "<json>"}
final class AuraWatchLink: NSObject, WCSessionDelegate, FlutterStreamHandler {
  /// Set by the app delegate: ring (true) or stop (false).
  var onFindPhone: ((Bool) -> Void)?
  private var events: FlutterEventSink?

  func attach(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "aura/watch", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        if call.method == "connected" {
          let s = WCSession.default
          result(WCSession.isSupported() && s.isPaired && s.isWatchAppInstalled ? 1 : 0)
          return
        }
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
      // "Find my phone" rings natively, even before Flutter is listening.
      if path == "/aura/find-phone" { self?.onFindPhone?(true) }
      if path == "/aura/find-phone/stop" { self?.onFindPhone?(false) }
      self?.events?(["path": path, "data": data])
    }
  }

  /// Queued messages (sent while the phone was not reachable).
  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    self.session(session, didReceiveMessage: userInfo)
  }
  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}

import Flutter
import Foundation
import UIKit
import WatchConnectivity

final class WatchSessionManager: NSObject, WCSessionDelegate {
  static let shared = WatchSessionManager()

  private static let pinnedStopsDefaultsKey = "plan0.watch.pinnedStops.v1"

  private let lock = NSLock()
  private var pinnedStops: [TrackedStopEta] = []
  private var liveActivityStops: [TrackedStopEta] = []
  private var lastPinnedSignature: String?
  private var lastPushedContextSignature: String?

  private override init() {
    super.init()
    pinnedStops = Self.loadPinnedStopsFromDefaults()
  }

  func activate() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    if session.activationState != .activated {
      session.activate()
    }
  }

  func updatePinnedStops(_ stops: [TrackedStopEta]) {
    let signature = Self.metadataSignature(for: stops)
    let shouldPush: Bool = withLock {
      pinnedStops = stops
      if lastPinnedSignature == signature {
        return false
      }
      lastPinnedSignature = signature
      return true
    }
    Self.savePinnedStopsToDefaults(stops)
    if shouldPush {
      pushCurrentState(force: false)
    }
  }

  func updateLiveActivityStops(_ stops: [TrackedStopEta]) {
    let clamped = Array(stops.prefix(4))
    withLock {
      liveActivityStops = clamped
    }
    pushCurrentState(force: true)
  }

  private func currentLiveStops() -> [TrackedStopEta] {
    if #available(iOS 16.2, *) {
      let live = LiveActivityCoordinator.shared.currentLiveActivityStops()
      withLock {
        liveActivityStops = live
      }
      return live
    }
    return withLock { liveActivityStops }
  }

  private func makeEncodedPayload(overrideLiveStops: [TrackedStopEta]? = nil) -> Data? {
    let live = overrideLiveStops ?? currentLiveStops()
    let pinned = withLock { pinnedStops }
    let payload = WatchSyncPayload(liveActivityStops: live, pinnedStops: pinned)
    return try? JSONEncoder().encode(payload)
  }

  private func pushCurrentState(force: Bool, overrideLiveStops: [TrackedStopEta]? = nil) {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
      return
    }

    let live = overrideLiveStops ?? currentLiveStops()
    let pinned = withLock { pinnedStops }
    let contextSignature = Self.payloadSignature(live: live, pinned: pinned)
    let shouldUpdateContext = withLock { () -> Bool in
      if !force && lastPushedContextSignature == contextSignature {
        return false
      }
      lastPushedContextSignature = contextSignature
      return true
    }

    guard shouldUpdateContext else { return }
    let payload = WatchSyncPayload(liveActivityStops: live, pinnedStops: pinned)
    guard let data = try? JSONEncoder().encode(payload) else { return }
    let dict: [String: Any] = [WatchSyncPayload.messageKey: data]

    do {
      try session.updateApplicationContext(dict)
    } catch {
      NSLog("Plan 0: Failed to update Watch application context: %@", error.localizedDescription)
    }

    if session.isReachable {
      session.sendMessage(dict, replyHandler: nil) { error in
        NSLog("Plan 0: Failed to send live message to Watch: %@", error.localizedDescription)
      }
    }
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      NSLog("Plan 0: WCSession activation error: %@", error.localizedDescription)
      return
    }
    if activationState == .activated {
      pushCurrentState(force: true)
    }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }

  func sessionWatchStateDidChange(_ session: WCSession) {
    if session.activationState == .activated, session.isPaired, session.isWatchAppInstalled {
      pushCurrentState(force: true)
    }
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    let action = message["action"] as? String ?? "requestSync"

    switch action {
    case "refreshLiveActivity":
      let incomingStops: [TrackedStopEta]? = {
        guard let data = message[WatchSyncPayload.messageKey] as? Data else { return nil }
        return try? JSONDecoder().decode([TrackedStopEta].self, from: data)
      }()

      guard #available(iOS 16.2, *) else {
        if let data = makeEncodedPayload(overrideLiveStops: []) {
          replyHandler([WatchSyncPayload.messageKey: data])
        } else {
          replyHandler([:])
        }
        return
      }

      let taskLock = NSLock()
      var bgTaskId: UIBackgroundTaskIdentifier = .invalid
      let endBgTaskOnce: () -> Void = {
        taskLock.lock()
        let id = bgTaskId
        bgTaskId = .invalid
        taskLock.unlock()
        if id != .invalid {
          UIApplication.shared.endBackgroundTask(id)
        }
      }
      let createdId = UIApplication.shared.beginBackgroundTask(withName: "Plan0WatchRefreshLiveActivity") {
        endBgTaskOnce()
      }
      taskLock.lock()
      bgTaskId = createdId
      taskLock.unlock()

      Task { [weak self] in
        defer { endBgTaskOnce() }
        let updatedLive = await LiveActivityCoordinator.shared.refreshLiveActivityFromWatch(
          watchFetchedStops: incomingStops
        )
        if let data = self?.makeEncodedPayload(overrideLiveStops: updatedLive) {
          replyHandler([WatchSyncPayload.messageKey: data])
        } else {
          replyHandler([:])
        }
      }

    case "toggleLiveActivityStop":
      guard let data = message[WatchSyncPayload.messageKey] as? Data,
        let stop = try? JSONDecoder().decode(TrackedStopEta.self, from: data)
      else {
        replyHandler(["ok": false, "errorCode": "invalidPayload"])
        return
      }

      guard #available(iOS 16.2, *) else {
        replyHandler(["ok": false, "errorCode": "unsupported"])
        return
      }

      let taskLock = NSLock()
      var bgTaskId: UIBackgroundTaskIdentifier = .invalid
      let endBgTaskOnce: () -> Void = {
        taskLock.lock()
        let id = bgTaskId
        bgTaskId = .invalid
        taskLock.unlock()
        if id != .invalid {
          UIApplication.shared.endBackgroundTask(id)
        }
      }
      let createdId = UIApplication.shared.beginBackgroundTask(withName: "Plan0WatchToggleLiveActivity") {
        endBgTaskOnce()
      }
      taskLock.lock()
      bgTaskId = createdId
      taskLock.unlock()

      Task { [weak self] in
        defer { endBgTaskOnce() }
        let result = await LiveActivityCoordinator.shared.toggleStopFromWatch(stop)
        var reply: [String: Any] = [
          "ok": result.ok,
          "action": result.action,
        ]
        if let errorCode = result.errorCode {
          reply["errorCode"] = errorCode
        }
        if let payloadData = self?.makeEncodedPayload(overrideLiveStops: result.stops) {
          reply[WatchSyncPayload.messageKey] = payloadData
        }
        replyHandler(reply)
      }

    default:
      if #available(iOS 16.2, *) {
        LiveActivityCoordinator.shared.renewRegistrationIfOverdue()
      }
      if let data = makeEncodedPayload() {
        replyHandler([WatchSyncPayload.messageKey: data])
      } else {
        replyHandler([:])
      }
    }
  }

  // MARK: - Persistence & Signatures

  private static func loadPinnedStopsFromDefaults() -> [TrackedStopEta] {
    guard let data = UserDefaults.standard.data(forKey: pinnedStopsDefaultsKey) else {
      return []
    }
    return (try? JSONDecoder().decode([TrackedStopEta].self, from: data)) ?? []
  }

  private static func savePinnedStopsToDefaults(_ stops: [TrackedStopEta]) {
    guard let data = try? JSONEncoder().encode(stops) else { return }
    UserDefaults.standard.set(data, forKey: pinnedStopsDefaultsKey)
  }

  private static func metadataSignature(for stops: [TrackedStopEta]) -> String {
    stops.map { stop in
      "\(stop.key)|\(stop.destination)|\(stop.stopName)|\(stop.stopCode ?? "")"
    }.joined(separator: "\n")
  }

  private static func payloadSignature(live: [TrackedStopEta], pinned: [TrackedStopEta]) -> String {
    let liveSig = live.map { stop in
      "\(stop.key)|\(stop.updatedAtMs ?? 0)|\(stop.etaTimestampsMs.map(String.init).joined(separator: ","))|\(stop.remark)|\(stop.hasError ? 1 : 0)"
    }.joined(separator: ";")
    let pinnedSig = metadataSignature(for: pinned)
    return "\(liveSig)#\(pinnedSig)"
  }

  private func withLock<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }
}

final class WatchSyncHandler {
  private static let channelName = "plan0/watch_sync"

  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "syncPinnedStops":
        let args = call.arguments as? [String: Any] ?? [:]
        let rawStops = args["stops"] as? [[String: Any]] ?? []
        var seenKeys = Set<String>()
        var parsedStops: [TrackedStopEta] = []
        for raw in rawStops {
          guard let stop = TrackedStopEta.fromDictionary(raw) else { continue }
          if seenKeys.insert(stop.key).inserted {
            parsedStops.append(stop)
          }
        }
        WatchSessionManager.shared.updatePinnedStops(parsedStops)
        result(true)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

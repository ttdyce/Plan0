import ActivityKit
import BackgroundTasks
import Flutter
import Foundation
import Network
import UIKit

final class LiveActivityHandler {
  static let backgroundRefreshTaskIdentifier = "com.ttdyce.plan0.liveActivityRefresh"

  private static let channelName = "plan0/live_activity"
  private static let deepLinkLock = NSLock()
  private static weak var activeHandler: LiveActivityHandler?
  private static var pendingOpenStop: [String: Any]?
  private static var isDartReady = false

  private let channel: FlutterMethodChannel
  private var observerToken: UUID?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)

    Self.deepLinkLock.lock()
    Self.activeHandler = self
    Self.isDartReady = false
    Self.deepLinkLock.unlock()

    if #available(iOS 16.2, *) {
      LiveActivityCoordinator.shared.start()
      observerToken = LiveActivityCoordinator.shared.addStateObserver { [weak channel] activeStopKeys in
        DispatchQueue.main.async {
          channel?.invokeMethod(
            "onStateChanged",
            arguments: ["activeStopKeys": activeStopKeys]
          )
        }
      }
    }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      self.handle(call: call, result: result)
    }
  }

  deinit {
    Self.deepLinkLock.lock()
    if Self.activeHandler === self {
      Self.activeHandler = nil
      Self.isDartReady = false
    }
    Self.deepLinkLock.unlock()

    if #available(iOS 16.2, *), let token = observerToken {
      LiveActivityCoordinator.shared.removeStateObserver(token)
    }
  }

  static func startCoordinator() {
    if #available(iOS 16.2, *) {
      LiveActivityCoordinator.shared.start()
    }
  }

  @discardableResult
  static func handleIncomingURL(_ url: URL) -> Bool {
    guard let payload = TrackedStopEta.parseDeepLinkPayload(from: url) else {
      return false
    }

    var liveChannel: FlutterMethodChannel?
    Self.deepLinkLock.lock()
    if let handler = Self.activeHandler, Self.isDartReady {
      liveChannel = handler.channel
    } else {
      Self.pendingOpenStop = payload
    }
    Self.deepLinkLock.unlock()

    if let liveChannel {
      DispatchQueue.main.async {
        liveChannel.invokeMethod("onOpenStop", arguments: payload)
      }
    }
    return true
  }

  static func registerBackgroundTasks() {
    guard #available(iOS 16.2, *) else { return }
    BGTaskScheduler.shared.register(
      forTaskWithIdentifier: backgroundRefreshTaskIdentifier,
      using: nil
    ) { task in
      guard let refreshTask = task as? BGAppRefreshTask else {
        task.setTaskCompleted(success: false)
        return
      }
      handleBackgroundRefresh(task: refreshTask)
    }
  }

  static func scheduleBackgroundRefreshIfNeeded() {
    guard #available(iOS 16.2, *) else { return }
    let active = LiveActivityCoordinator.shared.liveActivities()
    guard !active.isEmpty else {
      cancelBackgroundRefresh()
      return
    }

    let request = BGAppRefreshTaskRequest(identifier: backgroundRefreshTaskIdentifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      NSLog(
        "Plan 0: Failed to schedule Live Activity background refresh: %@",
        error.localizedDescription
      )
    }
  }

  static func cancelBackgroundRefresh() {
    guard #available(iOS 16.2, *) else { return }
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: backgroundRefreshTaskIdentifier)
  }

  static func refreshActiveSessionsOnForeground() {
    guard #available(iOS 16.2, *) else { return }
    LiveActivityCoordinator.shared.refreshBackendRegistrationsForForeground()
  }

  static func prepareForBackground() {
    guard #available(iOS 16.2, *) else { return }
    LiveActivityCoordinator.shared.prepareForBackground()
  }

  @available(iOS 16.2, *)
  private static func handleBackgroundRefresh(task: BGAppRefreshTask) {
    let completionLock = NSLock()
    var isCompleted = false
    let completeOnce: (Bool) -> Void = { success in
      completionLock.lock()
      let alreadyCompleted = isCompleted
      isCompleted = true
      completionLock.unlock()
      if !alreadyCompleted {
        task.setTaskCompleted(success: success)
      }
    }

    let workTask = Task {
      let success = await LiveActivityCoordinator.shared.performBackgroundRefresh()
      if !Task.isCancelled {
        completeOnce(success)
      }
    }

    task.expirationHandler = {
      workTask.cancel()
      completeOnce(false)
    }
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getStatus":
      if #available(iOS 16.2, *) {
        result(LiveActivityCoordinator.shared.getStatus())
      } else {
        result([
          "supported": false,
          "enabled": false,
          "activeStopKeys": [String](),
          "stops": [[String: Any]](),
        ])
      }

    case "syncStops":
      guard #available(iOS 16.2, *) else {
        result([
          "ok": false,
          "errorCode": "unsupported",
          "errorMessage": "Live Activities require iOS 16.2+",
        ])
        return
      }

      let args = call.arguments as? [String: Any] ?? [:]
      let updatedAtMs = (args["updatedAtMs"] as? NSNumber)?.int64Value
      let updatedAt = updatedAtMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) } ?? Date()
      let rawStops = args["stops"] as? [[String: Any]] ?? []

      var seenKeys = Set<String>()
      var parsedStops: [TrackedStopEta] = []
      for raw in rawStops {
        guard let stop = TrackedStopEta.fromDictionary(raw) else { continue }
        if seenKeys.insert(stop.key).inserted {
          parsedStops.append(stop)
          if parsedStops.count == 4 { break }
        }
      }

      LiveActivityCoordinator.shared.syncStops(parsedStops, updatedAt: updatedAt) { response in
        DispatchQueue.main.async {
          result(response)
        }
      }

    case "endAll":
      guard #available(iOS 16.2, *) else {
        result(nil)
        return
      }
      LiveActivityCoordinator.shared.endAll {
        DispatchQueue.main.async {
          result(nil)
        }
      }

    case "consumePendingOpenStop":
      Self.deepLinkLock.lock()
      Self.isDartReady = true
      let pending = Self.pendingOpenStop
      Self.pendingOpenStop = nil
      Self.deepLinkLock.unlock()
      result(pending)

    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

@available(iOS 16.2, *)
private final class LiveActivityPushBackendClient {
  static let shared: LiveActivityPushBackendClient? = LiveActivityPushBackendClient.fromBundle()

  private static let ttlCandidates = [120, 60, 20]
  private static let retryDelaysNs: [UInt64] = [1_500_000_000, 3_500_000_000]

  private let apiHost: String
  private let apiKey: String
  private let apnsEnvironment: String
  private let session: URLSession
  private let ttlLock = NSLock()
  private var effectiveTtlMinutes: Int = 120

  private init(apiHost: String, apiKey: String) {
    self.apiHost = apiHost
    self.apiKey = apiKey
    self.apnsEnvironment = Self.detectApnsEnvironment()

    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.urlCache = nil
    config.waitsForConnectivity = true
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 25
    self.session = URLSession(configuration: config)
    NSLog(
      "Plan 0: Live Activity push backend configured (host=%@, apnsEnvironment=%@)",
      apiHost,
      apnsEnvironment
    )
  }

  private static func detectApnsEnvironment() -> String {
    let fallback: String
    #if DEBUG
    fallback = "sandbox"
    #else
    fallback = "production"
    #endif

    guard let profileURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
      return fallback
    }

    do {
      let data = try Data(contentsOf: profileURL)
      guard
        let startRange = data.range(of: Data("<?xml".utf8)) ?? data.range(of: Data("<plist".utf8)),
        let endRange = data.range(of: Data("</plist>".utf8), options: [], in: startRange.lowerBound..<data.endIndex)
      else {
        NSLog("Plan 0: Unable to locate XML plist inside embedded.mobileprovision; using fallback=%@", fallback)
        return fallback
      }

      let plistData = Data(data[startRange.lowerBound..<endRange.upperBound])
      guard
        let plist = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
        let entitlements = plist["Entitlements"] as? [String: Any],
        let apsEnv = entitlements["aps-environment"] as? String
      else {
        NSLog("Plan 0: Missing Entitlements[aps-environment] in embedded.mobileprovision; using fallback=%@", fallback)
        return fallback
      }

      switch apsEnv.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      case "development":
        return "sandbox"
      case "production":
        return "production"
      default:
        NSLog("Plan 0: Unknown aps-environment '%@' in embedded.mobileprovision; using fallback=%@", apsEnv, fallback)
        return fallback
      }
    } catch {
      NSLog(
        "Plan 0: Failed to read embedded.mobileprovision (%@); using fallback=%@",
        error.localizedDescription,
        fallback
      )
      return fallback
    }
  }

  private static func fromBundle() -> LiveActivityPushBackendClient? {
    func cleanValue(forKey key: String) -> String? {
      guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
        return nil
      }
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else {
        return nil
      }
      return trimmed
    }

    guard
      let host = cleanValue(forKey: "LiveActivityApiHost"),
      let key = cleanValue(forKey: "LiveActivityApiKey")
    else {
      NSLog(
        "Plan 0: LiveActivityApiHost/LiveActivityApiKey not configured in ios/Flutter/Secrets.xcconfig; remote Live Activity push disabled."
      )
      return nil
    }
    return LiveActivityPushBackendClient(apiHost: host, apiKey: key)
  }

  private func currentTtlMinutes() -> Int {
    ttlLock.lock()
    defer { ttlLock.unlock() }
    return effectiveTtlMinutes
  }

  private func stepDownTtlIfPossible(from rejectedTtl: Int) -> Int? {
    ttlLock.lock()
    defer { ttlLock.unlock() }
    guard let nextLower = Self.ttlCandidates.first(where: { $0 < rejectedTtl }) else {
      return nil
    }
    effectiveTtlMinutes = min(effectiveTtlMinutes, nextLower)
    return effectiveTtlMinutes
  }

  func upsertSession(
    sessionId: String,
    pushToken: String,
    stops: [TrackedStopEta]
  ) async -> Bool {
    guard let url = endpointURL(sessionId: sessionId) else {
      NSLog("Plan 0: Invalid Live Activity backend URL for session %@", sessionId)
      return false
    }

    let stopPayloads: [[String: Any]] = stops.prefix(4).map { stop in
      [
        "key": stop.key,
        "routeNumber": stop.routeNumber,
        "directionCode": stop.directionCode,
        "serviceType": stop.serviceType,
        "sequence": stop.sequence,
        "stopId": stop.stopId,
        "destination": stop.destination,
        "stopName": stop.stopName,
        "stopCode": stop.stopCode ?? "",
        "company": stop.company,
      ]
    }
    guard !stopPayloads.isEmpty else { return false }

    var attemptTtl = currentTtlMinutes()
    var transientAttempts = 0

    while !Task.isCancelled {
      let bodyObject: [String: Any] = [
        "pushToken": pushToken.lowercased(),
        "apnsEnvironment": apnsEnvironment,
        "stops": stopPayloads,
        "ttlMinutes": attemptTtl,
      ]

      let bodyData: Data
      do {
        bodyData = try JSONSerialization.data(withJSONObject: bodyObject, options: [])
      } catch {
        NSLog("Plan 0: Failed to encode Live Activity registration payload: %@", error.localizedDescription)
        return false
      }

      var request = URLRequest(url: url)
      request.httpMethod = "PUT"
      request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = bodyData

      do {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
          NSLog("Plan 0: Live Activity PUT returned non-HTTP response")
          return false
        }

        let statusCode = httpResponse.statusCode
        if (200...299).contains(statusCode) {
          NSLog(
            "Plan 0: Live Activity PUT succeeded (HTTP %d, session=%@, apns=%@, ttl=%d, stops=%d)",
            statusCode,
            sessionId,
            apnsEnvironment,
            attemptTtl,
            stopPayloads.count
          )
          return true
        }

        let message = String(data: data, encoding: .utf8) ?? ""
        if (statusCode == 400 || statusCode == 422),
          let fallbackTtl = stepDownTtlIfPossible(from: attemptTtl)
        {
          NSLog(
            "Plan 0: Live Activity PUT rejected ttl=%d (HTTP %d: %@); stepping down to ttl=%d",
            attemptTtl,
            statusCode,
            message,
            fallbackTtl
          )
          attemptTtl = fallbackTtl
          continue
        }

        let isTransient = statusCode == 408 || statusCode == 429 || (500...599).contains(statusCode)
        if isTransient && transientAttempts < Self.retryDelaysNs.count {
          let delay = Self.retryDelaysNs[transientAttempts]
          transientAttempts += 1
          NSLog(
            "Plan 0: Live Activity PUT transient failure (HTTP %d: %@); retrying in %.1fs",
            statusCode,
            message,
            Double(delay) / 1_000_000_000.0
          )
          try? await Task.sleep(nanoseconds: delay)
          continue
        }

        NSLog(
          "Plan 0: Live Activity PUT failed (HTTP %d): %@",
          statusCode,
          message
        )
        return false
      } catch is CancellationError {
        return false
      } catch {
        if Task.isCancelled { return false }
        if transientAttempts < Self.retryDelaysNs.count {
          let delay = Self.retryDelaysNs[transientAttempts]
          transientAttempts += 1
          NSLog(
            "Plan 0: Live Activity PUT network error (%@); retrying in %.1fs",
            error.localizedDescription,
            Double(delay) / 1_000_000_000.0
          )
          try? await Task.sleep(nanoseconds: delay)
          continue
        }
        NSLog("Plan 0: Live Activity PUT network error: %@", error.localizedDescription)
        return false
      }
    }

    return false
  }

  func deleteSession(sessionId: String) async {
    guard let url = endpointURL(sessionId: sessionId) else { return }

    var request = URLRequest(url: url)
    request.httpMethod = "DELETE"
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")

    do {
      let (data, response) = try await session.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else { return }
      if !(200...299).contains(httpResponse.statusCode) && httpResponse.statusCode != 404 {
        let message = String(data: data, encoding: .utf8) ?? ""
        NSLog(
          "Plan 0: Live Activity DELETE failed (HTTP %d): %@",
          httpResponse.statusCode,
          message
        )
      }
    } catch {
      NSLog("Plan 0: Live Activity DELETE network error: %@", error.localizedDescription)
    }
  }

  private func endpointURL(sessionId: String) -> URL? {
    var components = URLComponents()
    components.scheme = "https"
    components.host = apiHost
    components.path = "/v1/activities/\(sessionId.lowercased())"
    return components.url
  }
}

@available(iOS 16.2, *)
final class LiveActivityCoordinator {
  static let shared = LiveActivityCoordinator()

  struct WatchToggleResult {
    let ok: Bool
    let action: String
    let errorCode: String?
    let stops: [TrackedStopEta]
  }

  private struct PendingWatchStart {
    let stop: TrackedStopEta
    let requestedAt: Date
  }

  private struct StopMetaFingerprint: Equatable {
    let key: String
    let routeNumber: String
    let directionCode: String
    let serviceType: Int
    let sequence: Int
    let stopId: String
    let destination: String
    let stopName: String
    let stopCode: String
    let company: String

    init(_ stop: TrackedStopEta) {
      self.key = stop.key
      self.routeNumber = stop.routeNumber
      self.directionCode = stop.directionCode
      self.serviceType = stop.serviceType
      self.sequence = stop.sequence
      self.stopId = stop.stopId
      self.destination = stop.destination
      self.stopName = stop.stopName
      self.stopCode = stop.stopCode ?? ""
      self.company = stop.company
    }
  }

  private struct RegisteredSnapshot: Equatable {
    let pushToken: String
    let stopsMeta: [StopMetaFingerprint]
    let registeredAt: Date
  }

  private struct RegistrationDemand {
    var stops: [TrackedStopEta]
    var force: Bool
    var generation: Int
  }

  private static let sessionIdDefaultsPrefix = "plan0.liveActivity.sessionId."
  private static let lastRegisteredAtDefaultsPrefix = "plan0.liveActivity.lastRegisteredAt."
  private static let registrationRefreshAgeSeconds: TimeInterval = 5 * 60
  private static let foregroundRefreshMinAgeSeconds: TimeInterval = 30
  private static let backgroundPrepareDedupeSeconds: TimeInterval = 1.0
  private static let pendingWatchStartTtlSeconds: TimeInterval = 120

  private let backendClient = LiveActivityPushBackendClient.shared
  private let lock = NSLock()
  private let pathMonitorQueue = DispatchQueue(label: "com.ttdyce.plan0.liveActivity.pathMonitor")

  private var started = false
  private var stateObservers: [UUID: ([String]) -> Void] = [:]
  private var activityTasks: [String: [Task<Void, Never>]] = [:]
  private var pushTokensByActivityId: [String: String] = [:]
  private var lastRegisteredSnapshots: [String: RegisteredSnapshot] = [:]
  private var registrationDemands: [String: RegistrationDemand] = [:]
  private var registrationTasks: [String: Task<Void, Never>] = [:]
  private var failedActivityIds: Set<String> = []
  private var registrationGeneration = 0
  private var activityUpdatesTask: Task<Void, Never>?
  private var pendingSyncTask: Task<Void, Never>?
  private var lastKnownActiveKeys: [String]?
  private var lastBackgroundPrepareAt: Date?
  private var pendingWatchStart: PendingWatchStart?
  private var pathMonitor: NWPathMonitor?

  private init() {}

  func addStateObserver(_ observer: @escaping ([String]) -> Void) -> UUID {
    let token = UUID()
    withLock {
      stateObservers[token] = observer
    }
    return token
  }

  func removeStateObserver(_ token: UUID) {
    withLock {
      stateObservers.removeValue(forKey: token)
    }
  }

  func start() {
    let shouldStart = withLock { () -> Bool in
      if started { return false }
      started = true
      return true
    }
    guard shouldStart else { return }

    let active = liveActivities()
    for activity in active {
      observeActivity(activity)
      recordLatestPushToken(from: activity)
    }
    let initialStops = active.first?.content.state.stops ?? []
    let initialKeys = initialStops.map(\.key)
    withLock {
      lastKnownActiveKeys = initialKeys
    }
    WatchSessionManager.shared.updateLiveActivityStops(initialStops)

    let streamTask = Task { [weak self] in
      for await activity in Activity<BusEtaActivityAttributes>.activityUpdates {
        guard let self, !Task.isCancelled else { break }
        self.observeActivity(activity)
        self.recordLatestPushToken(from: activity)
        self.notifyIfStateChanged()
      }
    }
    withLock {
      activityUpdatesTask?.cancel()
      activityUpdatesTask = streamTask
    }
  }

  func liveActivities() -> [Activity<BusEtaActivityAttributes>] {
    Activity<BusEtaActivityAttributes>.activities.filter {
      $0.activityState == .active || $0.activityState == .stale
    }
  }

  func currentLiveActivityStops() -> [TrackedStopEta] {
    Array((liveActivities().first?.content.state.stops ?? []).prefix(4))
  }

  func getStatus() -> [String: Any] {
    start()
    let active = liveActivities()
    for activity in active {
      observeActivity(activity)
      recordLatestPushToken(from: activity)
    }
    let stops = active.first?.content.state.stops ?? []
    let activeKeys = stops.map(\.key)
    withLock {
      lastKnownActiveKeys = activeKeys
    }

    return [
      "supported": true,
      "enabled": ActivityAuthorizationInfo().areActivitiesEnabled,
      "activeStopKeys": activeKeys,
      "stops": stops.map { $0.toDictionary() },
    ]
  }

  func syncStops(
    _ stops: [TrackedStopEta],
    updatedAt: Date,
    completion: @escaping ([String: Any]) -> Void
  ) {
    start()
    enqueueSerialized { [weak self] in
      guard let self else {
        completion([
          "ok": false,
          "errorCode": "failed",
          "errorMessage": "Coordinator unavailable",
        ])
        return
      }
      let response = await self.performSyncStops(stops, updatedAt: updatedAt)
      completion(response)
    }
  }

  func endAll(completion: @escaping () -> Void) {
    start()
    enqueueSerialized { [weak self] in
      guard let self else {
        completion()
        return
      }
      await self.performEndAll()
      completion()
    }
  }

  func refreshBackendRegistrationsForForeground() {
    start()
    let active = liveActivities()
    for activity in active {
      observeActivity(activity)
      recordLatestPushToken(from: activity)
      let stops = Array(activity.content.state.stops.prefix(4))
      guard !stops.isEmpty else { continue }
      scheduleRegistration(
        activityId: activity.id,
        stops: stops,
        minRefreshAge: Self.foregroundRefreshMinAgeSeconds,
        force: false
      )
    }
    WatchSessionManager.shared.updateLiveActivityStops(active.first?.content.state.stops ?? [])

    let pendingToStart: TrackedStopEta? = withLock {
      guard let pending = pendingWatchStart else { return nil }
      pendingWatchStart = nil
      guard Date().timeIntervalSince(pending.requestedAt) <= Self.pendingWatchStartTtlSeconds else {
        return nil
      }
      return pending.stop
    }
    if let pendingStop = pendingToStart {
      enqueueSerialized { [weak self] in
        guard let self else { return }
        let currentStops = self.currentLiveActivityStops()
        guard !currentStops.contains(where: { $0.key == pendingStop.key }), currentStops.count < 4 else {
          return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let readyStop: TrackedStopEta
        if pendingStop.updatedAt == nil || pendingStop.needsRefresh(now: Date(), minAgeSeconds: 20) {
          let refreshed = await LiveActivityKmbFetcher.refreshAllStops([pendingStop])
          readyStop = refreshed.first ?? pendingStop
        } else {
          readyStop = pendingStop
        }
        let nextStops = Array((currentStops + [readyStop]).prefix(4))
        let updatedAt = nextStops.compactMap(\.updatedAt).max() ?? Date()
        let response = await self.performSyncStops(nextStops, updatedAt: updatedAt)
        if (response["ok"] as? Bool) == true {
          let finalStops = self.currentLiveActivityStops()
          if let primary = self.liveActivities().first {
            if self.latestPushToken(for: primary) == nil {
              if let waitedToken = await self.waitForPushToken(of: primary, timeoutSeconds: 5) {
                self.storePushToken(waitedToken, for: primary.id)
              }
            }
            await self.registerWithBackendAndWait(activityId: primary.id, stops: finalStops, force: true)
          }
          self.broadcastStateObservers(activeKeys: finalStops.map(\.key))
        }
      }
    }
  }

  func renewRegistrationIfOverdue() {
    start()
    for activity in liveActivities() {
      observeActivity(activity)
      recordLatestPushToken(from: activity)
      let stops = Array(activity.content.state.stops.prefix(4))
      guard !stops.isEmpty else { continue }
      let lastReg = lastRegisteredAt(for: activity.id)
      let overdue = lastReg == nil || Date().timeIntervalSince(lastReg!) >= Self.registrationRefreshAgeSeconds
      if overdue {
        scheduleRegistration(activityId: activity.id, stops: stops, force: true)
      }
    }
  }

  func prepareForBackground() {
    start()
    LiveActivityHandler.scheduleBackgroundRefreshIfNeeded()

    let active = liveActivities()
    guard !active.isEmpty else { return }

    let shouldRun = withLock { () -> Bool in
      let now = Date()
      if let last = lastBackgroundPrepareAt,
        now.timeIntervalSince(last) < Self.backgroundPrepareDedupeSeconds
      {
        return false
      }
      lastBackgroundPrepareAt = now
      return true
    }
    guard shouldRun else { return }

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

    let createdId = UIApplication.shared.beginBackgroundTask(withName: "Plan0LiveActivityBackgroundSync") {
      endBgTaskOnce()
    }
    taskLock.lock()
    bgTaskId = createdId
    taskLock.unlock()

    Task { [weak self] in
      defer { endBgTaskOnce() }
      guard let self else { return }
      let currentActive = self.liveActivities()
      guard let primary = currentActive.first else {
        LiveActivityHandler.cancelBackgroundRefresh()
        return
      }

      self.observeActivity(primary)
      self.recordLatestPushToken(from: primary)

      var latestStops = Array(primary.content.state.stops.prefix(4))
      let now = Date()
      let needsFetch = latestStops.contains { stop in
        stop.loading || stop.updatedAt == nil || stop.needsRefresh(now: now, minAgeSeconds: 20)
      }
      if needsFetch && !latestStops.isEmpty {
        let refreshResult = await LiveActivityKmbFetcher.refreshDueStops(
          latestStops,
          now: now,
          minAgeSeconds: 20,
          maxStops: 4
        )
        if refreshResult.didAttemptFetch {
          latestStops = refreshResult.stops
          let latestUpdatedAt = latestStops.compactMap(\.updatedAt).max() ?? Date()
          let newState = BusEtaActivityAttributes.ContentState(
            stops: latestStops,
            updatedAt: latestUpdatedAt
          )
          let content = ActivityContent(
            state: newState,
            staleDate: newState.nextStaleDate(referenceNow: Date())
          )
          await primary.update(content)
        }
      }

      if self.latestPushToken(for: primary) == nil {
        if let waitedToken = await self.waitForPushToken(of: primary, timeoutSeconds: 8) {
          self.storePushToken(waitedToken, for: primary.id)
        }
      }

      if !latestStops.isEmpty {
        await self.registerWithBackendAndWait(activityId: primary.id, stops: latestStops, force: true)
      }
      WatchSessionManager.shared.updateLiveActivityStops(latestStops)
    }
  }

  func performBackgroundRefresh() async -> Bool {
    start()
    let active = liveActivities()
    guard let primary = active.first else {
      LiveActivityHandler.cancelBackgroundRefresh()
      WatchSessionManager.shared.updateLiveActivityStops([])
      return true
    }

    observeActivity(primary)
    recordLatestPushToken(from: primary)

    var stops = Array(primary.content.state.stops.prefix(4))
    guard !stops.isEmpty else {
      LiveActivityHandler.cancelBackgroundRefresh()
      WatchSessionManager.shared.updateLiveActivityStops([])
      return true
    }

    LiveActivityHandler.scheduleBackgroundRefreshIfNeeded()

    let refreshResult = await LiveActivityKmbFetcher.refreshDueStops(
      stops,
      now: Date(),
      minAgeSeconds: 10,
      maxStops: 4
    )
    guard !Task.isCancelled else { return false }

    if refreshResult.didAttemptFetch {
      stops = refreshResult.stops
      let latestUpdatedAt = stops.compactMap(\.updatedAt).max() ?? Date()
      let newState = BusEtaActivityAttributes.ContentState(
        stops: stops,
        updatedAt: latestUpdatedAt
      )
      let content = ActivityContent(
        state: newState,
        staleDate: newState.nextStaleDate(referenceNow: Date())
      )
      await primary.update(content)
      for extra in active.dropFirst() {
        await extra.end(nil, dismissalPolicy: .immediate)
      }
    }

    if !Task.isCancelled {
      if latestPushToken(for: primary) == nil {
        if let waitedToken = await waitForPushToken(of: primary, timeoutSeconds: 5) {
          storePushToken(waitedToken, for: primary.id)
        }
      }
      await registerWithBackendAndWait(activityId: primary.id, stops: stops, force: true)
      WatchSessionManager.shared.updateLiveActivityStops(stops)

      let stillActive = !liveActivities().isEmpty
      if !stillActive {
        LiveActivityHandler.cancelBackgroundRefresh()
      }
    }
    return !Task.isCancelled
  }

  /// Refreshes the active Live Activity on behalf of the Apple Watch app, optionally
  /// merging freshly fetched stops sent by the Watch (< 10s old) to avoid duplicate requests.
  func refreshLiveActivityFromWatch(watchFetchedStops: [TrackedStopEta]? = nil) async -> [TrackedStopEta] {
    start()
    let active = liveActivities()
    guard let primary = active.first else {
      WatchSessionManager.shared.updateLiveActivityStops([])
      return []
    }

    observeActivity(primary)
    recordLatestPushToken(from: primary)

    let currentStops = Array(primary.content.state.stops.prefix(4))
    guard !currentStops.isEmpty else {
      WatchSessionManager.shared.updateLiveActivityStops([])
      return []
    }

    let now = Date()
    let freshWatchMap: [String: TrackedStopEta] = Dictionary(
      uniqueKeysWithValues: (watchFetchedStops ?? []).compactMap { stop in
        guard !stop.hasError, !stop.loading, let updatedAt = stop.updatedAt,
          now.timeIntervalSince(updatedAt) < 10
        else {
          return nil
        }
        return (stop.key, stop)
      }
    )

    var stopsToFetch: [TrackedStopEta] = []
    for stop in currentStops {
      if freshWatchMap[stop.key] == nil {
        stopsToFetch.append(stop)
      }
    }

    let fetchedMap: [String: TrackedStopEta]
    if stopsToFetch.isEmpty {
      fetchedMap = [:]
    } else {
      let fetched = await LiveActivityKmbFetcher.refreshAllStops(stopsToFetch)
      fetchedMap = Dictionary(uniqueKeysWithValues: fetched.map { ($0.key, $0) })
    }

    let updatedStops = currentStops.map { existing in
      freshWatchMap[existing.key] ?? fetchedMap[existing.key] ?? existing
    }
    let latestUpdatedAt = updatedStops.compactMap(\.updatedAt).max() ?? Date()
    let newState = BusEtaActivityAttributes.ContentState(
      stops: updatedStops,
      updatedAt: latestUpdatedAt
    )
    let content = ActivityContent(
      state: newState,
      staleDate: newState.nextStaleDate(referenceNow: Date())
    )
    await primary.update(content)
    await registerWithBackendAndWait(activityId: primary.id, stops: updatedStops, force: true)
    WatchSessionManager.shared.updateLiveActivityStops(updatedStops)
    return updatedStops
  }

  /// Adds or removes a stop from the active Live Activity on behalf of the Apple Watch app.
  func toggleStopFromWatch(_ stop: TrackedStopEta) async -> WatchToggleResult {
    start()
    return await withCheckedContinuation { continuation in
      enqueueSerialized { [weak self] in
        guard let self else {
          continuation.resume(
            returning: WatchToggleResult(
              ok: false,
              action: "toggle",
              errorCode: "failed",
              stops: []
            )
          )
          return
        }

        let currentStops = self.currentLiveActivityStops()
        if currentStops.contains(where: { $0.key == stop.key }) {
          let nextStops = currentStops.filter { $0.key != stop.key }
          let updatedAt = nextStops.compactMap(\.updatedAt).max() ?? Date()
          let response = await self.performSyncStops(nextStops, updatedAt: updatedAt)
          let ok = (response["ok"] as? Bool) == true
          let finalStops = self.currentLiveActivityStops()
          if ok {
            if let primary = self.liveActivities().first {
              await self.registerWithBackendAndWait(
                activityId: primary.id,
                stops: finalStops,
                force: true
              )
            }
            self.broadcastStateObservers(activeKeys: finalStops.map(\.key))
          }
          continuation.resume(
            returning: WatchToggleResult(
              ok: ok,
              action: "removed",
              errorCode: ok ? nil : (response["errorCode"] as? String ?? "failed"),
              stops: finalStops
            )
          )
          return
        }

        if currentStops.count >= 4 {
          continuation.resume(
            returning: WatchToggleResult(
              ok: false,
              action: "add",
              errorCode: "limitReached",
              stops: currentStops
            )
          )
          return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
          continuation.resume(
            returning: WatchToggleResult(
              ok: false,
              action: "add",
              errorCode: "disabled",
              stops: currentStops
            )
          )
          return
        }

        let readyStop: TrackedStopEta
        if stop.updatedAt == nil || stop.needsRefresh(now: Date(), minAgeSeconds: 20) {
          let refreshed = await LiveActivityKmbFetcher.refreshAllStops([stop])
          readyStop = refreshed.first ?? stop
        } else {
          readyStop = stop
        }

        let nextStops = Array((currentStops + [readyStop]).prefix(4))
        let updatedAt = nextStops.compactMap(\.updatedAt).max() ?? Date()
        let response = await self.performSyncStops(nextStops, updatedAt: updatedAt)
        let ok = (response["ok"] as? Bool) == true
        let errorCode = response["errorCode"] as? String
        let finalStops = self.currentLiveActivityStops()

        if ok {
          self.withLock {
            self.pendingWatchStart = nil
          }
          if let primary = self.liveActivities().first {
            if self.latestPushToken(for: primary) == nil {
              if let waitedToken = await self.waitForPushToken(of: primary, timeoutSeconds: 5) {
                self.storePushToken(waitedToken, for: primary.id)
              }
            }
            await self.registerWithBackendAndWait(
              activityId: primary.id,
              stops: finalStops,
              force: true
            )
          }
          self.broadcastStateObservers(activeKeys: finalStops.map(\.key))
          continuation.resume(
            returning: WatchToggleResult(
              ok: true,
              action: "added",
              errorCode: nil,
              stops: finalStops
            )
          )
          return
        }

        if errorCode == "foregroundRequired" {
          self.withLock {
            self.pendingWatchStart = PendingWatchStart(stop: readyStop, requestedAt: Date())
          }
        }
        continuation.resume(
          returning: WatchToggleResult(
            ok: false,
            action: "add",
            errorCode: errorCode ?? "failed",
            stops: finalStops
          )
        )
      }
    }
  }

  private func enqueueSerialized(_ operation: @escaping () async -> Void) {
    withLock {
      let previous = pendingSyncTask
      pendingSyncTask = Task {
        await previous?.value
        await operation()
      }
    }
  }

  private func performSyncStops(_ stops: [TrackedStopEta], updatedAt: Date) async -> [String: Any] {
    let clampedStops = Array(stops.prefix(4))

    if clampedStops.isEmpty {
      await performEndAll()
      return [
        "ok": true,
        "activeCount": 0,
      ]
    }

    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      return [
        "ok": false,
        "errorCode": "disabled",
        "errorMessage": "Live Activities disabled",
      ]
    }

    let state = BusEtaActivityAttributes.ContentState(stops: clampedStops, updatedAt: updatedAt)
    let content = ActivityContent(
      state: state,
      staleDate: state.nextStaleDate(referenceNow: Date())
    )
    let expectedKeys = clampedStops.map(\.key)

    let existing = liveActivities()
    if let primary = existing.first {
      withLock {
        lastKnownActiveKeys = expectedKeys
      }
      await primary.update(content)
      observeActivity(primary)
      recordLatestPushToken(from: primary)
      scheduleRegistration(activityId: primary.id, stops: clampedStops, force: false)
      WatchSessionManager.shared.updateLiveActivityStops(clampedStops)
      for extra in existing.dropFirst() {
        await extra.end(nil, dismissalPolicy: .immediate)
        cancelObservers(for: extra.id)
        clearPushState(for: extra.id)
        let extraSessionId = sessionId(for: extra.id)
        Task { [weak self] in
          await self?.backendClient?.deleteSession(sessionId: extraSessionId)
        }
      }
      return [
        "ok": true,
        "activeCount": clampedStops.count,
      ]
    }

    do {
      withLock {
        lastKnownActiveKeys = expectedKeys
      }
      let activity = try Activity.request(
        attributes: BusEtaActivityAttributes(),
        content: content,
        pushType: .token
      )
      observeActivity(activity)
      recordLatestPushToken(from: activity)
      scheduleRegistration(activityId: activity.id, stops: clampedStops, force: true)
      WatchSessionManager.shared.updateLiveActivityStops(clampedStops)
      return [
        "ok": true,
        "activeCount": clampedStops.count,
      ]
    } catch let authError as ActivityAuthorizationError {
      let actualStops = currentLiveActivityStops()
      let actualKeys = actualStops.map(\.key)
      withLock {
        lastKnownActiveKeys = actualKeys
      }
      WatchSessionManager.shared.updateLiveActivityStops(actualStops)
      switch authError {
      case .visibility:
        return [
          "ok": false,
          "errorCode": "foregroundRequired",
          "errorMessage": authError.localizedDescription,
        ]
      case .denied:
        return [
          "ok": false,
          "errorCode": "disabled",
          "errorMessage": authError.localizedDescription,
        ]
      default:
        return [
          "ok": false,
          "errorCode": "failed",
          "errorMessage": authError.localizedDescription,
        ]
      }
    } catch {
      let actualStops = currentLiveActivityStops()
      let actualKeys = actualStops.map(\.key)
      withLock {
        lastKnownActiveKeys = actualKeys
      }
      WatchSessionManager.shared.updateLiveActivityStops(actualStops)
      return [
        "ok": false,
        "errorCode": "failed",
        "errorMessage": error.localizedDescription,
      ]
    }
  }

  private func performEndAll() async {
    withLock {
      lastKnownActiveKeys = []
    }
    let all = Activity<BusEtaActivityAttributes>.activities
    for activity in all {
      await activity.end(nil, dismissalPolicy: .immediate)
      cancelObservers(for: activity.id)
      clearPushState(for: activity.id)
      let sid = sessionId(for: activity.id)
      Task { [weak self] in
        await self?.backendClient?.deleteSession(sessionId: sid)
      }
    }
    stopPathMonitorIfNotNeeded()
    LiveActivityHandler.cancelBackgroundRefresh()
    WatchSessionManager.shared.updateLiveActivityStops([])
  }

  private func observeActivity(_ activity: Activity<BusEtaActivityAttributes>) {
    let activityId = activity.id
    let alreadyObserved = withLock { activityTasks[activityId] != nil }
    if alreadyObserved { return }

    let stateTask = Task { [weak self] in
      for await state in activity.activityStateUpdates {
        guard let self, !Task.isCancelled else { break }
        if state == .dismissed || state == .ended {
          self.cancelObservers(for: activityId)
          self.clearPushState(for: activityId)
          let sid = self.sessionId(for: activityId)
          Task { [weak self] in
            await self?.backendClient?.deleteSession(sessionId: sid)
          }
          self.stopPathMonitorIfNotNeeded()
          if self.liveActivities().isEmpty {
            LiveActivityHandler.cancelBackgroundRefresh()
          }
          self.notifyIfStateChanged()
          break
        }
      }
    }

    let contentTask = Task { [weak self] in
      for await _ in activity.contentUpdates {
        guard let self, !Task.isCancelled else { break }
        self.notifyIfStateChanged()
      }
    }

    let pushTokenTask = Task { [weak self] in
      guard let self else { return }
      if let initialToken = activity.pushToken {
        self.handlePushToken(initialToken, for: activity)
      }
      for await tokenData in activity.pushTokenUpdates {
        guard !Task.isCancelled else { break }
        self.handlePushToken(tokenData, for: activity)
      }
    }

    withLock {
      if activityTasks[activityId] == nil {
        activityTasks[activityId] = [stateTask, contentTask, pushTokenTask]
      } else {
        stateTask.cancel()
        contentTask.cancel()
        pushTokenTask.cancel()
      }
    }
  }

  private func recordLatestPushToken(from activity: Activity<BusEtaActivityAttributes>) {
    guard let tokenData = activity.pushToken else { return }
    let hexToken = Self.hexString(from: tokenData)
    storePushToken(hexToken, for: activity.id)
  }

  private func latestPushToken(for activity: Activity<BusEtaActivityAttributes>) -> String? {
    if let tokenData = activity.pushToken {
      let hexToken = Self.hexString(from: tokenData)
      if !hexToken.isEmpty {
        storePushToken(hexToken, for: activity.id)
        return hexToken
      }
    }
    return withLock { pushTokensByActivityId[activity.id] }
  }

  private func storePushToken(_ hexToken: String, for activityId: String) {
    guard !hexToken.isEmpty else { return }
    withLock {
      pushTokensByActivityId[activityId] = hexToken
    }
  }

  private func handlePushToken(
    _ tokenData: Data,
    for activity: Activity<BusEtaActivityAttributes>
  ) {
    let hexToken = Self.hexString(from: tokenData)
    guard !hexToken.isEmpty else { return }
    let changed = withLock { () -> Bool in
      let previous = pushTokensByActivityId[activity.id]
      pushTokensByActivityId[activity.id] = hexToken
      return previous != hexToken
    }
    let stops = Array(activity.content.state.stops.prefix(4))
    guard !stops.isEmpty else { return }
    scheduleRegistration(activityId: activity.id, stops: stops, force: changed)
  }

  private func waitForPushToken(
    of activity: Activity<BusEtaActivityAttributes>,
    timeoutSeconds: TimeInterval
  ) async -> String? {
    if let existing = latestPushToken(for: activity) {
      return existing
    }
    return await withTaskGroup(of: String?.self) { group in
      group.addTask {
        for await tokenData in activity.pushTokenUpdates {
          let hex = Self.hexString(from: tokenData)
          if !hex.isEmpty {
            return hex
          }
        }
        return nil
      }
      group.addTask {
        let ns = UInt64(max(0.1, timeoutSeconds) * 1_000_000_000.0)
        try? await Task.sleep(nanoseconds: ns)
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  private func scheduleRegistration(
    activityId: String,
    stops: [TrackedStopEta],
    minRefreshAge: TimeInterval = LiveActivityCoordinator.registrationRefreshAgeSeconds,
    force: Bool
  ) {
    guard backendClient != nil else { return }
    let clampedStops = Array(stops.prefix(4))
    guard !clampedStops.isEmpty else { return }

    let shouldSpawn: Bool = withLock {
      registrationGeneration += 1
      let existingForce = registrationDemands[activityId]?.force ?? false
      registrationDemands[activityId] = RegistrationDemand(
        stops: clampedStops,
        force: force || existingForce,
        generation: registrationGeneration
      )
      if registrationTasks[activityId] != nil {
        return false
      }
      registrationTasks[activityId] = Task { [weak self] in
        await self?.drainRegistrations(for: activityId, defaultMinRefreshAge: minRefreshAge)
      }
      return true
    }
    _ = shouldSpawn
  }

  private func registerWithBackendAndWait(
    activityId: String,
    stops: [TrackedStopEta],
    force: Bool
  ) async {
    scheduleRegistration(activityId: activityId, stops: stops, force: force)
    let task = withLock { registrationTasks[activityId] }
    await task?.value
  }

  private func drainRegistrations(for activityId: String, defaultMinRefreshAge: TimeInterval) async {
    guard let backendClient else {
      withLock {
        registrationDemands.removeValue(forKey: activityId)
        registrationTasks.removeValue(forKey: activityId)
      }
      return
    }

    while !Task.isCancelled {
      let step: (demand: RegistrationDemand, pushToken: String, stopsMeta: [StopMetaFingerprint])? = withLock {
        guard let demand = registrationDemands[activityId] else {
          registrationTasks.removeValue(forKey: activityId)
          return nil
        }
        guard let token = pushTokensByActivityId[activityId], !token.isEmpty else {
          registrationDemands.removeValue(forKey: activityId)
          registrationTasks.removeValue(forKey: activityId)
          return nil
        }
        let stopsMeta = demand.stops.map(StopMetaFingerprint.init)
        if !demand.force,
          let previous = lastRegisteredSnapshots[activityId],
          previous.pushToken == token,
          previous.stopsMeta == stopsMeta,
          Date().timeIntervalSince(previous.registeredAt) < defaultMinRefreshAge
        {
          registrationDemands.removeValue(forKey: activityId)
          registrationTasks.removeValue(forKey: activityId)
          return nil
        }
        registrationDemands.removeValue(forKey: activityId)
        return (demand, token, stopsMeta)
      }

      guard let step else { return }

      let sid = sessionId(for: activityId)
      let succeeded = await backendClient.upsertSession(
        sessionId: sid,
        pushToken: step.pushToken,
        stops: step.demand.stops
      )

      if succeeded {
        let now = Date()
        persistLastRegisteredAt(now, for: activityId)
        withLock {
          if pushTokensByActivityId[activityId] == step.pushToken {
            lastRegisteredSnapshots[activityId] = RegisteredSnapshot(
              pushToken: step.pushToken,
              stopsMeta: step.stopsMeta,
              registeredAt: now
            )
          }
          failedActivityIds.remove(activityId)
        }
        stopPathMonitorIfNotNeeded()
      } else {
        withLock {
          failedActivityIds.insert(activityId)
        }
        startPathMonitorIfNeeded()
      }
    }

    withLock {
      registrationTasks.removeValue(forKey: activityId)
    }
  }

  private func startPathMonitorIfNeeded() {
    let shouldStart = withLock { () -> Bool in
      if pathMonitor != nil || failedActivityIds.isEmpty {
        return false
      }
      let monitor = NWPathMonitor()
      pathMonitor = monitor
      monitor.pathUpdateHandler = { [weak self] path in
        guard let self, path.status == .satisfied else { return }
        self.retryFailedRegistrations()
      }
      monitor.start(queue: pathMonitorQueue)
      return true
    }
    _ = shouldStart
  }

  private func stopPathMonitorIfNotNeeded() {
    let monitorToCancel: NWPathMonitor? = withLock {
      guard failedActivityIds.isEmpty else { return nil }
      let monitor = pathMonitor
      pathMonitor = nil
      return monitor
    }
    monitorToCancel?.cancel()
  }

  private func retryFailedRegistrations() {
    let ids = withLock { Array(failedActivityIds) }
    guard !ids.isEmpty else {
      stopPathMonitorIfNotNeeded()
      return
    }
    let activeById = Dictionary(uniqueKeysWithValues: liveActivities().map { ($0.id, $0) })
    for id in ids {
      guard let activity = activeById[id] else {
        withLock { failedActivityIds.remove(id) }
        continue
      }
      recordLatestPushToken(from: activity)
      let stops = Array(activity.content.state.stops.prefix(4))
      guard !stops.isEmpty else {
        withLock { failedActivityIds.remove(id) }
        continue
      }
      scheduleRegistration(activityId: id, stops: stops, force: true)
    }
    stopPathMonitorIfNotNeeded()
  }

  private func clearPushState(for activityId: String) {
    let taskToCancel: Task<Void, Never>? = withLock {
      pushTokensByActivityId.removeValue(forKey: activityId)
      lastRegisteredSnapshots.removeValue(forKey: activityId)
      registrationDemands.removeValue(forKey: activityId)
      failedActivityIds.remove(activityId)
      return registrationTasks.removeValue(forKey: activityId)
    }
    taskToCancel?.cancel()
    UserDefaults.standard.removeObject(forKey: Self.lastRegisteredAtDefaultsPrefix + activityId)
  }

  private func lastRegisteredAt(for activityId: String) -> Date? {
    if let snapshot = withLock({ lastRegisteredSnapshots[activityId] }) {
      return snapshot.registeredAt
    }
    let timestamp = UserDefaults.standard.double(forKey: Self.lastRegisteredAtDefaultsPrefix + activityId)
    guard timestamp > 0 else { return nil }
    return Date(timeIntervalSince1970: timestamp)
  }

  private func persistLastRegisteredAt(_ date: Date, for activityId: String) {
    UserDefaults.standard.set(
      date.timeIntervalSince1970,
      forKey: Self.lastRegisteredAtDefaultsPrefix + activityId
    )
  }

  private func sessionId(for activityId: String) -> String {
    if UUID(uuidString: activityId) != nil {
      return activityId.lowercased()
    }
    let defaultsKey = Self.sessionIdDefaultsPrefix + activityId
    if let stored = UserDefaults.standard.string(forKey: defaultsKey),
      UUID(uuidString: stored) != nil
    {
      return stored.lowercased()
    }
    let generated = UUID().uuidString.lowercased()
    UserDefaults.standard.set(generated, forKey: defaultsKey)
    return generated
  }

  private static func hexString(from data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
  }

  private func cancelObservers(for activityId: String) {
    let tasks = withLock {
      activityTasks.removeValue(forKey: activityId)
    }
    tasks?.forEach { $0.cancel() }
  }

  private func broadcastStateObservers(activeKeys: [String]) {
    let observers = withLock { () -> [([String]) -> Void] in
      lastKnownActiveKeys = activeKeys
      return Array(stateObservers.values)
    }
    for observer in observers {
      observer(activeKeys)
    }
  }

  private func notifyIfStateChanged() {
    let currentStops = currentLiveActivityStops()
    let currentKeys = currentStops.map(\.key)
    WatchSessionManager.shared.updateLiveActivityStops(currentStops)

    let observersToNotify: [([String]) -> Void]? = withLock {
      if lastKnownActiveKeys == currentKeys {
        return nil
      }
      lastKnownActiveKeys = currentKeys
      return Array(stateObservers.values)
    }
    if let observersToNotify {
      for observer in observersToNotify {
        observer(currentKeys)
      }
    }
  }

  private func withLock<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }
}

import ActivityKit
import BackgroundTasks
import Flutter
import Foundation

final class LiveActivityHandler {
  static let backgroundRefreshTaskIdentifier = "com.ttdyce.plan0.liveActivityRefresh"

  private static let channelName = "plan0/live_activity"
  private static let deepLinkLock = NSLock()
  private static weak var activeHandler: LiveActivityHandler?
  private static var pendingOpenStop: [String: Any]?
  private static var isDartReady = false

  private let channel: FlutterMethodChannel
  private var managerBox: AnyObject?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)

    Self.deepLinkLock.lock()
    Self.activeHandler = self
    Self.isDartReady = false
    Self.deepLinkLock.unlock()

    if #available(iOS 16.2, *) {
      let manager = LiveActivityManager { [weak channel] activeStopKeys in
        DispatchQueue.main.async {
          channel?.invokeMethod(
            "onStateChanged",
            arguments: ["activeStopKeys": activeStopKeys]
          )
        }
      }
      managerBox = manager
      manager.startObservingExistingActivities()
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

    if #available(iOS 16.2, *), let manager = managerBox as? LiveActivityManager {
      manager.stopObserving()
    }
  }

  @discardableResult
  static func handleIncomingURL(_ url: URL) -> Bool {
    guard #available(iOS 16.2, *),
      let payload = TrackedStopEta.parseDeepLinkPayload(from: url)
    else {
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
    let active = Activity<BusEtaActivityAttributes>.activities.filter {
      $0.activityState == .active || $0.activityState == .stale
    }
    guard !active.isEmpty else {
      cancelBackgroundRefresh()
      return
    }

    let request = BGAppRefreshTaskRequest(identifier: backgroundRefreshTaskIdentifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 30)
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
    deepLinkLock.lock()
    let manager = activeHandler?.managerBox as? LiveActivityManager
    deepLinkLock.unlock()
    manager?.refreshBackendRegistrationsForForeground()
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

    let active = Activity<BusEtaActivityAttributes>.activities.filter {
      $0.activityState == .active || $0.activityState == .stale
    }
    guard let primary = active.first else {
      cancelBackgroundRefresh()
      completeOnce(true)
      return
    }

    let stops = Array(primary.content.state.stops.prefix(4))
    guard !stops.isEmpty else {
      cancelBackgroundRefresh()
      completeOnce(true)
      return
    }

    scheduleBackgroundRefreshIfNeeded()

    let workTask = Task {
      let now = Date()
      let refreshResult = await LiveActivityKmbFetcher.refreshDueStops(stops, now: now)
      guard !Task.isCancelled else { return }

      if refreshResult.didAttemptFetch {
        let updatedStops = refreshResult.stops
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
        for extra in active.dropFirst() {
          await extra.end(nil, dismissalPolicy: .immediate)
        }
      }

      if !Task.isCancelled {
        let stillActive = Activity<BusEtaActivityAttributes>.activities.contains {
          $0.activityState == .active || $0.activityState == .stale
        }
        if !stillActive {
          cancelBackgroundRefresh()
        }
        completeOnce(true)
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
      if #available(iOS 16.2, *), let manager = managerBox as? LiveActivityManager {
        result(manager.getStatus())
      } else {
        result([
          "supported": false,
          "enabled": false,
          "activeStopKeys": [String](),
          "stops": [[String: Any]](),
        ])
      }

    case "syncStops":
      guard #available(iOS 16.2, *), let manager = managerBox as? LiveActivityManager else {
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

      manager.syncStops(parsedStops, updatedAt: updatedAt) { response in
        DispatchQueue.main.async {
          result(response)
        }
      }

    case "endAll":
      guard #available(iOS 16.2, *), let manager = managerBox as? LiveActivityManager else {
        result(nil)
        return
      }
      manager.endAll {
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
  private let apiHost: String
  private let apiKey: String
  private let apnsEnvironment: String
  private let session: URLSession

  private init(apiHost: String, apiKey: String) {
    self.apiHost = apiHost
    self.apiKey = apiKey
    self.apnsEnvironment = Self.detectApnsEnvironment()

    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.urlCache = nil
    config.timeoutIntervalForRequest = 12
    config.timeoutIntervalForResource = 15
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

  static func fromBundle() -> LiveActivityPushBackendClient? {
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

  func upsertSession(
    sessionId: String,
    pushToken: String,
    stops: [TrackedStopEta],
    ttlMinutes: Int = 20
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

    let bodyObject: [String: Any] = [
      "pushToken": pushToken.lowercased(),
      "apnsEnvironment": apnsEnvironment,
      "stops": stopPayloads,
      "ttlMinutes": ttlMinutes,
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
      if (200...299).contains(httpResponse.statusCode) {
        NSLog(
          "Plan 0: Live Activity PUT succeeded (HTTP %d, session=%@, apns=%@, stops=%d)",
          httpResponse.statusCode,
          sessionId,
          apnsEnvironment,
          stopPayloads.count
        )
        return true
      }
      let message = String(data: data, encoding: .utf8) ?? ""
      NSLog(
        "Plan 0: Live Activity PUT failed (HTTP %d): %@",
        httpResponse.statusCode,
        message
      )
      return false
    } catch {
      NSLog("Plan 0: Live Activity PUT network error: %@", error.localizedDescription)
      return false
    }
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
private final class LiveActivityManager {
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

  private static let sessionIdDefaultsPrefix = "plan0.liveActivity.sessionId."
  private static let registrationRefreshAgeSeconds: TimeInterval = 5 * 60
  private static let foregroundRefreshMinAgeSeconds: TimeInterval = 30

  private let onStateChanged: ([String]) -> Void
  private let backendClient = LiveActivityPushBackendClient.fromBundle()

  private let lock = NSLock()
  private var activityTasks: [String: [Task<Void, Never>]] = [:]
  private var pushTokensByActivityId: [String: String] = [:]
  private var lastRegisteredSnapshots: [String: RegisteredSnapshot] = [:]
  private var inFlightRegistrations: [String: (pushToken: String, stopsMeta: [StopMetaFingerprint])] = [:]
  private var activityUpdatesTask: Task<Void, Never>?
  private var pendingSyncTask: Task<Void, Never>?
  private var lastKnownActiveKeys: [String]?

  init(onStateChanged: @escaping ([String]) -> Void) {
    self.onStateChanged = onStateChanged
  }

  func startObservingExistingActivities() {
    for activity in liveActivities() {
      observeActivity(activity)
    }
    let initialKeys = currentActiveStopKeys()
    withLock {
      lastKnownActiveKeys = initialKeys
    }

    let streamTask = Task { [weak self] in
      for await activity in Activity<BusEtaActivityAttributes>.activityUpdates {
        guard let self, !Task.isCancelled else { break }
        self.observeActivity(activity)
        self.notifyIfActiveKeysChanged()
      }
    }
    withLock {
      activityUpdatesTask?.cancel()
      activityUpdatesTask = streamTask
    }
  }

  func stopObserving() {
    let tasksToCancel: [Task<Void, Never>] = withLock {
      let allActivityTasks = activityTasks.values.flatMap { $0 }
      activityTasks.removeAll()
      let streamTask = activityUpdatesTask
      activityUpdatesTask = nil
      let syncTask = pendingSyncTask
      pendingSyncTask = nil
      return allActivityTasks + [streamTask, syncTask].compactMap { $0 }
    }
    for task in tasksToCancel {
      task.cancel()
    }
  }

  func getStatus() -> [String: Any] {
    let active = liveActivities()
    for activity in active {
      observeActivity(activity)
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
    enqueueSerialized { [weak self] in
      guard let self else {
        completion([
          "ok": false,
          "errorCode": "failed",
          "errorMessage": "Handler deallocated",
        ])
        return
      }
      let response = await self.performSyncStops(stops, updatedAt: updatedAt)
      completion(response)
    }
  }

  func endAll(completion: @escaping () -> Void) {
    enqueueSerialized { [weak self] in
      guard let self else {
        completion()
        return
      }
      await self.performEndAll()
      completion()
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
      if let tokenData = primary.pushToken {
        let hexToken = Self.hexString(from: tokenData)
        withLock {
          if pushTokensByActivityId[primary.id] == nil {
            pushTokensByActivityId[primary.id] = hexToken
          }
        }
      }
      Task { [weak self] in
        await self?.registerWithBackendIfNeeded(activityId: primary.id, stops: clampedStops)
      }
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
      if let tokenData = activity.pushToken {
        await handlePushToken(tokenData, for: activity)
      }
      return [
        "ok": true,
        "activeCount": clampedStops.count,
      ]
    } catch {
      let actualKeys = currentActiveStopKeys()
      withLock {
        lastKnownActiveKeys = actualKeys
      }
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
    LiveActivityHandler.cancelBackgroundRefresh()
  }

  private func liveActivities() -> [Activity<BusEtaActivityAttributes>] {
    Activity<BusEtaActivityAttributes>.activities.filter {
      $0.activityState == .active || $0.activityState == .stale
    }
  }

  private func currentActiveStopKeys() -> [String] {
    liveActivities().first?.content.state.stops.map(\.key) ?? []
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
          if self.liveActivities().isEmpty {
            LiveActivityHandler.cancelBackgroundRefresh()
          }
          self.notifyIfActiveKeysChanged()
          break
        }
      }
    }

    let contentTask = Task { [weak self] in
      for await _ in activity.contentUpdates {
        guard let self, !Task.isCancelled else { break }
        self.notifyIfActiveKeysChanged()
      }
    }

    let pushTokenTask = Task { [weak self] in
      guard let self else { return }
      if let initialToken = activity.pushToken {
        await self.handlePushToken(initialToken, for: activity)
      }
      for await tokenData in activity.pushTokenUpdates {
        guard !Task.isCancelled else { break }
        await self.handlePushToken(tokenData, for: activity)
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

  private func handlePushToken(
    _ tokenData: Data,
    for activity: Activity<BusEtaActivityAttributes>
  ) async {
    let hexToken = Self.hexString(from: tokenData)
    guard !hexToken.isEmpty else { return }
    withLock {
      pushTokensByActivityId[activity.id] = hexToken
    }
    let stops = Array(activity.content.state.stops.prefix(4))
    await registerWithBackendIfNeeded(activityId: activity.id, stops: stops)
  }

  func refreshBackendRegistrationsForForeground() {
    for activity in liveActivities() {
      observeActivity(activity)
      if let tokenData = activity.pushToken {
        let hexToken = Self.hexString(from: tokenData)
        if !hexToken.isEmpty {
          withLock {
            if pushTokensByActivityId[activity.id] == nil {
              pushTokensByActivityId[activity.id] = hexToken
            }
          }
        }
      }
      let stops = Array(activity.content.state.stops.prefix(4))
      guard !stops.isEmpty else { continue }
      Task { [weak self] in
        await self?.registerWithBackendIfNeeded(
          activityId: activity.id,
          stops: stops,
          minRefreshAge: Self.foregroundRefreshMinAgeSeconds
        )
      }
    }
  }

  private func registerWithBackendIfNeeded(
    activityId: String,
    stops: [TrackedStopEta],
    minRefreshAge: TimeInterval = LiveActivityManager.registrationRefreshAgeSeconds
  ) async {
    guard let backendClient else { return }
    let clampedStops = Array(stops.prefix(4))
    guard !clampedStops.isEmpty else { return }

    let stopsMeta = clampedStops.map(StopMetaFingerprint.init)
    let now = Date()
    let pushToken: String? = withLock {
      guard let token = pushTokensByActivityId[activityId], !token.isEmpty else {
        return nil
      }
      if let inFlight = inFlightRegistrations[activityId],
        inFlight.pushToken == token,
        inFlight.stopsMeta == stopsMeta
      {
        return nil
      }
      if let previous = lastRegisteredSnapshots[activityId],
        previous.pushToken == token,
        previous.stopsMeta == stopsMeta,
        now.timeIntervalSince(previous.registeredAt) < minRefreshAge
      {
        return nil
      }
      inFlightRegistrations[activityId] = (pushToken: token, stopsMeta: stopsMeta)
      return token
    }
    guard let pushToken else { return }

    defer {
      withLock {
        if let inFlight = inFlightRegistrations[activityId],
          inFlight.pushToken == pushToken,
          inFlight.stopsMeta == stopsMeta
        {
          inFlightRegistrations.removeValue(forKey: activityId)
        }
      }
    }

    let sid = sessionId(for: activityId)
    let succeeded = await backendClient.upsertSession(
      sessionId: sid,
      pushToken: pushToken,
      stops: clampedStops
    )
    if succeeded {
      withLock {
        if pushTokensByActivityId[activityId] == pushToken {
          lastRegisteredSnapshots[activityId] = RegisteredSnapshot(
            pushToken: pushToken,
            stopsMeta: stopsMeta,
            registeredAt: Date()
          )
        }
      }
    }
  }

  private func clearPushState(for activityId: String) {
    withLock {
      pushTokensByActivityId.removeValue(forKey: activityId)
      lastRegisteredSnapshots.removeValue(forKey: activityId)
      inFlightRegistrations.removeValue(forKey: activityId)
    }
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

  private func notifyIfActiveKeysChanged() {
    let currentKeys = currentActiveStopKeys()
    let shouldNotify: Bool = withLock {
      if lastKnownActiveKeys == currentKeys {
        return false
      }
      lastKnownActiveKeys = currentKeys
      return true
    }
    if shouldNotify {
      onStateChanged(currentKeys)
    }
  }

  private func withLock<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }
}

import Foundation
import WatchConnectivity
import WatchKit

enum WatchTab: Int, Hashable {
  case liveActivity = 0
  case pinned = 1
}

struct WatchAlertMessage: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

@MainActor
final class WatchEtaStore: NSObject, ObservableObject {
  private static let liveStopsDefaultsKey = "plan0.watch.cachedLiveStops.v1"
  private static let pinnedStopsDefaultsKey = "plan0.watch.cachedPinnedStops.v1"

  @Published var liveActivityStops: [TrackedStopEta]
  @Published var pinnedStops: [TrackedStopEta]
  @Published var selectedTab: WatchTab
  @Published var isRefreshingLive = false
  @Published var isRefreshingPinned = false
  @Published var isPhoneReachable = false
  @Published var togglingStopKey: String?
  @Published var statusAlert: WatchAlertMessage?
  @Published var now = Date()

  private var isActive = false
  private var timer: Timer?
  private var liveRefreshTask: Task<Void, Never>?
  private var pinnedRefreshTask: Task<Void, Never>?

  var isCurrentTabRefreshing: Bool {
    selectedTab == .liveActivity ? isRefreshingLive : isRefreshingPinned
  }

  var currentStops: [TrackedStopEta] {
    selectedTab == .liveActivity ? liveActivityStops : pinnedStops
  }

  override init() {
    let cachedLive = Self.loadStops(forKey: Self.liveStopsDefaultsKey)
    let cachedPinned = Self.loadStops(forKey: Self.pinnedStopsDefaultsKey)
    self.liveActivityStops = cachedLive
    self.pinnedStops = cachedPinned
    self.selectedTab = cachedLive.isEmpty ? .pinned : .liveActivity
    super.init()

    if WCSession.isSupported() {
      let session = WCSession.default
      session.delegate = self
      session.activate()
      isPhoneReachable = session.isReachable
      ingestContext(session.receivedApplicationContext)
    }
  }

  func setActive(_ active: Bool) {
    guard isActive != active else { return }
    isActive = active
    if active {
      now = Date()
      startTimer()
      requestSyncFromPhone(notifyHaptic: false)
      refreshDueStopsOnCurrentTab()
    } else {
      stopTimer()
    }
  }

  func handleLiveActivityLaunch() {
    selectedTab = .liveActivity
    refreshCurrentTab(fromUserAction: false)
  }

  func handleOpenURL(_ url: URL) {
    guard url.scheme?.lowercased() == "plan0" else { return }
    let host = url.host?.lowercased()
    if host == "live-activity" || host == "stop" {
      handleLiveActivityLaunch()
    }
  }

  func isInLiveActivity(_ stop: TrackedStopEta) -> Bool {
    liveActivityStops.contains { $0.key == stop.key }
  }

  func toggleLiveActivity(for stop: TrackedStopEta) {
    guard togglingStopKey == nil else { return }

    guard WCSession.isSupported() else {
      WKInterfaceDevice.current().play(.failure)
      statusAlert = WatchAlertMessage(
        title: "未能連線至 iPhone",
        message: "請確認 iPhone 在附近並已開啟藍牙後再試。"
      )
      return
    }

    let session = WCSession.default
    guard session.activationState == .activated, session.isReachable else {
      WKInterfaceDevice.current().play(.failure)
      statusAlert = WatchAlertMessage(
        title: "未能連線至 iPhone",
        message: "請確認 iPhone 在附近並已開啟藍牙後再試。"
      )
      return
    }

    if !isInLiveActivity(stop) && liveActivityStops.count >= 4 {
      WKInterfaceDevice.current().play(.failure)
      statusAlert = WatchAlertMessage(
        title: "即時動態上限",
        message: "最多同時追蹤 4 個巴士站，請先移除其中一個。"
      )
      return
    }

    guard let data = try? JSONEncoder().encode(stop) else {
      WKInterfaceDevice.current().play(.failure)
      statusAlert = WatchAlertMessage(
        title: "未能更新即時動態",
        message: "請確認 iPhone 連線正常後再試。"
      )
      return
    }

    togglingStopKey = stop.key
    WKInterfaceDevice.current().play(.click)

    let message: [String: Any] = [
      "action": "toggleLiveActivityStop",
      WatchSyncPayload.messageKey: data,
    ]
    session.sendMessage(
      message,
      replyHandler: { [weak self] reply in
        guard let self else { return }
        Task { @MainActor in
          self.togglingStopKey = nil
          self.ingestContext(reply, autoSwitchToLive: false)

          let ok = (reply["ok"] as? Bool) == true
          let action = reply["action"] as? String
          let errorCode = reply["errorCode"] as? String
          if ok {
            if action == "removed" {
              WKInterfaceDevice.current().play(.directionDown)
            } else {
              WKInterfaceDevice.current().play(.success)
            }
            return
          }

          switch errorCode {
          case "foregroundRequired":
            WKInterfaceDevice.current().play(.notification)
            self.statusAlert = WatchAlertMessage(
              title: "請開啟 iPhone Plan 0",
              message: "iOS 規定首次啟動即時動態時需先開啟 iPhone 上的 Plan 0，開啟後將自動加入；啟動後即可直接於手錶加減站點。"
            )
          case "limitReached":
            WKInterfaceDevice.current().play(.failure)
            self.statusAlert = WatchAlertMessage(
              title: "即時動態上限",
              message: "最多同時追蹤 4 個巴士站，請先移除其中一個。"
            )
          case "disabled":
            WKInterfaceDevice.current().play(.failure)
            self.statusAlert = WatchAlertMessage(
              title: "即時動態已停用",
              message: "請於 iPhone「設定」為 Plan 0 開啟即時動態。"
            )
          default:
            WKInterfaceDevice.current().play(.failure)
            self.statusAlert = WatchAlertMessage(
              title: "未能更新即時動態",
              message: "請確認 iPhone 連線正常後再試。"
            )
          }
        }
      },
      errorHandler: { [weak self] error in
        NSLog("Plan 0 Watch: toggleLiveActivityStop failed: %@", error.localizedDescription)
        guard let self else { return }
        Task { @MainActor in
          self.togglingStopKey = nil
          WKInterfaceDevice.current().play(.failure)
          self.statusAlert = WatchAlertMessage(
            title: "未能連線至 iPhone",
            message: "請確認 iPhone 在附近並已開啟藍牙後再試。"
          )
        }
      }
    )
  }

  func refreshCurrentTab(fromUserAction: Bool = true) {
    if fromUserAction {
      WKInterfaceDevice.current().play(.click)
    }

    switch selectedTab {
    case .liveActivity:
      refreshLiveStops(forceAll: true, fromUserAction: fromUserAction, syncWithPhone: true)
    case .pinned:
      refreshPinnedStops(forceAll: true, fromUserAction: fromUserAction)
      if !liveActivityStops.isEmpty {
        refreshLiveStops(forceAll: false, fromUserAction: false, syncWithPhone: false)
      }
      if pinnedStops.isEmpty {
        requestSyncFromPhone(notifyHaptic: fromUserAction)
      }
    }
  }

  func refreshTab(_ tab: WatchTab) async {
    switch tab {
    case .liveActivity:
      await performRefreshLive(forceAll: true, fromUserAction: true, syncWithPhone: true)
    case .pinned:
      await performRefreshPinned(forceAll: true, fromUserAction: true)
    }
  }

  private func refreshDueStopsOnCurrentTab() {
    switch selectedTab {
    case .liveActivity:
      if !liveActivityStops.isEmpty {
        refreshLiveStops(forceAll: false, fromUserAction: false, syncWithPhone: false)
      }
    case .pinned:
      if !pinnedStops.isEmpty {
        refreshPinnedStops(forceAll: false, fromUserAction: false)
      }
    }
  }

  private func refreshLiveStops(forceAll: Bool, fromUserAction: Bool, syncWithPhone: Bool) {
    if isRefreshingLive { return }
    liveRefreshTask?.cancel()
    liveRefreshTask = Task { [weak self] in
      await self?.performRefreshLive(
        forceAll: forceAll,
        fromUserAction: fromUserAction,
        syncWithPhone: syncWithPhone
      )
    }
  }

  private func refreshPinnedStops(forceAll: Bool, fromUserAction: Bool) {
    if isRefreshingPinned { return }
    pinnedRefreshTask?.cancel()
    pinnedRefreshTask = Task { [weak self] in
      await self?.performRefreshPinned(forceAll: forceAll, fromUserAction: fromUserAction)
    }
  }

  private func performRefreshLive(forceAll: Bool, fromUserAction: Bool, syncWithPhone: Bool) async {
    if liveActivityStops.isEmpty {
      if syncWithPhone {
        requestSyncFromPhone(notifyHaptic: fromUserAction)
      }
      return
    }

    if !forceAll {
      let anyDue = liveActivityStops.contains { $0.needsRefresh(now: Date(), minAgeSeconds: 30) }
      if !anyDue { return }
    }

    isRefreshingLive = true
    defer { isRefreshingLive = false }

    let targetStops = liveActivityStops
    let refreshed: [TrackedStopEta]
    if forceAll {
      refreshed = await LiveActivityKmbFetcher.refreshAllStops(targetStops)
    } else {
      let result = await LiveActivityKmbFetcher.refreshDueStops(
        targetStops,
        now: Date(),
        minAgeSeconds: 30,
        maxStops: nil
      )
      guard result.didAttemptFetch else { return }
      refreshed = result.stops
    }

    guard !Task.isCancelled else { return }
    let merged = Self.mergePreservingFresher(incoming: refreshed, existing: liveActivityStops)
    liveActivityStops = merged
    Self.saveStops(merged, forKey: Self.liveStopsDefaultsKey)
    now = Date()

    if syncWithPhone {
      sendLiveActivityRefreshToPhone(withFetchedStops: merged)
    }

    if fromUserAction {
      let hadError = merged.contains(where: \.hasError)
      WKInterfaceDevice.current().play(hadError ? .failure : .success)
    }
  }

  private func performRefreshPinned(forceAll: Bool, fromUserAction: Bool) async {
    if pinnedStops.isEmpty {
      requestSyncFromPhone(notifyHaptic: fromUserAction)
      return
    }

    if !forceAll {
      let anyDue = pinnedStops.contains { $0.needsRefresh(now: Date(), minAgeSeconds: 30) }
      if !anyDue { return }
    }

    isRefreshingPinned = true
    defer { isRefreshingPinned = false }

    let targetStops = pinnedStops
    let refreshed: [TrackedStopEta]
    if forceAll {
      refreshed = await LiveActivityKmbFetcher.refreshAllStops(targetStops)
    } else {
      let result = await LiveActivityKmbFetcher.refreshDueStops(
        targetStops,
        now: Date(),
        minAgeSeconds: 30,
        maxStops: nil
      )
      guard result.didAttemptFetch else { return }
      refreshed = result.stops
    }

    guard !Task.isCancelled else { return }
    let merged = Self.mergePreservingFresher(incoming: refreshed, existing: pinnedStops)
    pinnedStops = merged
    Self.saveStops(merged, forKey: Self.pinnedStopsDefaultsKey)
    now = Date()

    if fromUserAction {
      let hadError = merged.contains(where: \.hasError)
      WKInterfaceDevice.current().play(hadError ? .failure : .success)
    }
  }

  private func requestSyncFromPhone(notifyHaptic: Bool) {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated, session.isReachable else { return }

    session.sendMessage(
      ["action": "requestSync"],
      replyHandler: { [weak self] reply in
        guard let self else { return }
        Task { @MainActor in
          self.ingestContext(reply)
          self.refreshDueStopsOnCurrentTab()
          if notifyHaptic {
            WKInterfaceDevice.current().play(.success)
          }
        }
      },
      errorHandler: { error in
        NSLog("Plan 0 Watch: requestSync failed: %@", error.localizedDescription)
        if notifyHaptic {
          Task { @MainActor in
            WKInterfaceDevice.current().play(.failure)
          }
        }
      }
    )
  }

  private func sendLiveActivityRefreshToPhone(withFetchedStops stops: [TrackedStopEta]) {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated, session.isReachable else { return }

    var message: [String: Any] = ["action": "refreshLiveActivity"]
    if let data = try? JSONEncoder().encode(stops) {
      message[WatchSyncPayload.messageKey] = data
    }

    session.sendMessage(
      message,
      replyHandler: { [weak self] reply in
        guard let self else { return }
        Task { @MainActor in
          self.ingestContext(reply)
        }
      },
      errorHandler: { error in
        NSLog("Plan 0 Watch: refreshLiveActivity relay failed: %@", error.localizedDescription)
      }
    )
  }

  private func ingestContext(_ dictionary: [String: Any], autoSwitchToLive: Bool = true) {
    guard let data = dictionary[WatchSyncPayload.messageKey] as? Data,
      let payload = try? JSONDecoder().decode(WatchSyncPayload.self, from: data)
    else {
      return
    }
    applySyncPayload(payload, autoSwitchToLive: autoSwitchToLive)
  }

  private func applySyncPayload(_ payload: WatchSyncPayload, autoSwitchToLive: Bool = true) {
    let wasLiveEmpty = liveActivityStops.isEmpty
    let mergedLive = Self.mergePreservingFresher(
      incoming: payload.liveActivityStops,
      existing: liveActivityStops
    )
    let mergedPinned = Self.mergePreservingFresher(
      incoming: payload.pinnedStops,
      existing: pinnedStops
    )

    liveActivityStops = mergedLive
    pinnedStops = mergedPinned
    Self.saveStops(mergedLive, forKey: Self.liveStopsDefaultsKey)
    Self.saveStops(mergedPinned, forKey: Self.pinnedStopsDefaultsKey)

    if autoSwitchToLive && wasLiveEmpty && !mergedLive.isEmpty {
      selectedTab = .liveActivity
    } else if mergedLive.isEmpty && selectedTab == .liveActivity && !mergedPinned.isEmpty {
      selectedTab = .pinned
    }

    now = Date()
    if isActive {
      refreshDueStopsOnCurrentTab()
    }
  }

  private func startTimer() {
    stopTimer()
    timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      guard let self else { return }
      Task { @MainActor in
        self.now = Date()
        self.refreshDueStopsOnCurrentTab()
      }
    }
  }

  private func stopTimer() {
    timer?.invalidate()
    timer = nil
  }

  private static func mergePreservingFresher(
    incoming: [TrackedStopEta],
    existing: [TrackedStopEta]
  ) -> [TrackedStopEta] {
    let existingByKey = Dictionary(existing.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    return incoming.map { stop in
      guard let prev = existingByKey[stop.key] else {
        return stop
      }
      let prevUpdated = prev.updatedAtMs
      let nextUpdated = stop.updatedAtMs
      if let prevUpdated, nextUpdated == nil || prevUpdated > nextUpdated! {
        return TrackedStopEta(
          key: stop.key,
          routeNumber: stop.routeNumber,
          directionCode: stop.directionCode,
          serviceType: stop.serviceType,
          sequence: stop.sequence,
          stopId: stop.stopId,
          destination: stop.destination,
          stopName: stop.stopName,
          stopCode: stop.stopCode,
          company: prev.company,
          etaTimestampsMs: prev.etaTimestampsMs,
          remark: prev.remark,
          hasError: prev.hasError,
          updatedAtMs: prevUpdated,
          freshnessStage: prev.freshnessStage,
          isLoading: false
        )
      }
      if stop.etaTimestampsMs.isEmpty && !prev.etaTimestampsMs.isEmpty && stop.updatedAtMs == nil {
        return TrackedStopEta(
          key: stop.key,
          routeNumber: stop.routeNumber,
          directionCode: stop.directionCode,
          serviceType: stop.serviceType,
          sequence: stop.sequence,
          stopId: stop.stopId,
          destination: stop.destination,
          stopName: stop.stopName,
          stopCode: stop.stopCode,
          company: prev.company,
          etaTimestampsMs: prev.etaTimestampsMs,
          remark: prev.remark,
          hasError: prev.hasError,
          updatedAtMs: prev.updatedAtMs,
          freshnessStage: prev.freshnessStage,
          isLoading: false
        )
      }
      return stop
    }
  }

  private static func loadStops(forKey key: String) -> [TrackedStopEta] {
    guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
    return (try? JSONDecoder().decode([TrackedStopEta].self, from: data)) ?? []
  }

  private static func saveStops(_ stops: [TrackedStopEta], forKey key: String) {
    guard let data = try? JSONEncoder().encode(stops) else { return }
    UserDefaults.standard.set(data, forKey: key)
  }
}

extension WatchEtaStore: WCSessionDelegate {
  nonisolated func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      NSLog("Plan 0 Watch: WCSession activation error: %@", error.localizedDescription)
      return
    }
    let context = session.receivedApplicationContext
    let reachable = session.isReachable
    Task { @MainActor in
      self.isPhoneReachable = reachable
      self.ingestContext(context)
      if self.isActive && reachable {
        self.requestSyncFromPhone(notifyHaptic: false)
      }
    }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    let reachable = session.isReachable
    Task { @MainActor in
      self.isPhoneReachable = reachable
      if self.isActive && reachable {
        self.requestSyncFromPhone(notifyHaptic: false)
      }
    }
  }

  nonisolated func session(
    _ session: WCSession,
    didReceiveApplicationContext applicationContext: [String: Any]
  ) {
    Task { @MainActor in
      self.ingestContext(applicationContext)
    }
  }

  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    Task { @MainActor in
      self.ingestContext(message)
    }
  }
}

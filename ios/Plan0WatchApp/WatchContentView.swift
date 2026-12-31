import SwiftUI

private enum WatchFreshnessStage {
  case pending
  case fresh
  case warm
  case stale

  static func evaluate(stop: TrackedStopEta, now: Date) -> WatchFreshnessStage {
    if stop.loading { return .pending }
    if stop.hasError { return .stale }
    guard let updatedAt = stop.updatedAt else { return .pending }
    let age = max(0, Int(now.timeIntervalSince(updatedAt)))
    if age >= 18 { return .stale }
    if age < 9 { return .fresh }
    return .warm
  }
}

private enum WatchPalette {
  static let kmbRed = Color(red: 220.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0)
  static let lwbOrange = Color(red: 234.0 / 255.0, green: 88.0 / 255.0, blue: 12.0 / 255.0)
  static let pending = Color(red: 107.0 / 255.0, green: 114.0 / 255.0, blue: 128.0 / 255.0)
  static let fresh = Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0)
  static let warm = Color(red: 251.0 / 255.0, green: 191.0 / 255.0, blue: 36.0 / 255.0)
  static let stale = Color(red: 248.0 / 255.0, green: 113.0 / 255.0, blue: 113.0 / 255.0)

  static func accent(for stop: TrackedStopEta) -> Color {
    stop.isLwb ? lwbOrange : kmbRed
  }

  static func dot(_ stage: WatchFreshnessStage) -> Color {
    switch stage {
    case .pending: return pending
    case .fresh: return fresh
    case .warm: return warm
    case .stale: return stale
    }
  }
}

private enum WatchHongKongClock {
  static let formatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
    f.dateFormat = "HH:mm"
    return f
  }()

  static func format(_ date: Date) -> String {
    formatter.string(from: date)
  }
}

struct WatchContentView: View {
  @ObservedObject var store: WatchEtaStore

  var body: some View {
    let liveStopKeys = Set(store.liveActivityStops.map(\.key))
    NavigationStack {
      TabView(selection: $store.selectedTab) {
        WatchStopListView(
          stops: store.liveActivityStops,
          now: store.now,
          emptyTitle: "未有即時動態",
          emptyMessage: "在常用站點點選路線加入即時動態，或在 iPhone Plan 0 開始追蹤。",
          emptyActionTitle: "查看常用站點",
          onEmptyAction: { store.selectedTab = .pinned },
          onRefresh: { await store.refreshTab(.liveActivity) },
          onRemoveStop: { store.toggleLiveActivity(for: $0) }
        )
        .tag(WatchTab.liveActivity)

        WatchStopListView(
          stops: store.pinnedStops,
          now: store.now,
          emptyTitle: "未有常用站點",
          emptyMessage: "請在 iPhone Plan 0 置頂常用站點，將自動同步至此。",
          emptyActionTitle: nil,
          onEmptyAction: nil,
          onRefresh: { await store.refreshTab(.pinned) },
          liveActivityStopKeys: liveStopKeys,
          togglingStopKey: store.togglingStopKey,
          onTapStop: { store.toggleLiveActivity(for: $0) }
        )
        .tag(WatchTab.pinned)
      }
      .tabViewStyle(.page)
      .navigationTitle(store.selectedTab == .liveActivity ? "即時動態" : "常用站點")
      .toolbar {
        ToolbarItem(placement: .bottomBar) {
          Button {
            store.refreshCurrentTab(fromUserAction: true)
          } label: {
            HStack(spacing: 5) {
              if store.isCurrentTabRefreshing {
                ProgressView()
                  .progressViewStyle(.circular)
                  .tint(.white)
                  .scaleEffect(0.8)
              } else {
                Image(systemName: "arrow.clockwise")
                  .font(.system(size: 13, weight: .semibold))
              }
              Text(store.isCurrentTabRefreshing ? "更新中…" : "更新")
                .font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .tint(WatchPalette.kmbRed)
          .handGestureShortcut(.primaryAction)
        }
      }
      .alert(item: $store.statusAlert) { alert in
        Alert(
          title: Text(alert.title),
          message: Text(alert.message),
          dismissButton: .default(Text("好"))
        )
      }
    }
  }
}

private struct WatchStopListView: View {
  let stops: [TrackedStopEta]
  let now: Date
  let emptyTitle: String
  let emptyMessage: String
  let emptyActionTitle: String?
  let onEmptyAction: (() -> Void)?
  let onRefresh: () async -> Void
  var liveActivityStopKeys: Set<String> = []
  var togglingStopKey: String?
  var onTapStop: ((TrackedStopEta) -> Void)?
  var onRemoveStop: ((TrackedStopEta) -> Void)?

  private var latestUpdatedAt: Date? {
    stops.compactMap(\.updatedAt).max()
  }

  var body: some View {
    if stops.isEmpty {
      ScrollView {
        VStack(spacing: 8) {
          Image(systemName: "bus.fill")
            .font(.system(size: 24))
            .foregroundStyle(WatchPalette.kmbRed.opacity(0.9))
            .padding(.top, 8)
          Text(emptyTitle)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
          Text(emptyMessage)
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.7))
            .multilineTextAlignment(.center)
          if let emptyActionTitle, let onEmptyAction {
            Button(emptyActionTitle, action: onEmptyAction)
              .font(.system(size: 12, weight: .semibold))
              .buttonStyle(.bordered)
              .padding(.top, 4)
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
      }
      .refreshable {
        await onRefresh()
      }
    } else {
      List {
        HStack(spacing: 6) {
          Text("\(stops.count) 個站點")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.65))
          Spacer()
          if let latestUpdatedAt {
            HStack(spacing: 2.5) {
              Image(systemName: "clock")
                .font(.system(size: 9))
              Text(WatchHongKongClock.format(latestUpdatedAt))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.6))
          }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 2, trailing: 4))

        ForEach(stops) { stop in
          let card = WatchStopCardView(
            stop: stop,
            now: now,
            showLiveBadge: onTapStop != nil,
            isLiveTracked: liveActivityStopKeys.contains(stop.key),
            isToggling: togglingStopKey == stop.key
          )
          Group {
            if let onTapStop {
              Button {
                onTapStop(stop)
              } label: {
                card
              }
              .buttonStyle(.plain)
            } else {
              card
            }
          }
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets(top: 2, leading: 2, bottom: 4, trailing: 2))
          .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let onRemoveStop {
              Button(role: .destructive) {
                onRemoveStop(stop)
              } label: {
                Label("移除", systemImage: "xmark.circle.fill")
              }
            }
          }
        }
      }
      .listStyle(.plain)
      .refreshable {
        await onRefresh()
      }
    }
  }
}

private struct WatchStopCardView: View {
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  let stop: TrackedStopEta
  let now: Date
  var showLiveBadge = false
  var isLiveTracked = false
  var isToggling = false

  private var secondaryLine: String? {
    let ref = max(now, stop.updatedAt ?? now)
    let subsequent = stop.secondaryEtaMinutes(relativeTo: ref)
    let remark = stop.remark.trimmingCharacters(in: .whitespacesAndNewlines)
    if !remark.isEmpty && !subsequent.isEmpty {
      let list = subsequent.map(String.init).joined(separator: "、")
      return "\(remark) · \(list) 分"
    }
    if !subsequent.isEmpty {
      let list = subsequent.map(String.init).joined(separator: "、")
      return "\(list) 分"
    }
    return remark.isEmpty ? nil : remark
  }

  var body: some View {
    let accent = WatchPalette.accent(for: stop)
    let referenceDate = max(now, stop.updatedAt ?? now)
    let minutes = stop.primaryEtaMinutes(relativeTo: referenceDate)
    let isInitialLoading = stop.updatedAt == nil && !stop.hasError && stop.etaTimestampsMs.isEmpty
    let isLoading = stop.loading || isInitialLoading
    let stage = WatchFreshnessStage.evaluate(stop: stop, now: now)
    let showRing = minutes != nil || stop.hasError || isLoading

    HStack(spacing: 0) {
      Rectangle()
        .fill(accent.opacity(isLuminanceReduced ? 0.72 : 1.0))
        .frame(width: 3)

      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .center, spacing: 4) {
          Text(stop.routeNumber)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, 5)
            .frame(minWidth: 32, minHeight: 19, maxHeight: 19)
            .background(accent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .layoutPriority(1)

          if isToggling {
            ProgressView()
              .progressViewStyle(.circular)
              .tint(.white)
              .scaleEffect(0.65)
              .frame(width: 14, height: 14)
          } else if showLiveBadge && isLiveTracked {
            Image(systemName: "dot.radiowaves.left.and.right")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(WatchPalette.fresh)
          }

          Spacer(minLength: 4)

          HStack(spacing: 3.5) {
            if showRing {
              WatchFreshnessRing(
                updatedAt: stop.updatedAt,
                stage: stage,
                isLoading: isLoading,
                hasError: stop.hasError,
                now: now,
                size: 12
              )
            }
            if let minutes {
              Text("\(minutes) 分鐘")
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText(value: Double(minutes)))
                .animation(.snappy, value: minutes)
            } else if isLoading {
              Text("載入中…")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
            } else if stop.hasError {
              Text("未能更新")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(WatchPalette.stale)
                .lineLimit(1)
            } else {
              Text("--")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            }
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(Color.white.opacity(0.14), in: Capsule())
          .layoutPriority(1)
        }

        HStack(spacing: 4) {
          Text(stop.stopName)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.95))
            .lineLimit(1)

          if let code = stop.stopCode, !code.isEmpty {
            Text(code)
              .font(.system(size: 9, weight: .semibold, design: .monospaced))
              .foregroundStyle(.white.opacity(0.75))
              .lineLimit(1)
              .padding(.horizontal, 3.5)
              .padding(.vertical, 0.5)
              .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 3.5))
          }
        }

        HStack(spacing: 4) {
          Text("往 \(stop.destination)")
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(.white.opacity(0.68))
            .lineLimit(1)

          Spacer(minLength: 4)

          if let secondaryLine {
            Text(secondaryLine)
              .font(.system(size: 10, weight: .medium))
              .monospacedDigit()
              .foregroundStyle(.white.opacity(0.68))
              .lineLimit(1)
              .layoutPriority(1)
          }
        }
      }
      .padding(.leading, 7)
      .padding(.trailing, 7)
      .padding(.vertical, 6)
    }
    .background(Color.white.opacity(isLuminanceReduced ? 0.05 : 0.11))
    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(
          showLiveBadge && isLiveTracked
            ? WatchPalette.fresh.opacity(isLuminanceReduced ? 0.35 : 0.65)
            : Color.white.opacity(isLuminanceReduced ? 0.08 : 0.16),
          lineWidth: showLiveBadge && isLiveTracked ? 1.0 : 0.75
        )
    )
  }
}

private struct WatchFreshnessRing: View {
  private static let refreshIntervalSeconds: TimeInterval = 30

  let updatedAt: Date?
  let stage: WatchFreshnessStage
  let isLoading: Bool
  let hasError: Bool
  let now: Date
  let size: CGFloat

  var body: some View {
    let strokeWidth = max(1.5, size * 0.17)
    if isLoading || updatedAt == nil {
      ProgressView()
        .progressViewStyle(.circular)
        .tint(WatchPalette.pending)
        .scaleEffect(size / 22.0)
        .frame(width: size, height: size)
    } else if hasError {
      Circle()
        .stroke(WatchPalette.stale.opacity(0.9), lineWidth: strokeWidth)
        .frame(width: size - strokeWidth, height: size - strokeWidth)
        .frame(width: size, height: size)
    } else if let updatedAt {
      let elapsed = now.timeIntervalSince(updatedAt)
      let remainingFraction = max(0, min(1, 1.0 - (elapsed / Self.refreshIntervalSeconds)))
      let color = WatchPalette.dot(stage)
      ZStack {
        Circle()
          .stroke(color.opacity(0.24), lineWidth: strokeWidth)
        Circle()
          .trim(from: 0, to: remainingFraction > 0 ? remainingFraction : 1)
          .stroke(
            color.opacity(remainingFraction > 0 ? 1.0 : 0.65),
            style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
          )
          .rotationEffect(.degrees(-90))
      }
      .frame(width: size - strokeWidth, height: size - strokeWidth)
      .frame(width: size, height: size)
    }
  }
}

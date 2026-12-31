import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Design Tokens & Freshness

private enum EtaFreshnessStage: Int, Comparable {
  case pending = 0
  case fresh = 1
  case warm = 2
  case stale = 3

  static func < (lhs: EtaFreshnessStage, rhs: EtaFreshnessStage) -> Bool {
    lhs.rawValue < rhs.rawValue
  }

  static func fromReported(_ raw: String?) -> EtaFreshnessStage? {
    switch raw {
    case "pending":
      return .pending
    case "fresh":
      return .fresh
    case "warm":
      return .warm
    case "stale":
      return .stale
    default:
      return nil
    }
  }

  static func evaluate(
    stop: TrackedStopEta,
    earliestUpdatedAt: Date?,
    referenceNow: Date,
    isStale: Bool
  ) -> EtaFreshnessStage {
    if stop.loading {
      return .pending
    }
    if stop.hasError {
      return .stale
    }
    guard let stopUpdatedAt = stop.updatedAt else {
      return .pending
    }
    let ageSeconds = max(0, Int(referenceNow.timeIntervalSince(stopUpdatedAt)))
    let computed: EtaFreshnessStage
    if ageSeconds >= 18 {
      computed = .stale
    } else if isStale && (ageSeconds >= 17 || (earliestUpdatedAt.map { stopUpdatedAt <= $0 } ?? false)) {
      computed = .stale
    } else if ageSeconds < 9 {
      computed = .fresh
    } else {
      computed = .warm
    }
    if let reported = fromReported(stop.freshnessStage), reported != .pending, reported > computed {
      return reported
    }
    return computed
  }
}

private enum Plan0Colors {
  static let kmbRedLight = Color(red: 214.0 / 255.0, green: 40.0 / 255.0, blue: 40.0 / 255.0)
  static let kmbRedDark = Color(red: 220.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0)
  static let lwbOrangeLight = Color(red: 217.0 / 255.0, green: 72.0 / 255.0, blue: 15.0 / 255.0)
  static let lwbOrangeDark = Color(red: 234.0 / 255.0, green: 88.0 / 255.0, blue: 12.0 / 255.0)

  static let freshnessPendingLight = Color(red: 156.0 / 255.0, green: 163.0 / 255.0, blue: 175.0 / 255.0)
  static let freshnessPendingDark = Color(red: 107.0 / 255.0, green: 114.0 / 255.0, blue: 128.0 / 255.0)
  static let freshnessFreshLight = Color(red: 22.0 / 255.0, green: 163.0 / 255.0, blue: 74.0 / 255.0)
  static let freshnessFreshDark = Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0)
  static let freshnessWarmLight = Color(red: 217.0 / 255.0, green: 119.0 / 255.0, blue: 6.0 / 255.0)
  static let freshnessWarmDark = Color(red: 251.0 / 255.0, green: 191.0 / 255.0, blue: 36.0 / 255.0)
  static let freshnessStaleLight = Color(red: 220.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0)
  static let freshnessStaleDark = Color(red: 248.0 / 255.0, green: 113.0 / 255.0, blue: 113.0 / 255.0)

  static func operatorAccent(for stop: TrackedStopEta, isDark: Bool) -> Color {
    if stop.isLwb {
      return isDark ? lwbOrangeDark : lwbOrangeLight
    }
    return isDark ? kmbRedDark : kmbRedLight
  }

  static func freshnessDot(_ stage: EtaFreshnessStage, isDark: Bool) -> Color {
    switch stage {
    case .pending:
      return isDark ? freshnessPendingDark : freshnessPendingLight
    case .fresh:
      return isDark ? freshnessFreshDark : freshnessFreshLight
    case .warm:
      return isDark ? freshnessWarmDark : freshnessWarmLight
    case .stale:
      return isDark ? freshnessStaleDark : freshnessStaleLight
    }
  }

  static func cardFill(isDark: Bool, isIsland: Bool) -> Color {
    if isIsland {
      return Color.white.opacity(0.10)
    }
    return isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.76)
  }

  static func cardBorder(isDark: Bool, isIsland: Bool) -> Color {
    if isIsland {
      return Color.white.opacity(0.16)
    }
    return isDark
      ? Color.white.opacity(0.14)
      : Color(red: 229.0 / 255.0, green: 231.0 / 255.0, blue: 235.0 / 255.0)
  }

  static func pillFill(isDark: Bool, isIsland: Bool) -> Color {
    if isIsland {
      return Color.white.opacity(0.14)
    }
    return isDark
      ? Color.white.opacity(0.12)
      : Color(red: 243.0 / 255.0, green: 244.0 / 255.0, blue: 246.0 / 255.0)
  }
}

private enum HongKongClock {
  static func format(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
  }
}

private func formatSecondaryArrivalText(
  stop: TrackedStopEta,
  fallbackUpdatedAt: Date
) -> String? {
  let referenceDate = max(Date(), stop.updatedAt ?? fallbackUpdatedAt)
  let subsequent = stop.secondaryEtaMinutes(relativeTo: referenceDate)
  let trimmedRemark = stop.remark.trimmingCharacters(in: .whitespacesAndNewlines)

  if !trimmedRemark.isEmpty && !subsequent.isEmpty {
    let list = subsequent.map(String.init).joined(separator: "、")
    return "\(trimmedRemark) · \(list) 分鐘"
  }
  if !subsequent.isEmpty {
    let list = subsequent.map(String.init).joined(separator: "、")
    return "\(list) 分鐘"
  }
  if !trimmedRemark.isEmpty {
    return trimmedRemark
  }
  return nil
}

// MARK: - Widget Configuration

struct BusEtaLiveActivityWidget: Widget {
  var body: some WidgetConfiguration {
    makeBusEtaActivityConfiguration()
  }
}

@available(iOS 18.0, *)
struct BusEtaLiveActivityWatchWidget: Widget {
  var body: some WidgetConfiguration {
    makeBusEtaActivityConfiguration()
      .supplementalActivityFamilies([.small])
  }
}

private func makeBusEtaActivityConfiguration() -> ActivityConfiguration<BusEtaActivityAttributes> {
  ActivityConfiguration(for: BusEtaActivityAttributes.self) { context in
    Group {
      if #available(iOS 18.0, *) {
        AdaptiveLiveActivityView(
          state: context.state,
          isStale: context.isStale
        )
      } else {
        LockScreenLiveActivityView(
          state: context.state,
          isStale: context.isStale
        )
        .widgetURL(context.state.primaryStop?.deepLinkURL)
        .activityBackgroundTint(Color(UIColor.systemBackground).opacity(0.84))
        .activitySystemActionForegroundColor(.primary)
      }
    }
  } dynamicIsland: { context in
    let primaryStop = context.state.primaryStop
    let keylineColor = primaryStop.map { Plan0Colors.operatorAccent(for: $0, isDark: true) }
      ?? Plan0Colors.kmbRedDark

    return DynamicIsland {
      DynamicIslandExpandedRegion(.trailing) {
        LastUpdatedLabel(date: context.state.updatedAt, isDarkSurface: true)
          .padding(.trailing, 2)
      }

      DynamicIslandExpandedRegion(.bottom) {
        ExpandedIslandContentView(
          state: context.state,
          isStale: context.isStale
        )
        .padding(.top, context.state.stops.count >= 3 ? 0 : 2)
      }
    } compactLeading: {
      CompactLeadingView(
        primaryStop: primaryStop,
        totalCount: context.state.stops.count
      )
    } compactTrailing: {
      CompactTrailingView(
        state: context.state,
        primaryStop: primaryStop,
        isStale: context.isStale
      )
    } minimal: {
      MinimalIslandView(primaryStop: primaryStop)
    }
    .widgetURL(primaryStop?.deepLinkURL)
    .keylineTint(keylineColor)
  }
}

@available(iOS 18.0, *)
private struct AdaptiveLiveActivityView: View {
  @Environment(\.activityFamily) private var activityFamily

  let state: BusEtaActivityAttributes.ContentState
  let isStale: Bool

  var body: some View {
    switch activityFamily {
    case .small:
      WatchSmartStackLiveActivityView(
        state: state,
        isStale: isStale
      )
      .widgetURL(URL(string: "plan0://live-activity"))
      .activityBackgroundTint(Color.black.opacity(0.82))
      .activitySystemActionForegroundColor(.white)
    default:
      LockScreenLiveActivityView(
        state: state,
        isStale: isStale
      )
      .widgetURL(state.primaryStop?.deepLinkURL)
      .activityBackgroundTint(Color(UIColor.systemBackground).opacity(0.84))
      .activitySystemActionForegroundColor(.primary)
    }
  }
}

// MARK: - Apple Watch Smart Stack (.small)

@available(iOS 18.0, *)
private struct WatchSmartStackLiveActivityView: View {
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  let state: BusEtaActivityAttributes.ContentState
  let isStale: Bool

  private var stops: [TrackedStopEta] {
    Array(state.stops.prefix(4))
  }

  var body: some View {
    switch stops.count {
    case 0:
      Text("未有追蹤巴士站")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.75))
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 8)

    case 1:
      WatchSingleStopCardView(
        stop: stops[0],
        fallbackUpdatedAt: state.updatedAt,
        earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
        isStale: isStale,
        isLuminanceReduced: isLuminanceReduced
      )
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 6)
      .padding(.vertical, 5)

    default:
      WatchTwoByTwoGridView(
        stops: stops,
        fallbackUpdatedAt: state.updatedAt,
        earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
        isStale: isStale,
        isLuminanceReduced: isLuminanceReduced
      )
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, stops.count >= 3 ? 2.5 : 4)
      .padding(.vertical, stops.count >= 3 ? 1.5 : 4)
    }
  }
}

@available(iOS 18.0, *)
private struct WatchSingleStopCardView: View {
  let stop: TrackedStopEta
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let isLuminanceReduced: Bool

  var body: some View {
    let accent = Plan0Colors.operatorAccent(for: stop, isDark: true)
    let secondaryLine = formatSecondaryArrivalText(stop: stop, fallbackUpdatedAt: fallbackUpdatedAt)

    HStack(spacing: 0) {
      RoundedRectangle(cornerRadius: 2, style: .continuous)
        .fill(accent.opacity(isLuminanceReduced ? 0.78 : 1.0))
        .frame(width: 4)

      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .center, spacing: 4) {
          RoutePill(
            routeNumber: stop.routeNumber,
            accent: accent,
            fontSize: 15,
            minWidth: 40,
            height: 24,
            cornerRadius: 6,
            horizontalPadding: 5
          )
          .layoutPriority(1)

          Spacer(minLength: 4)

          FreshnessEtaPill(
            stop: stop,
            fallbackUpdatedAt: fallbackUpdatedAt,
            earliestUpdatedAt: earliestUpdatedAt,
            isStale: isStale,
            isDark: true,
            isIsland: true,
            fontSize: 20,
            fallbackFontSize: 14.5,
            ringSize: 14,
            horizontalPadding: 8.5,
            verticalPadding: 3
          )
          .layoutPriority(1)
        }

        Text("往 \(stop.destination)")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(.white)
          .lineLimit(1)
          .minimumScaleFactor(0.85)

        HStack(alignment: .center, spacing: 4) {
          Text(stop.stopName)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.82))
            .lineLimit(1)

          Spacer(minLength: 4)

          if let secondaryLine {
            Text(secondaryLine)
              .font(.system(size: 11, weight: .medium))
              .monospacedDigit()
              .foregroundStyle(.white.opacity(0.72))
              .lineLimit(1)
              .rollingNumericTextTransition(text: secondaryLine)
              .layoutPriority(1)
          } else {
            LastUpdatedLabel(
              date: stop.updatedAt ?? fallbackUpdatedAt,
              isDarkSurface: true
            )
            .layoutPriority(1)
          }
        }
      }
      .padding(.leading, 7)
      .padding(.trailing, 2)
      .padding(.vertical, 1)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

@available(iOS 18.0, *)
private struct WatchTwoByTwoGridView: View {
  let stops: [TrackedStopEta]
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let isLuminanceReduced: Bool

  var body: some View {
    let isCompact = stops.count >= 3
    let columnSpacing: CGFloat = isCompact ? 3 : 4
    let rowSpacing: CGFloat = isCompact ? 2 : 2.5

    VStack(spacing: rowSpacing) {
      HStack(alignment: .top, spacing: columnSpacing) {
        WatchMiniEtaCardTile(
          stop: stops[0],
          fallbackUpdatedAt: fallbackUpdatedAt,
          earliestUpdatedAt: earliestUpdatedAt,
          isStale: isStale,
          compact: isCompact,
          isLuminanceReduced: isLuminanceReduced
        )
        WatchMiniEtaCardTile(
          stop: stops[1],
          fallbackUpdatedAt: fallbackUpdatedAt,
          earliestUpdatedAt: earliestUpdatedAt,
          isStale: isStale,
          compact: isCompact,
          isLuminanceReduced: isLuminanceReduced
        )
      }
      .fixedSize(horizontal: false, vertical: true)

      if stops.count >= 3 {
        HStack(alignment: .top, spacing: columnSpacing) {
          WatchMiniEtaCardTile(
            stop: stops[2],
            fallbackUpdatedAt: fallbackUpdatedAt,
            earliestUpdatedAt: earliestUpdatedAt,
            isStale: isStale,
            compact: true,
            isLuminanceReduced: isLuminanceReduced
          )
          if stops.count >= 4 {
            WatchMiniEtaCardTile(
              stop: stops[3],
              fallbackUpdatedAt: fallbackUpdatedAt,
              earliestUpdatedAt: earliestUpdatedAt,
              isStale: isStale,
              compact: true,
              isLuminanceReduced: isLuminanceReduced
            )
          } else {
            Color.clear
              .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 1)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

@available(iOS 18.0, *)
private struct WatchMiniEtaCardTile: View {
  let stop: TrackedStopEta
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let compact: Bool
  let isLuminanceReduced: Bool

  var body: some View {
    let accent = Plan0Colors.operatorAccent(for: stop, isDark: true)
    let cornerRadius: CGFloat = compact ? 8 : 10
    let cardFill = Color.white.opacity(isLuminanceReduced ? 0.04 : 0.11)
    let cardBorder = Color.white.opacity(isLuminanceReduced ? 0.10 : 0.17)

    HStack(spacing: 0) {
      Rectangle()
        .fill(accent.opacity(isLuminanceReduced ? 0.78 : 1.0))
        .frame(width: compact ? 2.5 : 3)

      VStack(alignment: .leading, spacing: compact ? 1 : 2.5) {
        HStack(alignment: .center, spacing: 3) {
          RoutePill(
            routeNumber: stop.routeNumber,
            accent: accent,
            fontSize: compact ? 10 : 12,
            minWidth: compact ? 24 : 28,
            height: compact ? 14 : 18,
            cornerRadius: compact ? 3.5 : 4.5,
            horizontalPadding: compact ? 3 : 4
          )
          .layoutPriority(1)

          Text(stop.stopName)
            .font(.system(size: compact ? 10 : 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)
        }

        WatchCompactFreshnessEta(
          stop: stop,
          fallbackUpdatedAt: fallbackUpdatedAt,
          earliestUpdatedAt: earliestUpdatedAt,
          isStale: isStale,
          fontSize: compact ? 13.5 : 16.5,
          fallbackFontSize: compact ? 10.5 : 12.5,
          ringSize: compact ? 10.5 : 12,
          showPill: true,
          horizontalPadding: compact ? 4 : 6,
          verticalPadding: compact ? 1 : 2,
          showNextEtaNumber: true
        )
        .layoutPriority(1)

        if !compact {
          Text("往 \(stop.destination)")
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(.white.opacity(0.72))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, compact ? 3 : 4.5)
      .padding(.vertical, compact ? 1.5 : 3.5)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(cardFill)
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .strokeBorder(cardBorder, lineWidth: 0.75)
    )
  }
}

@available(iOS 18.0, *)
private struct WatchCompactFreshnessEta: View {
  let stop: TrackedStopEta
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let fontSize: CGFloat
  let fallbackFontSize: CGFloat
  let ringSize: CGFloat
  var showPill: Bool = false
  var horizontalPadding: CGFloat = 5
  var verticalPadding: CGFloat = 1.5
  var showNextEtaNumber: Bool = false

  var body: some View {
    let referenceDate = max(Date(), stop.updatedAt ?? fallbackUpdatedAt)
    let minutes = stop.primaryEtaMinutes(relativeTo: referenceDate)
    let nextEtaMinutes = showNextEtaNumber
      ? stop.secondaryEtaMinutes(relativeTo: referenceDate).first
      : nil
    let isInitialLoading = stop.updatedAt == nil && !stop.hasError && stop.etaTimestampsMs.isEmpty
    let isLoading = stop.loading || isInitialLoading
    let stage = EtaFreshnessStage.evaluate(
      stop: stop,
      earliestUpdatedAt: earliestUpdatedAt,
      referenceNow: Date(),
      isStale: isStale
    )
    let showFreshnessIndicator = minutes != nil || stop.hasError || isLoading

    let content = HStack(alignment: .center, spacing: 3) {
      if showFreshnessIndicator {
        FreshnessCircularRing(
          updatedAt: stop.updatedAt,
          stage: stage,
          isLoading: isLoading,
          hasError: stop.hasError,
          isDark: true,
          size: ringSize
        )
      }

      if let minutes {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          Text("\(minutes) 分")
            .font(.system(size: fontSize, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .rollingNumericTransition(value: Double(minutes))
          if let nextEtaMinutes {
            Text("\(nextEtaMinutes)")
              .font(.system(size: max(9.5, fontSize * 0.74), weight: .semibold))
              .monospacedDigit()
              .foregroundStyle(.white.opacity(0.68))
              .lineLimit(1)
              .minimumScaleFactor(0.75)
              .rollingNumericTransition(value: Double(nextEtaMinutes))
          }
        }
      } else if isLoading {
        Text("…")
          .font(.system(size: fallbackFontSize, weight: .bold))
          .foregroundStyle(.white.opacity(0.75))
          .lineLimit(1)
      } else if stop.hasError {
        Text("--")
          .font(.system(size: fallbackFontSize, weight: .bold))
          .foregroundStyle(.white.opacity(0.85))
          .lineLimit(1)
      } else {
        Text("--")
          .font(.system(size: fontSize, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(.white.opacity(0.65))
          .lineLimit(1)
      }
    }

    if showPill {
      content
        .frame(maxWidth: .infinity)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background(Color.white.opacity(0.14), in: Capsule())
    } else {
      content
    }
  }
}

// MARK: - Lock Screen / Notification Center

private struct LockScreenLiveActivityView: View {
  @Environment(\.colorScheme) private var colorScheme

  let state: BusEtaActivityAttributes.ContentState
  let isStale: Bool

  private var isDark: Bool {
    colorScheme == .dark
  }

  private var stops: [TrackedStopEta] {
    Array(state.stops.prefix(4))
  }

  var body: some View {
    let topPadding: CGFloat = stops.count >= 3 ? 6 : 10
    let bottomPadding: CGFloat = stops.count >= 3 ? 5 : 8
    let footerSpacing: CGFloat = stops.count >= 3 ? 3 : 5

    VStack(alignment: .trailing, spacing: footerSpacing) {
      switch stops.count {
      case 0:
        Text("未有追蹤巴士站")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .center)
          .padding(.vertical, 8)

      case 1:
        SingleStopCardView(
          stop: stops[0],
          fallbackUpdatedAt: state.updatedAt,
          earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
          isStale: isStale,
          isDark: isDark,
          isIsland: false
        )

      default:
        TwoByTwoGridView(
          stops: stops,
          fallbackUpdatedAt: state.updatedAt,
          earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
          isStale: isStale,
          isDark: isDark,
          isIsland: false
        )
      }

      if !stops.isEmpty {
        LastUpdatedLabel(date: state.updatedAt, isDarkSurface: isDark)
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, topPadding)
    .padding(.bottom, bottomPadding)
  }
}

// MARK: - Single Full-Width ETA Card (1 Stop)

private struct SingleStopCardView: View {
  let stop: TrackedStopEta
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let isDark: Bool
  let isIsland: Bool

  var body: some View {
    let accent = Plan0Colors.operatorAccent(for: stop, isDark: isDark)
    let primaryText: Color = isIsland ? .white : .primary
    let secondaryText: Color = isIsland ? .white.opacity(0.70) : .secondary
    let secondaryLine = formatSecondaryArrivalText(stop: stop, fallbackUpdatedAt: fallbackUpdatedAt)

    OptionalLink(url: stop.deepLinkURL) {
      HStack(spacing: 0) {
        Rectangle()
          .fill(accent)
          .frame(width: 4)

        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .center, spacing: 6) {
            RoutePill(
              routeNumber: stop.routeNumber,
              accent: accent,
              fontSize: 15,
              minWidth: 46,
              height: 23,
              cornerRadius: 6
            )
            .layoutPriority(1)

            Text("往 \(stop.destination)")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(primaryText)
              .lineLimit(1)

            Spacer(minLength: 6)

            FreshnessEtaPill(
              stop: stop,
              fallbackUpdatedAt: fallbackUpdatedAt,
              earliestUpdatedAt: earliestUpdatedAt,
              isStale: isStale,
              isDark: isDark,
              isIsland: isIsland,
              fontSize: 16,
              fallbackFontSize: 13,
              ringSize: 13.5,
              horizontalPadding: 8,
              verticalPadding: 3.5
            )
            .layoutPriority(1)
          }

          HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 4) {
              Text(stop.stopName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(secondaryText)
                .lineLimit(1)
              if let code = stop.stopCode, !code.isEmpty {
                Text(code)
                  .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                  .foregroundStyle(secondaryText)
                  .lineLimit(1)
                  .padding(.horizontal, 4)
                  .padding(.vertical, 1)
                  .background(
                    (isIsland ? Color.white : Color.primary).opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 4)
                  )
              }
            }

            Spacer(minLength: 4)

            if let secondaryLine {
              Text(secondaryLine)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
                .rollingNumericTextTransition(text: secondaryLine)
                .layoutPriority(1)
            }
          }
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
      }
      .fixedSize(horizontal: false, vertical: true)
      .background(Plan0Colors.cardFill(isDark: isDark, isIsland: isIsland))
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(Plan0Colors.cardBorder(isDark: isDark, isIsland: isIsland), lineWidth: 0.75)
      )
      .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
  }
}

// MARK: - 2×2 Mini ETA Card Grid (2, 3, or 4 Stops)

private struct TwoByTwoGridView: View {
  let stops: [TrackedStopEta]
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let isDark: Bool
  let isIsland: Bool

  var body: some View {
    let isCompact = stops.count >= 3
    let columnSpacing: CGFloat = isCompact ? 5 : 8
    let rowSpacing: CGFloat = isCompact ? (isIsland ? 3.5 : 4) : 6

    VStack(spacing: rowSpacing) {
      HStack(alignment: .top, spacing: columnSpacing) {
        MiniEtaCardTile(
          stop: stops[0],
          fallbackUpdatedAt: fallbackUpdatedAt,
          earliestUpdatedAt: earliestUpdatedAt,
          isStale: isStale,
          compact: isCompact,
          isDark: isDark,
          isIsland: isIsland
        )
        MiniEtaCardTile(
          stop: stops[1],
          fallbackUpdatedAt: fallbackUpdatedAt,
          earliestUpdatedAt: earliestUpdatedAt,
          isStale: isStale,
          compact: isCompact,
          isDark: isDark,
          isIsland: isIsland
        )
      }
      .fixedSize(horizontal: false, vertical: true)

      if stops.count >= 3 {
        HStack(alignment: .top, spacing: columnSpacing) {
          MiniEtaCardTile(
            stop: stops[2],
            fallbackUpdatedAt: fallbackUpdatedAt,
            earliestUpdatedAt: earliestUpdatedAt,
            isStale: isStale,
            compact: true,
            isDark: isDark,
            isIsland: isIsland
          )
          if stops.count >= 4 {
            MiniEtaCardTile(
              stop: stops[3],
              fallbackUpdatedAt: fallbackUpdatedAt,
              earliestUpdatedAt: earliestUpdatedAt,
              isStale: isStale,
              compact: true,
              isDark: isDark,
              isIsland: isIsland
            )
          } else {
            Color.clear
              .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 1)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

private struct MiniEtaCardTile: View {
  let stop: TrackedStopEta
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let compact: Bool
  let isDark: Bool
  let isIsland: Bool

  var body: some View {
    let accent = Plan0Colors.operatorAccent(for: stop, isDark: isDark)
    let primaryText: Color = isIsland ? .white : .primary
    let secondaryText: Color = isIsland ? .white.opacity(0.68) : .secondary
    let isTight = compact && isIsland
    let cornerRadius: CGFloat = isTight ? 9 : (compact ? 10 : 12)
    let remarkText = stop.remark.trimmingCharacters(in: .whitespacesAndNewlines)

    OptionalLink(url: stop.deepLinkURL) {
      HStack(spacing: 0) {
        Rectangle()
          .fill(accent)
          .frame(width: compact ? 3 : 3.5)

        VStack(alignment: .leading, spacing: isTight ? 2 : (compact ? 2.5 : 4.5)) {
          HStack(alignment: .center, spacing: 4) {
            RoutePill(
              routeNumber: stop.routeNumber,
              accent: accent,
              fontSize: isTight ? 9.5 : (compact ? 10 : 11),
              minWidth: isTight ? 25 : (compact ? 27 : 32),
              height: isTight ? 14 : (compact ? 15 : 17),
              cornerRadius: compact ? 4 : 4.5,
              horizontalPadding: compact ? 3.5 : 4.5
            )
            .layoutPriority(1)

            Text(stop.stopName)
              .font(.system(size: isTight ? 10 : (compact ? 10.5 : 11.5), weight: .semibold))
              .foregroundStyle(compact ? primaryText.opacity(0.9) : primaryText)
              .lineLimit(1)

            Spacer(minLength: 0)
          }

          FreshnessEtaPill(
            stop: stop,
            fallbackUpdatedAt: fallbackUpdatedAt,
            earliestUpdatedAt: earliestUpdatedAt,
            isStale: isStale,
            isDark: isDark,
            isIsland: isIsland,
            fontSize: isTight ? 13.5 : (compact ? 14.5 : 17),
            fallbackFontSize: isTight ? 10.5 : (compact ? 11.5 : 12.5),
            ringSize: isTight ? 11 : (compact ? 12 : 13),
            horizontalPadding: isTight ? 6 : (compact ? 7 : 9),
            verticalPadding: compact ? 2 : 3,
            expandToFill: true,
            showNextEtaNumber: true
          )
          .layoutPriority(1)

          if !compact {
            HStack(alignment: .center, spacing: 4) {
              Text("往 \(stop.destination)")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(secondaryText)
                .lineLimit(1)

              Spacer(minLength: 4)

              if !remarkText.isEmpty {
                Text(remarkText)
                  .font(.system(size: 10, weight: .medium))
                  .monospacedDigit()
                  .foregroundStyle(secondaryText)
                  .lineLimit(1)
                  .layoutPriority(1)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.leading, isTight ? 5.5 : (compact ? 6.5 : 8))
        .padding(.trailing, isTight ? 5.5 : (compact ? 6.5 : 8))
        .padding(.vertical, isTight ? 3 : (compact ? 3.5 : 6.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Plan0Colors.cardFill(isDark: isDark, isIsland: isIsland))
      .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(Plan0Colors.cardBorder(isDark: isDark, isIsland: isIsland), lineWidth: 0.75)
      )
      .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
  }
}

// MARK: - Dynamic Island

private struct CompactLeadingView: View {
  let primaryStop: TrackedStopEta?
  let totalCount: Int

  var body: some View {
    if let stop = primaryStop {
      HStack(spacing: 3) {
        Text(stop.routeNumber)
          .font(.system(size: 11.5, weight: .bold))
          .foregroundStyle(.white)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(Plan0Colors.operatorAccent(for: stop, isDark: true), in: Capsule())

        if totalCount > 1 {
          Text("+\(totalCount - 1)")
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
        }
      }
    } else {
      Image(systemName: "bus.fill")
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Plan0Colors.kmbRedDark)
    }
  }
}

private struct CompactTrailingView: View {
  let state: BusEtaActivityAttributes.ContentState
  let primaryStop: TrackedStopEta?
  let isStale: Bool

  var body: some View {
    if let stop = primaryStop {
      let referenceDate = max(Date(), stop.updatedAt ?? state.updatedAt)
      let minutes = stop.primaryEtaMinutes(relativeTo: referenceDate)
      let isInitialLoading = stop.updatedAt == nil && !stop.hasError && stop.etaTimestampsMs.isEmpty
      let isLoading = stop.loading || isInitialLoading
      let stage = EtaFreshnessStage.evaluate(
        stop: stop,
        earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
        referenceNow: Date(),
        isStale: isStale
      )

      if let minutes {
        HStack(spacing: 3.5) {
          FreshnessCircularRing(
            updatedAt: stop.updatedAt,
            stage: stage,
            isLoading: isLoading,
            hasError: stop.hasError,
            isDark: true,
            size: 11
          )
          Text("\(minutes) 分")
            .font(.system(size: 12, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .rollingNumericTransition(value: Double(minutes))
        }
      } else if isLoading {
        HStack(spacing: 3.5) {
          FreshnessCircularRing(
            updatedAt: stop.updatedAt,
            stage: stage,
            isLoading: true,
            hasError: stop.hasError,
            isDark: true,
            size: 11
          )
          Text("…")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
        }
      } else if stop.hasError {
        HStack(spacing: 3.5) {
          FreshnessCircularRing(
            updatedAt: stop.updatedAt,
            stage: .stale,
            isLoading: false,
            hasError: true,
            isDark: true,
            size: 11
          )
          Text("--")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
        }
      } else {
        Text("--")
          .font(.system(size: 12, weight: .bold))
          .foregroundStyle(.white.opacity(0.65))
          .lineLimit(1)
      }
    } else {
      Text("--")
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(.white.opacity(0.65))
        .lineLimit(1)
    }
  }
}

private struct MinimalIslandView: View {
  let primaryStop: TrackedStopEta?

  var body: some View {
    if let stop = primaryStop {
      Text(stop.routeNumber)
        .font(.system(size: 9.5, weight: .bold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .padding(.horizontal, 3)
        .padding(.vertical, 1.5)
        .background(Plan0Colors.operatorAccent(for: stop, isDark: true), in: Capsule())
    } else {
      Image(systemName: "bus.fill")
        .font(.system(size: 11, weight: .bold))
        .foregroundStyle(Plan0Colors.kmbRedDark)
    }
  }
}

private struct ExpandedIslandContentView: View {
  let state: BusEtaActivityAttributes.ContentState
  let isStale: Bool

  private var stops: [TrackedStopEta] {
    Array(state.stops.prefix(4))
  }

  var body: some View {
    switch stops.count {
    case 0:
      Text("未有追蹤巴士站")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.7))

    case 1:
      SingleStopCardView(
        stop: stops[0],
        fallbackUpdatedAt: state.updatedAt,
        earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
        isStale: isStale,
        isDark: true,
        isIsland: true
      )

    default:
      TwoByTwoGridView(
        stops: stops,
        fallbackUpdatedAt: state.updatedAt,
        earliestUpdatedAt: state.earliestFreshStopUpdatedAt,
        isStale: isStale,
        isDark: true,
        isIsland: true
      )
    }
  }
}

// MARK: - Shared Components

private struct FreshnessCircularRing: View {
  private static let refreshIntervalSeconds: TimeInterval = 30
  private static let canonicalSize: CGFloat = 28

  let updatedAt: Date?
  let stage: EtaFreshnessStage
  let isLoading: Bool
  let hasError: Bool
  let isDark: Bool
  let size: CGFloat

  var body: some View {
    let pendingColor = Plan0Colors.freshnessDot(.pending, isDark: isDark)
    let staleColor = Plan0Colors.freshnessDot(.stale, isDark: isDark)
    let scale = size / Self.canonicalSize
    let strokeWidth = max(1.5, size * 0.16)

    Group {
      if isLoading || updatedAt == nil {
        let now = Date()
        ProgressView(
          timerInterval: now...now.addingTimeInterval(3),
          countsDown: false,
          label: { EmptyView() },
          currentValueLabel: { EmptyView() }
        )
        .progressViewStyle(.circular)
        .labelsHidden()
        .tint(pendingColor)
        .frame(width: Self.canonicalSize, height: Self.canonicalSize)
        .scaleEffect(scale)
        .frame(width: size, height: size)
      } else if hasError {
        Circle()
          .stroke(staleColor.opacity(0.9), lineWidth: strokeWidth)
          .frame(width: size - strokeWidth, height: size - strokeWidth)
          .frame(width: size, height: size)
      } else if let updatedAt {
        let endDate = updatedAt.addingTimeInterval(Self.refreshIntervalSeconds)
        if Date() >= endDate {
          Circle()
            .stroke(staleColor.opacity(0.65), lineWidth: strokeWidth)
            .frame(width: size - strokeWidth, height: size - strokeWidth)
            .frame(width: size, height: size)
        } else {
          let ringColor = Plan0Colors.freshnessDot(stage, isDark: isDark)
          ProgressView(
            timerInterval: updatedAt...endDate,
            countsDown: true,
            label: { EmptyView() },
            currentValueLabel: { EmptyView() }
          )
          .progressViewStyle(.circular)
          .labelsHidden()
          .tint(ringColor)
          .frame(width: Self.canonicalSize, height: Self.canonicalSize)
          .scaleEffect(scale)
          .frame(width: size, height: size)
        }
      }
    }
    .dynamicTypeSize(.medium)
  }
}

private struct LastUpdatedLabel: View {
  let date: Date
  let isDarkSurface: Bool

  var body: some View {
    HStack(spacing: 3) {
      Image(systemName: "clock")
        .font(.system(size: 8.5, weight: .medium))
      Text(HongKongClock.format(date))
        .font(.system(size: 9.5, weight: .medium))
        .monospacedDigit()
    }
    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.55) : Color.secondary.opacity(0.85))
    .lineLimit(1)
  }
}

private struct OptionalLink<Content: View>: View {
  let url: URL?
  @ViewBuilder let content: () -> Content

  var body: some View {
    if let url {
      Link(destination: url) {
        content()
      }
      .buttonStyle(.plain)
    } else {
      content()
    }
  }
}

private struct RoutePill: View {
  let routeNumber: String
  let accent: Color
  let fontSize: CGFloat
  let minWidth: CGFloat
  let height: CGFloat
  let cornerRadius: CGFloat
  var horizontalPadding: CGFloat = 5

  var body: some View {
    Text(routeNumber)
      .font(.system(size: fontSize, weight: .bold))
      .foregroundStyle(.white)
      .lineLimit(1)
      .minimumScaleFactor(0.65)
      .padding(.horizontal, horizontalPadding)
      .frame(minWidth: minWidth, minHeight: height, maxHeight: height)
      .background(accent, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
  }
}

private struct FreshnessEtaPill: View {
  let stop: TrackedStopEta
  let fallbackUpdatedAt: Date
  let earliestUpdatedAt: Date?
  let isStale: Bool
  let isDark: Bool
  let isIsland: Bool
  let fontSize: CGFloat
  let fallbackFontSize: CGFloat
  let ringSize: CGFloat
  let horizontalPadding: CGFloat
  let verticalPadding: CGFloat
  var expandToFill: Bool = false
  var showNextEtaNumber: Bool = false

  var body: some View {
    let referenceDate = max(Date(), stop.updatedAt ?? fallbackUpdatedAt)
    let minutes = stop.primaryEtaMinutes(relativeTo: referenceDate)
    let nextEtaMinutes = showNextEtaNumber
      ? stop.secondaryEtaMinutes(relativeTo: referenceDate).first
      : nil
    let isInitialLoading = stop.updatedAt == nil && !stop.hasError && stop.etaTimestampsMs.isEmpty
    let isLoading = stop.loading || isInitialLoading
    let stage = EtaFreshnessStage.evaluate(
      stop: stop,
      earliestUpdatedAt: earliestUpdatedAt,
      referenceNow: Date(),
      isStale: isStale
    )
    let showFreshnessIndicator = minutes != nil || stop.hasError || isLoading
    let textColor: Color = isIsland ? .white : .primary
    let mutedColor: Color = isIsland ? .white.opacity(0.65) : .secondary

    HStack(alignment: .center, spacing: ringSize <= 12 ? 4 : 5) {
      if showFreshnessIndicator {
        FreshnessCircularRing(
          updatedAt: stop.updatedAt,
          stage: stage,
          isLoading: isLoading,
          hasError: stop.hasError,
          isDark: isDark || isIsland,
          size: ringSize
        )
      }

      if let minutes {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text("\(minutes) 分鐘")
            .font(.system(size: fontSize, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(textColor)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .rollingNumericTransition(value: Double(minutes))
          if let nextEtaMinutes {
            Text("\(nextEtaMinutes)")
              .font(.system(size: max(10, fontSize * 0.76), weight: .semibold))
              .monospacedDigit()
              .foregroundStyle(mutedColor)
              .lineLimit(1)
              .minimumScaleFactor(0.75)
              .rollingNumericTransition(value: Double(nextEtaMinutes))
          }
        }
      } else if isLoading {
        Text("載入中…")
          .font(.system(size: fallbackFontSize, weight: .bold))
          .foregroundStyle(textColor)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      } else if stop.hasError {
        Text("未能更新")
          .font(.system(size: fallbackFontSize, weight: .bold))
          .foregroundStyle(textColor)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      } else {
        Text("--")
          .font(.system(size: fontSize, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(mutedColor)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: expandToFill ? .infinity : nil)
    .padding(.horizontal, horizontalPadding)
    .padding(.vertical, verticalPadding)
    .background(Plan0Colors.pillFill(isDark: isDark, isIsland: isIsland), in: Capsule())
  }
}

private extension View {
  @ViewBuilder
  func rollingNumericTransition(value: Double) -> some View {
    if #available(iOS 17.0, *) {
      self
        .contentTransition(.numericText(value: value))
        .animation(.snappy, value: value)
    } else {
      self
        .contentTransition(.numericText(countsDown: true))
        .animation(.default, value: value)
    }
  }

  @ViewBuilder
  func rollingNumericTextTransition(text: String) -> some View {
    if #available(iOS 17.0, *) {
      self
        .contentTransition(.numericText(countsDown: true))
        .animation(.snappy, value: text)
    } else {
      self
        .contentTransition(.numericText(countsDown: true))
        .animation(.default, value: text)
    }
  }
}

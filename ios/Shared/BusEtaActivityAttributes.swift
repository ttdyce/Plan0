import ActivityKit
import Foundation

@available(iOS 16.2, *)
public struct BusEtaActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable, Sendable {
    public let stops: [TrackedStopEta]
    public let updatedAt: Date

    public init(stops: [TrackedStopEta], updatedAt: Date) {
      self.stops = Array(stops.prefix(4))
      self.updatedAt = updatedAt
    }

    /// Soonest stop with an upcoming/arriving ETA, falling back to the first stop.
    public var primaryStop: TrackedStopEta? {
      let now = Date()
      var bestStop: TrackedStopEta?
      var bestDate: Date?
      for stop in stops {
        let ref = max(now, stop.updatedAt ?? updatedAt)
        if let eta = stop.primaryEta(relativeTo: ref) {
          if bestDate == nil || eta < bestDate! {
            bestDate = eta
            bestStop = stop
          }
        }
      }
      return bestStop ?? stops.first
    }

    /// Earliest `updatedAt` among non-error stops that have fetched at least once.
    public var earliestFreshStopUpdatedAt: Date? {
      stops.compactMap { stop in
        stop.hasError ? nil : stop.updatedAt
      }.min()
    }

    /// Computes the next `staleDate` when the soonest non-stale stop hits 18s age.
    /// Always returns a future date when `stops` is non-empty so a Live Activity never
    /// sits indefinitely with `staleDate == nil`.
    public func nextStaleDate(referenceNow: Date = Date()) -> Date? {
      guard !stops.isEmpty else { return nil }
      let upcomingStaleDates = stops.compactMap { stop -> Date? in
        guard !stop.loading, !stop.hasError, let stopUpdatedAt = stop.updatedAt else { return nil }
        let staleAt = stopUpdatedAt.addingTimeInterval(18)
        return staleAt > referenceNow ? staleAt : nil
      }
      if let earliest = upcomingStaleDates.min() {
        return earliest
      }
      let fallback = updatedAt.addingTimeInterval(18)
      return fallback > referenceNow ? fallback : referenceNow.addingTimeInterval(15)
    }
  }

  public init() {}
}

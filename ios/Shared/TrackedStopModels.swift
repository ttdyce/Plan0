import Foundation

public struct TrackedStopEta: Codable, Hashable, Identifiable, Sendable {
  public let key: String
  public let routeNumber: String
  public let directionCode: String
  public let serviceType: Int
  public let sequence: Int
  public let stopId: String
  public let destination: String
  public let stopName: String
  public let stopCode: String?
  public let company: String
  public let etaTimestampsMs: [Int64]
  public let remark: String
  public let hasError: Bool
  public let updatedAtMs: Int64?
  public let freshnessStage: String?
  public let isLoading: Bool?

  public var id: String { key }

  public var isLwb: Bool {
    company.uppercased() == "LWB"
  }

  public var loading: Bool {
    isLoading == true
  }

  public var updatedAt: Date? {
    updatedAtMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) }
  }

  public var etaDates: [Date] {
    etaTimestampsMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) }
  }

  /// Matches `EtaFreshnessState.shouldAutoRefetch` (default 30s refresh interval, -5s clock jump tolerance).
  public func needsRefresh(now: Date = Date(), minAgeSeconds: TimeInterval = 30) -> Bool {
    if loading { return true }
    guard let updatedAt else { return true }
    let elapsed = now.timeIntervalSince(updatedAt)
    return elapsed >= minAgeSeconds || elapsed < -5
  }

  public var deepLinkURL: URL? {
    guard
      Self.isValidRouteNumber(routeNumber),
      directionCode == "O" || directionCode == "I",
      serviceType > 0,
      sequence > 0,
      Self.isValidStopId(stopId)
    else {
      return nil
    }
    var components = URLComponents()
    components.scheme = "plan0"
    components.host = "stop"
    components.queryItems = [
      URLQueryItem(name: "route", value: routeNumber),
      URLQueryItem(name: "dir", value: directionCode),
      URLQueryItem(name: "service", value: String(serviceType)),
      URLQueryItem(name: "seq", value: String(sequence)),
      URLQueryItem(name: "stop", value: stopId),
    ]
    return components.url
  }

  public static func parseDeepLinkPayload(from url: URL) -> [String: Any]? {
    guard
      url.scheme?.lowercased() == "plan0",
      url.host?.lowercased() == "stop",
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let queryItems = components.queryItems
    else {
      return nil
    }

    var params: [String: String] = [:]
    for item in queryItems {
      if let value = item.value {
        params[item.name] = value
      }
    }

    guard
      let routeNumber = params["route"], isValidRouteNumber(routeNumber),
      let directionCode = params["dir"], directionCode == "O" || directionCode == "I",
      let serviceRaw = params["service"], let serviceType = Int(serviceRaw), serviceType > 0,
      let seqRaw = params["seq"], let sequence = Int(seqRaw), sequence > 0,
      let stopId = params["stop"], isValidStopId(stopId)
    else {
      return nil
    }

    return [
      "routeNumber": routeNumber,
      "directionCode": directionCode,
      "serviceType": serviceType,
      "sequence": sequence,
      "stopId": stopId,
    ]
  }

  public static func isValidStopId(_ stopId: String) -> Bool {
    guard stopId.count == 16 else { return false }
    return stopId.unicodeScalars.allSatisfy { scalar in
      (scalar >= "0" && scalar <= "9") || (scalar >= "A" && scalar <= "F")
    }
  }

  public static func isValidRouteNumber(_ routeNumber: String) -> Bool {
    guard !routeNumber.isEmpty else { return false }
    return routeNumber.unicodeScalars.allSatisfy { scalar in
      (scalar >= "0" && scalar <= "9") || (scalar >= "A" && scalar <= "Z")
    }
  }

  public init(
    key: String,
    routeNumber: String,
    directionCode: String,
    serviceType: Int,
    sequence: Int,
    stopId: String,
    destination: String,
    stopName: String,
    stopCode: String?,
    company: String,
    etaTimestampsMs: [Int64],
    remark: String,
    hasError: Bool,
    updatedAtMs: Int64? = nil,
    freshnessStage: String? = nil,
    isLoading: Bool? = nil
  ) {
    self.key = key
    self.routeNumber = routeNumber
    self.directionCode = directionCode
    self.serviceType = serviceType
    self.sequence = sequence
    self.stopId = stopId
    self.destination = destination
    self.stopName = stopName
    self.stopCode = stopCode
    self.company = company
    self.etaTimestampsMs = etaTimestampsMs
    self.remark = remark
    self.hasError = hasError
    self.updatedAtMs = updatedAtMs
    self.freshnessStage = freshnessStage
    self.isLoading = isLoading
  }

  /// Returns the earliest ETA that is either upcoming or within 60 seconds past `referenceDate`.
  public func primaryEta(relativeTo referenceDate: Date) -> Date? {
    let cutoff = referenceDate.addingTimeInterval(-60)
    return etaDates.first(where: { $0 >= cutoff })
  }

  /// Returns upcoming ETAs after the primary ETA, strictly in the future relative to `referenceDate`.
  public func secondaryEtas(relativeTo referenceDate: Date) -> [Date] {
    let cutoff = referenceDate.addingTimeInterval(-60)
    let valid = etaDates.filter { $0 >= cutoff }
    guard valid.count > 1 else { return [] }
    return Array(valid.dropFirst()).filter { $0 > referenceDate }
  }

  /// Returns the primary ETA in minutes matching Dart's `BusArrival.minutesUntil`.
  public func primaryEtaMinutes(relativeTo referenceDate: Date) -> Int? {
    guard let eta = primaryEta(relativeTo: referenceDate) else { return nil }
    let seconds = Int(eta.timeIntervalSince(referenceDate))
    return max(0, seconds / 60)
  }

  /// Returns subsequent ETA minutes after the primary ETA, matching Dart's `BusArrival.minutesUntil`.
  public func secondaryEtaMinutes(relativeTo referenceDate: Date) -> [Int] {
    let cutoff = referenceDate.addingTimeInterval(-60)
    let valid = etaDates.filter { $0 >= cutoff }
    guard valid.count > 1 else { return [] }
    return valid.dropFirst().map { eta in
      let seconds = Int(eta.timeIntervalSince(referenceDate))
      return max(0, seconds / 60)
    }
  }

  public func toDictionary() -> [String: Any] {
    var map: [String: Any] = [
      "key": key,
      "routeNumber": routeNumber,
      "directionCode": directionCode,
      "serviceType": serviceType,
      "sequence": sequence,
      "stopId": stopId,
      "destination": destination,
      "stopName": stopName,
      "company": company,
      "etaTimestampsMs": etaTimestampsMs,
      "remark": remark,
      "hasError": hasError,
      "isLoading": loading,
    ]
    if let stopCode, !stopCode.isEmpty {
      map["stopCode"] = stopCode
    } else {
      map["stopCode"] = NSNull()
    }
    if let updatedAtMs {
      map["updatedAtMs"] = updatedAtMs
    } else {
      map["updatedAtMs"] = NSNull()
    }
    if let freshnessStage, !freshnessStage.isEmpty {
      map["freshnessStage"] = freshnessStage
    } else {
      map["freshnessStage"] = NSNull()
    }
    return map
  }

  public static func fromDictionary(_ dict: [String: Any]) -> TrackedStopEta? {
    guard
      let key = dict["key"] as? String, !key.isEmpty,
      let routeNumber = dict["routeNumber"] as? String, !routeNumber.isEmpty,
      let directionCode = dict["directionCode"] as? String, !directionCode.isEmpty,
      let serviceType = parseInt(dict["serviceType"]), serviceType > 0,
      let sequence = parseInt(dict["sequence"]), sequence > 0,
      let stopId = dict["stopId"] as? String, !stopId.isEmpty,
      let destination = dict["destination"] as? String,
      let stopName = dict["stopName"] as? String
    else {
      return nil
    }

    let rawStopCode = dict["stopCode"] as? String
    let stopCode = rawStopCode?.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedStopCode = (stopCode?.isEmpty == false) ? stopCode : nil

    let rawCompany = (dict["company"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let company = (rawCompany?.isEmpty == false) ? rawCompany! : "KMB"

    let rawTimestamps = dict["etaTimestampsMs"] as? [Any] ?? []
    let timestamps = rawTimestamps
      .compactMap(parseInt64)
      .sorted()
      .prefix(3)

    let remark = (dict["remark"] as? String) ?? ""
    let hasError = (dict["hasError"] as? Bool)
      ?? (dict["hasError"] as? NSNumber)?.boolValue
      ?? false
    let updatedAtMs = parseInt64(dict["updatedAtMs"])
    let rawStage = (dict["freshnessStage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let freshnessStage = (rawStage?.isEmpty == false) ? rawStage : nil
    let isLoading = (dict["isLoading"] as? Bool)
      ?? (dict["isLoading"] as? NSNumber)?.boolValue
      ?? false

    return TrackedStopEta(
      key: key,
      routeNumber: routeNumber,
      directionCode: directionCode,
      serviceType: serviceType,
      sequence: sequence,
      stopId: stopId,
      destination: destination,
      stopName: stopName,
      stopCode: normalizedStopCode,
      company: company,
      etaTimestampsMs: Array(timestamps),
      remark: remark,
      hasError: hasError,
      updatedAtMs: updatedAtMs,
      freshnessStage: freshnessStage,
      isLoading: isLoading
    )
  }

  private static func parseInt(_ raw: Any?) -> Int? {
    if let value = raw as? Int { return value }
    if let value = raw as? NSNumber { return value.intValue }
    if let value = raw as? String { return Int(value) }
    return nil
  }

  private static func parseInt64(_ raw: Any?) -> Int64? {
    if let value = raw as? Int64 { return value }
    if let value = raw as? Int { return Int64(value) }
    if let value = raw as? NSNumber { return value.int64Value }
    if let value = raw as? String { return Int64(value) }
    return nil
  }
}

public struct WatchSyncPayload: Codable, Sendable {
  public static let messageKey = "watchSyncPayload"

  public let liveActivityStops: [TrackedStopEta]
  public let pinnedStops: [TrackedStopEta]
  public let syncedAtMs: Int64

  public init(
    liveActivityStops: [TrackedStopEta],
    pinnedStops: [TrackedStopEta],
    syncedAtMs: Int64 = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
  ) {
    self.liveActivityStops = liveActivityStops
    self.pinnedStops = pinnedStops
    self.syncedAtMs = syncedAtMs
  }
}

public enum LiveActivityKmbFetcher {
  private struct FlexibleInt: Decodable {
    let value: Int

    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let intValue = try? container.decode(Int.self) {
        value = intValue
        return
      }
      if let stringValue = try? container.decode(String.self), let parsed = Int(stringValue) {
        value = parsed
        return
      }
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "Expected Int or numeric String"
      )
    }
  }

  private struct KmbEtaResponse: Decodable {
    let data: [KmbEtaEntry]
  }

  private struct KmbEtaEntry: Decodable {
    let co: String?
    let route: String?
    let dir: String?
    let serviceType: FlexibleInt?
    let seq: FlexibleInt?
    let etaSeq: FlexibleInt?
    let eta: String?
    let rmkTc: String?

    enum CodingKeys: String, CodingKey {
      case co
      case route
      case dir
      case serviceType = "service_type"
      case seq
      case etaSeq = "eta_seq"
      case eta
      case rmkTc = "rmk_tc"
    }
  }

  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.urlCache = nil
    config.timeoutIntervalForRequest = 12
    config.timeoutIntervalForResource = 15
    return URLSession(configuration: config)
  }()

  /// Refreshes only stops whose freshness signal indicates a fetch is due (>= `minAgeSeconds`, loading, nil, or clock jump).
  public static func refreshDueStops(
    _ stops: [TrackedStopEta],
    now: Date = Date(),
    minAgeSeconds: TimeInterval = 30,
    maxStops: Int? = 4
  ) async -> (stops: [TrackedStopEta], didAttemptFetch: Bool) {
    let targetStops: [TrackedStopEta]
    if let maxStops {
      targetStops = Array(stops.prefix(maxStops))
    } else {
      targetStops = stops
    }
    guard !targetStops.isEmpty else { return ([], false) }

    let dueIndices = targetStops.enumerated().compactMap { index, stop in
      stop.needsRefresh(now: now, minAgeSeconds: minAgeSeconds) ? index : nil
    }
    guard !dueIndices.isEmpty else {
      return (targetStops, false)
    }

    var results = targetStops
    let fetched = await fetchIndices(dueIndices, from: targetStops, maxConcurrent: 6)
    for (index, updatedStop) in fetched {
      results[index] = updatedStop
    }
    return (results, true)
  }

  /// Refreshes all given stops unconditionally with bounded concurrency (no 4-stop cap).
  public static func refreshAllStops(
    _ stops: [TrackedStopEta],
    maxConcurrent: Int = 6
  ) async -> [TrackedStopEta] {
    guard !stops.isEmpty else { return [] }
    let allIndices = Array(stops.indices)
    var results = stops
    let fetched = await fetchIndices(allIndices, from: stops, maxConcurrent: max(1, maxConcurrent))
    for (index, updatedStop) in fetched {
      results[index] = updatedStop
    }
    return results
  }

  private static func fetchIndices(
    _ indices: [Int],
    from stops: [TrackedStopEta],
    maxConcurrent: Int
  ) async -> [(Int, TrackedStopEta)] {
    var collected: [(Int, TrackedStopEta)] = []
    collected.reserveCapacity(indices.count)
    await withTaskGroup(of: (Int, TrackedStopEta).self) { group in
      var iterator = indices.makeIterator()
      var running = 0
      while running < maxConcurrent, let index = iterator.next() {
        let stop = stops[index]
        running += 1
        group.addTask {
          let refreshed = await fetchStop(stop)
          return (index, refreshed)
        }
      }
      while let result = await group.next() {
        collected.append(result)
        if let nextIndex = iterator.next() {
          let stop = stops[nextIndex]
          group.addTask {
            let refreshed = await fetchStop(stop)
            return (nextIndex, refreshed)
          }
        }
      }
    }
    return collected
  }

  private static func fetchStop(_ stop: TrackedStopEta) async -> TrackedStopEta {
    guard
      TrackedStopEta.isValidStopId(stop.stopId),
      TrackedStopEta.isValidRouteNumber(stop.routeNumber),
      stop.serviceType > 0
    else {
      return errorCopy(of: stop)
    }

    let timestampMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    var components = URLComponents()
    components.scheme = "https"
    components.host = "data.etabus.gov.hk"
    components.path = "/v1/transport/kmb/eta/\(stop.stopId)/\(stop.routeNumber)/\(stop.serviceType)"
    components.queryItems = [URLQueryItem(name: "t", value: String(timestampMs))]

    guard let url = components.url else {
      return errorCopy(of: stop)
    }

    var request = URLRequest(url: url)
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    request.timeoutInterval = 12

    do {
      let (data, response) = try await session.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
        return errorCopy(of: stop)
      }

      let decoded = try JSONDecoder().decode(KmbEtaResponse.self, from: data)
      let matched = decoded.data
        .filter { entry in
          entry.route == stop.routeNumber
            && entry.dir == stop.directionCode
            && entry.serviceType?.value == stop.serviceType
            && entry.seq?.value == stop.sequence
        }
        .sorted { ($0.etaSeq?.value ?? Int.max) < ($1.etaSeq?.value ?? Int.max) }
        .prefix(3)

      let fractionalFormatter = ISO8601DateFormatter()
      fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      let standardFormatter = ISO8601DateFormatter()
      standardFormatter.formatOptions = [.withInternetDateTime]

      let parsedTimestamps: [Int64] = matched.compactMap { entry in
        guard let etaText = entry.eta, !etaText.isEmpty else { return nil }
        guard let date = fractionalFormatter.date(from: etaText)
          ?? standardFormatter.date(from: etaText)
        else {
          return nil
        }
        return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
      }
      .sorted()

      let company: String
      if matched.contains(where: { $0.co?.uppercased() == "LWB" }) {
        company = "LWB"
      } else if let firstCo = matched.first?.co, !firstCo.isEmpty {
        company = firstCo
      } else {
        company = stop.company
      }

      let primaryRemark = matched.first?.rmkTc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let fetchedNowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())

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
        company: company,
        etaTimestampsMs: Array(parsedTimestamps.prefix(3)),
        remark: primaryRemark,
        hasError: false,
        updatedAtMs: fetchedNowMs,
        freshnessStage: "fresh",
        isLoading: false
      )
    } catch {
      return errorCopy(of: stop)
    }
  }

  private static func errorCopy(of stop: TrackedStopEta) -> TrackedStopEta {
    let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    let remainingTimestamps = stop.etaTimestampsMs.filter { $0 >= nowMs - 60_000 }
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
      company: stop.company,
      etaTimestampsMs: remainingTimestamps,
      remark: stop.remark,
      hasError: true,
      updatedAtMs: stop.updatedAtMs,
      freshnessStage: "stale",
      isLoading: false
    )
  }
}

import CoreHaptics
import Flutter
import UIKit

final class HapticsHandler {
  private static let channelName = "plan0/haptics"

  private let channel: FlutterMethodChannel
  private let supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

  private var engine: CHHapticEngine?
  private var engineRunning = false
  private var lastPrepareTime: CFTimeInterval = 0

  private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
  private let softImpact = UIImpactFeedbackGenerator(style: .soft)
  private let lightImpact = UIImpactFeedbackGenerator(style: .light)
  private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
  private let selectionGenerator = UISelectionFeedbackGenerator()
  private let notificationGenerator = UINotificationFeedbackGenerator()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "prepare":
        self.prepare()
        result(nil)
      case "play":
        if let cue = call.arguments as? String {
          self.play(cue: cue)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func ensureEngineStarted() -> CHHapticEngine? {
    guard supportsCoreHaptics else { return nil }
    do {
      let hapticEngine: CHHapticEngine
      if let existing = engine {
        hapticEngine = existing
      } else {
        let newEngine = try CHHapticEngine()
        newEngine.playsHapticsOnly = true
        newEngine.isAutoShutdownEnabled = true
        newEngine.stoppedHandler = { [weak self] _ in
          DispatchQueue.main.async {
            self?.engineRunning = false
          }
        }
        newEngine.resetHandler = { [weak self] in
          DispatchQueue.main.async {
            self?.engineRunning = false
          }
        }
        engine = newEngine
        hapticEngine = newEngine
      }
      if !engineRunning {
        try hapticEngine.start()
        engineRunning = true
      }
      return hapticEngine
    } catch {
      engineRunning = false
      return nil
    }
  }

  private func prepare() {
    let now = CACurrentMediaTime()
    if now - lastPrepareTime < 0.15 { return }
    lastPrepareTime = now

    if supportsCoreHaptics {
      _ = ensureEngineStarted()
    } else {
      rigidImpact.prepare()
      selectionGenerator.prepare()
    }
  }

  private func playTransientEvents(_ specs: [(time: TimeInterval, intensity: Float, sharpness: Float)]) -> Bool {
    guard let hapticEngine = ensureEngineStarted() else { return false }
    let events = specs.map { spec in
      CHHapticEvent(
        eventType: .hapticTransient,
        parameters: [
          CHHapticEventParameter(parameterID: .hapticIntensity, value: spec.intensity),
          CHHapticEventParameter(parameterID: .hapticSharpness, value: spec.sharpness),
        ],
        relativeTime: spec.time
      )
    }

    do {
      let pattern = try CHHapticPattern(events: events, parameters: [])
      let player = try hapticEngine.makePlayer(with: pattern)
      do {
        try player.start(atTime: CHHapticTimeImmediate)
        return true
      } catch {
        engineRunning = false
        try hapticEngine.start()
        engineRunning = true
        try player.start(atTime: CHHapticTimeImmediate)
        return true
      }
    } catch {
      engineRunning = false
      return false
    }
  }

  private func play(cue: String) {
    switch cue {
    case "keyTap":
      if !playTransientEvents([(0.0, 0.48, 0.88)]) {
        rigidImpact.impactOccurred(intensity: 0.50)
      }
    case "keyDone":
      if !playTransientEvents([(0.0, 0.52, 0.42)]) {
        softImpact.impactOccurred(intensity: 0.65)
      }
    case "tabSwitch":
      if !playTransientEvents([(0.0, 0.36, 0.72)]) {
        selectionGenerator.selectionChanged()
      }
    case "editToggle":
      if !playTransientEvents([(0.0, 0.45, 0.65)]) {
        selectionGenerator.selectionChanged()
      }
    case "clearSearch":
      if !playTransientEvents([(0.0, 0.40, 0.78)]) {
        rigidImpact.impactOccurred(intensity: 0.42)
      }
    case "pin":
      if !playTransientEvents([(0.0, 0.42, 0.45), (0.055, 0.72, 0.85)]) {
        notificationGenerator.notificationOccurred(.success)
      }
    case "unpin":
      if !playTransientEvents([(0.0, 0.40, 0.30)]) {
        softImpact.impactOccurred(intensity: 0.55)
      }
    case "confirmDone":
      if !playTransientEvents([(0.0, 0.58, 0.70)]) {
        lightImpact.impactOccurred(intensity: 0.70)
      }
    case "dragPickup":
      if !playTransientEvents([(0.0, 0.78, 0.32)]) {
        mediumImpact.impactOccurred(intensity: 0.85)
      }
    case "dragDrop":
      if !playTransientEvents([(0.0, 0.55, 0.72)]) {
        rigidImpact.impactOccurred(intensity: 0.60)
      }
    case "swipeThreshold":
      if !playTransientEvents([(0.0, 0.62, 0.92)]) {
        rigidImpact.impactOccurred(intensity: 0.65)
      }
    case "remove":
      if !playTransientEvents([(0.0, 0.72, 0.58), (0.055, 0.48, 0.22)]) {
        mediumImpact.impactOccurred(intensity: 0.80)
      }
    case "clearAll":
      if !playTransientEvents([(0.0, 0.88, 0.45), (0.085, 0.70, 0.20)]) {
        notificationGenerator.notificationOccurred(.warning)
      }
    case "undo":
      if !playTransientEvents([(0.0, 0.38, 0.35), (0.050, 0.62, 0.75)]) {
        softImpact.impactOccurred(intensity: 0.70)
      }
    case "refresh":
      if !playTransientEvents([(0.0, 0.50, 0.55)]) {
        lightImpact.impactOccurred(intensity: 0.65)
      }
    case "heartbeat":
      if !playTransientEvents([(0.0, 0.90, 0.38), (0.16, 0.68, 0.55)]) {
        mediumImpact.impactOccurred(intensity: 0.95)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
          self?.mediumImpact.impactOccurred(intensity: 0.72)
        }
      }
    default:
      break
    }
  }
}

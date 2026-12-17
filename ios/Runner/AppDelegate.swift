import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var hapticsHandler: HapticsHandler?
  private var liveActivityHandler: LiveActivityHandler?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let rawKey = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String {
      let apiKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
      if !apiKey.isEmpty && !apiKey.hasPrefix("$(") {
        GMSServices.provideAPIKey(apiKey)
      } else {
        NSLog("Warning: GMSApiKey not configured in ios/Flutter/Secrets.xcconfig")
      }
    }
    LiveActivityHandler.registerBackgroundTasks()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if LiveActivityHandler.handleIncomingURL(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  override func applicationWillEnterForeground(_ application: UIApplication) {
    LiveActivityHandler.refreshActiveSessionsOnForeground()
    super.applicationWillEnterForeground(application)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    LiveActivityHandler.scheduleBackgroundRefreshIfNeeded()
    super.applicationDidEnterBackground(application)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    hapticsHandler = HapticsHandler(messenger: messenger)
    liveActivityHandler = LiveActivityHandler(messenger: messenger)
  }
}

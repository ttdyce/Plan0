import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var appIconHandler: AppIconHandler?
  private var appInfoChannel: FlutterMethodChannel?
  private var hapticsHandler: HapticsHandler?
  private var liveActivityHandler: LiveActivityHandler?
  private var watchSyncHandler: WatchSyncHandler?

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
    LiveActivityHandler.startCoordinator()
    WatchSessionManager.shared.activate()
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
    LiveActivityHandler.prepareForBackground()
    super.applicationDidEnterBackground(application)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    appIconHandler = AppIconHandler(messenger: messenger)
    let infoChannel = FlutterMethodChannel(name: "plan0/app_info", binaryMessenger: messenger)
    infoChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "getAppInfo":
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        result([
          "version": version,
          "buildNumber": buildNumber,
          "hasGoogleMapsLicense": true,
        ])
      case "getGoogleMapsLicense":
        result(GMSServices.openSourceLicenseInfo())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    appInfoChannel = infoChannel
    hapticsHandler = HapticsHandler(messenger: messenger)
    liveActivityHandler = LiveActivityHandler(messenger: messenger)
    watchSyncHandler = WatchSyncHandler(messenger: messenger)
  }
}

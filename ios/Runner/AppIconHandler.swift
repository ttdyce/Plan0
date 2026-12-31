import Flutter
import UIKit

final class AppIconHandler {
  private static let channelName = "plan0/app_icon"

  private static let keyToAlternateIconName: [String: String?] = [
    "default": nil,
    "mono": "AppIconMono",
    "blue": "AppIconBlue",
    "orange": "AppIconOrange",
    "green": "AppIconGreen",
    "purple": "AppIconPurple",
    "default_light": "AppIconLight",
    "mono_light": "AppIconMonoLight",
    "blue_light": "AppIconBlueLight",
    "orange_light": "AppIconOrangeLight",
    "green_light": "AppIconGreenLight",
    "purple_light": "AppIconPurpleLight",
    "default_system": "AppIconSystem",
    "mono_system": "AppIconMonoSystem",
    "blue_system": "AppIconBlueSystem",
    "orange_system": "AppIconOrangeSystem",
    "green_system": "AppIconGreenSystem",
    "purple_system": "AppIconPurpleSystem",
  ]

  private static let alternateIconNameToKey: [String: String] = [
    "AppIconMono": "mono",
    "AppIconBlue": "blue",
    "AppIconOrange": "orange",
    "AppIconGreen": "green",
    "AppIconPurple": "purple",
    "AppIconLight": "default_light",
    "AppIconMonoLight": "mono_light",
    "AppIconBlueLight": "blue_light",
    "AppIconOrangeLight": "orange_light",
    "AppIconGreenLight": "green_light",
    "AppIconPurpleLight": "purple_light",
    "AppIconSystem": "default_system",
    "AppIconMonoSystem": "mono_system",
    "AppIconBlueSystem": "blue_system",
    "AppIconOrangeSystem": "orange_system",
    "AppIconGreenSystem": "green_system",
    "AppIconPurpleSystem": "purple_system",
  ]

  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "getIcon":
        self.handleGetIcon(result: result)
      case "setIcon":
        self.handleSetIcon(arguments: call.arguments, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleGetIcon(result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      if let alternateName = UIApplication.shared.alternateIconName,
        let key = Self.alternateIconNameToKey[alternateName]
      {
        result(key)
      } else {
        result("default")
      }
    }
  }

  private func handleSetIcon(arguments: Any?, result: @escaping FlutterResult) {
    guard let key = arguments as? String,
      let targetName = Self.keyToAlternateIconName[key]
    else {
      result(
        FlutterError(
          code: "INVALID_ICON",
          message: "Unknown icon key",
          details: nil
        )
      )
      return
    }

    DispatchQueue.main.async {
      guard UIApplication.shared.supportsAlternateIcons else {
        result(
          FlutterError(
            code: "UNSUPPORTED",
            message: "Alternate icons not supported",
            details: nil
          )
        )
        return
      }

      if UIApplication.shared.alternateIconName == targetName {
        result(nil)
        return
      }

      UIApplication.shared.setAlternateIconName(targetName) { error in
        if let error {
          result(
            FlutterError(
              code: "SET_ICON_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        } else {
          result(nil)
        }
      }
    }
  }
}

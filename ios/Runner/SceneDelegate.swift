import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    for context in connectionOptions.urlContexts {
      _ = LiveActivityHandler.handleIncomingURL(context.url)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    var remaining = Set<UIOpenURLContext>()
    for context in URLContexts {
      if !LiveActivityHandler.handleIncomingURL(context.url) {
        remaining.insert(context)
      }
    }
    if !remaining.isEmpty {
      super.scene(scene, openURLContexts: remaining)
    }
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    LiveActivityHandler.refreshActiveSessionsOnForeground()
    super.sceneWillEnterForeground(scene)
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    LiveActivityHandler.scheduleBackgroundRefreshIfNeeded()
    super.sceneDidEnterBackground(scene)
  }
}

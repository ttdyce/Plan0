import SwiftUI
import WidgetKit

@main
struct Plan0WatchApp: App {
  @Environment(\.scenePhase) private var scenePhase
  @StateObject private var store = WatchEtaStore()

  var body: some Scene {
    WindowGroup {
      WatchContentView(store: store)
        .onOpenURL { url in
          store.handleOpenURL(url)
        }
        .onContinueUserActivity(NSUserActivityTypeLiveActivity) { _ in
          store.handleLiveActivityLaunch()
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
          store.setActive(newPhase == .active)
        }
    }
  }
}

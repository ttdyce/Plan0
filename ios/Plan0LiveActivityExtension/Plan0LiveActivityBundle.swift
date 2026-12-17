import SwiftUI
import WidgetKit

@main
enum Plan0LiveActivityEntrypoint {
  @MainActor
  static func main() {
    if #available(iOS 18.0, *) {
      Plan0LiveActivityWatchBundle.main()
    } else {
      Plan0LiveActivityBundle.main()
    }
  }
}

@available(iOS 18.0, *)
struct Plan0LiveActivityWatchBundle: WidgetBundle {
  var body: some Widget {
    BusEtaLiveActivityWatchWidget()
  }
}

struct Plan0LiveActivityBundle: WidgetBundle {
  var body: some Widget {
    BusEtaLiveActivityWidget()
  }
}

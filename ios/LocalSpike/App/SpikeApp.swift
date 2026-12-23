import SwiftUI
import UIKit

/// Only a host for the measurements in LocalSpikeTests. Never shipped.
@main struct SpikeApp: App {
  var body: some Scene {
    WindowGroup {
      Text("Measuring").onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }
  }
}

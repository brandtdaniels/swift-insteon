import InsteonAppUI
import SwiftUI

/// The app: one window holding the shared screens.
@main
struct InsteonApplication: App {
  var body: some Scene {
    WindowGroup("Insteon") {
      AppRootView(arguments: CommandLine.arguments)
    }
  }
}

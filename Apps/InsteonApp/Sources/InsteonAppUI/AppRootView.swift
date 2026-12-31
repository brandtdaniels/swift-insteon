import InsteonClient
import InsteonCore
import SwiftUI

/// The app's first view: the choice of network, then the devices and scenes screens as tabs.
public struct AppRootView: View {
  @State private var model: AppModel
  @State private var linking: Linking?
  @State private var editing: Editing?

  /// Creates the view from the process's launch arguments.
  public init(arguments: [String]) {
    _model = State(initialValue: AppModel(arguments: arguments))
  }

  public var body: some View {
    if let devices = model.devices, let scenes = model.scenes {
      // One set of tabs on every platform: the tab bar on iPhone, and the same tabs on iPad and Mac.
      TabView {
        NavigationStack {
          DevicesView(
            screen: devices, add: { open(.add, nil) }, remove: { open(.remove, $0.id) },
            settings: { row in if let screen = model.settingsScreen(of: row.id) { editing = Editing(screen: screen) } })
        }
          .tabItem { Label("Devices", systemImage: "lightbulb") }
        NavigationStack { ScenesView(screen: scenes) }
          .tabItem { Label("Scenes", systemImage: "square.grid.2x2") }
      }
      .id(model.identity)
      .sheet(item: $linking) { item in
        DeviceLinkView(screen: item.screen) { linking = nil }
      }
      .sheet(item: $editing) { item in
        DeviceSettingsView(screen: item.screen) { editing = nil }
      }
    } else {
      NavigationStack {
        VStack(spacing: 16) {
          Text("Run the app on a network")
          Button("Try the demo") { model.choose(.demo) }
        }
        .navigationTitle("Insteon")
      }
    }
  }

  private func open(_ action: DeviceLinkAction, _ device: InsteonAddress?) {
    if let screen = model.linkScreen(action, device: device) { linking = Linking(screen: screen) }
  }
}

/// A screen that adds or removes a device, presented in a sheet.
private struct Linking: Identifiable {
  let id = UUID()
  let screen: DeviceLinkScreen<AppNetwork>
}

/// A device's settings, presented in a sheet.
private struct Editing: Identifiable {
  let id = UUID()
  let screen: DeviceSettingsScreen<AppNetwork>
}

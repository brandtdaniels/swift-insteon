import Foundation
import InsteonClient
import InsteonCore
import SwiftUI

/// The app's first view: the choice of network, then the devices and scenes screens as tabs.
public struct AppRootView: View {
  @State private var model: AppModel
  @State private var linking: Linking?
  @State private var editing: Editing?

  /// Creates the view from the process's launch arguments. A pairing is kept in the app's support
  /// directory, its credential in the Keychain.
  public init(arguments: [String]) {
    let store = PairingStore(
      directory: URL.applicationSupportDirectory.appendingPathComponent("Insteon", isDirectory: true),
      secrets: KeychainSecretStore(service: "Insteon pairing"))
    _model = State(initialValue: AppModel(arguments: arguments, store: store))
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
        if let name = model.pairedName {
          NavigationStack { PairedNetworkView(model: model, name: name) }
            .tabItem { Label("Network", systemImage: "network") }
        }
      }
      .id(model.identity)
      .alert("Pairing", isPresented: pairingNoticeShows) {
        Button("OK") { model.dismissPairingNotice() }
      } message: {
        Text(model.pairingNotice ?? "")
      }
      .sheet(item: $linking) { item in
        DeviceLinkView(screen: item.screen) { linking = nil }
      }
      .sheet(item: $editing) { item in
        DeviceSettingsView(screen: item.screen) { editing = nil }
      }
    } else {
      NavigationStack {
        PairingView(model: model)
          .navigationTitle("Insteon")
      }
      .task { await model.restore() }
    }
  }

  private var pairingNoticeShows: Binding<Bool> {
    Binding(get: { model.pairingNotice != nil }, set: { if !$0 { model.dismissPairingNotice() } })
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

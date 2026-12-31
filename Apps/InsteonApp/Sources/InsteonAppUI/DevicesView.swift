import InsteonService
import SwiftUI

/// The devices screen's view: a list with an on and off switch per device.
public struct DevicesView<Network: DeviceQuerying & DeviceCommanding>: View {
  @State private var screen: DevicesScreen<Network>

  private let add: (() -> Void)?
  private let remove: ((DeviceRow) -> Void)?
  private let settings: ((DeviceRow) -> Void)?

  /// Creates the view over a screen that already exists. `add`, `remove` and `settings` open the screen that does each, where the
  /// app has one.
  public init(screen: DevicesScreen<Network>, add: (() -> Void)? = nil, remove: ((DeviceRow) -> Void)? = nil, settings: ((DeviceRow) -> Void)? = nil) {
    _screen = State(initialValue: screen)
    self.add = add
    self.remove = remove
    self.settings = settings
  }

  public var body: some View {
    List(screen.rows) { row in
      HStack {
        VStack(alignment: .leading) {
          Text(row.title)
          Text(row.subtitle).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Text(Self.text(for: row.level)).foregroundStyle(.secondary)
        if row.canSwitch {
          // Two plain buttons in one list row both fire on a tap anywhere in the row on iOS, so each is borderless.
          Button("On") { Task { await screen.turn(row, on: true) } }
            .buttonStyle(.borderless).disabled(screen.isBusy(row))
          Button("Off") { Task { await screen.turn(row, on: false) } }
            .buttonStyle(.borderless).disabled(screen.isBusy(row))
        }
      }
      .contextMenu {
        if let settings { Button("Settings") { settings(row) } }
        if let remove { Button("Remove device", role: .destructive) { remove(row) } }
      }
    }
    .toolbar {
      if let add { ToolbarItem(placement: .primaryAction) { Button("Add device", action: add) } }
    }
    .overlay {
      if screen.isLoading && screen.rows.isEmpty {
        ProgressView()
      } else if screen.isEmpty {
        Text("No devices").foregroundStyle(.secondary)
      } else if screen.rows.isEmpty, let failure = screen.failure {
        VStack(spacing: 12) {
          Text(failure).foregroundStyle(.secondary)
          Button("Try again") { Task { await screen.load() } }
        }
      }
    }
    .safeAreaInset(edge: .top) {
      if !screen.rows.isEmpty, let failure = screen.failure {
        HStack {
          Text(failure).font(.footnote)
          Spacer()
          Button("Try again") { Task { await screen.load() } }
        }
        .padding(.horizontal)
      }
    }
    .alert("Couldn't send", isPresented: Binding(get: { screen.notice != nil }, set: { if !$0 { screen.notice = nil } })) {
      Button("OK") { screen.notice = nil }
    } message: {
      Text(screen.notice ?? "")
    }
    .navigationTitle("Devices")
    .task { await screen.load() }
  }

  private static func text(for level: DeviceRow.Level) -> String {
    switch level {
    case .unknown: "Unknown"
    case .off: "Off"
    case let .percent(value): "\(value)%"
    }
  }
}

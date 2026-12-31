import InsteonClient
import SwiftUI

/// The view of a device's settings, the same on iPhone, iPad and Mac.
public struct DeviceSettingsView<Network: DeviceSettingsEditing>: View {
  @State private var screen: DeviceSettingsScreen<Network>
  private let close: () -> Void

  /// Creates the view over a screen that already exists.
  public init(screen: DeviceSettingsScreen<Network>, close: @escaping () -> Void) {
    _screen = State(initialValue: screen)
    self.close = close
  }

  public var body: some View {
    NavigationStack {
      List {
        if let failure = screen.failure {
          Section {
            Text(failure).foregroundStyle(.red)
            Button("Try again") { Task { await screen.load() } }
          }
        }
        if let status = screen.status { Section { Text(status).foregroundStyle(.secondary) } }
        ForEach(screen.rows) { row in
          VStack(alignment: .leading) {
            SettingValue(row: row) { value in Task { await screen.change(row, to: value) } }
              .disabled(screen.isBusy || !row.isWritable)
            Text(row.summary).font(.caption).foregroundStyle(.secondary)
            if row.isUnverified { Text("The device catalog isn't sure about this setting.").font(.caption).foregroundStyle(.orange) }
          }
        }
      }
      .overlay { if screen.isBusy { ProgressView() } }
      .navigationTitle("Settings")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) }
      }
      .alert("Change this setting?", isPresented: Binding(get: { screen.warning != nil }, set: { if !$0 { screen.cancelChange() } })) {
        Button("Cancel", role: .cancel) { screen.cancelChange() }
        Button("Write it") {
          let accepted = screen.acceptChange()
          Task { await screen.send(accepted) }
        }
      } message: {
        Text(screen.warning ?? "")
      }
      .alert("Settings", isPresented: Binding(get: { screen.notice != nil }, set: { if !$0 { screen.notice = nil } })) {
        Button("OK") { screen.notice = nil }
      } message: {
        Text(screen.notice ?? "")
      }
    }
    .task { await screen.load() }
    #if os(macOS)
    .frame(minWidth: 420, minHeight: 480)
    #endif
  }
}

/// A setting's value: a choice where the service gives the choices, else a field to type it in.
private struct SettingValue: View {
  let row: SettingRow
  let change: (String) -> Void
  @State private var typed: String?
  @FocusState private var isTyping: Bool

  var body: some View {
    if let choices = row.choices, row.isWritable {
      Picker(row.title, selection: Binding(get: { row.value ?? "" }, set: { change($0) })) {
        if row.value.map(choices.contains) != true { Text(row.value ?? "Unknown").tag(row.value ?? "") }
        ForEach(choices, id: \.self) { Text($0).tag($0) }
      }
    } else {
      LabeledContent(row.title) {
        if row.isWritable {
          // The alert can turn a change down, so the field goes back to what the device holds once it is sent.
          TextField("Value", text: Binding(get: { typed ?? row.value ?? "" }, set: { typed = $0 }))
            .onSubmit { if let value = typed { change(value) }; typed = nil }
            // What was typed and never sent doesn't stay looking like the device's value.
            .focused($isTyping)
            .onChange(of: isTyping) { if !isTyping { typed = nil } }
            .onChange(of: row.value) { typed = nil }
            .multilineTextAlignment(.trailing)
        } else {
          Text(row.value ?? "Unknown")
        }
      }
    }
  }
}

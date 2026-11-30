import InsteonClient
import InsteonService
import SwiftUI

/// The scene editor's view, the same on iPhone, iPad and Mac: choose, review, consent, apply, result.
public struct SceneEditorView<Network: SceneManaging & DeviceQuerying & DeviceCommanding>: View {
  @State private var screen: SceneEditorScreen<Network>
  private let close: () -> Void

  /// Creates the view over an editor that already exists.
  public init(screen: SceneEditorScreen<Network>, close: @escaping () -> Void) {
    _screen = State(initialValue: screen)
    self.close = close
  }

  public var body: some View {
    NavigationStack {
      Group {
        switch screen.phase {
        case .loading: ProgressView()
        case let .unavailable(reason): unavailable(reason)
        case .editing: editing
        case .planning: progress("Planning. Nothing is written yet.")
        case .reviewing: reviewing
        case .applying: progress("Writing the records. Don't close this screen.")
        case .finished: finished
        }
      }
      .navigationTitle("Change scene")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", action: close).disabled(screen.blocksDismissal)
        }
      }
    }
    .task { await screen.load() }
    .interactiveDismissDisabled(screen.blocksDismissal)
    #if os(macOS)
    .frame(minWidth: 420, minHeight: 480)
    #endif
  }

  private func progress(_ text: String) -> some View {
    VStack(spacing: 12) {
      ProgressView()
      Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    .padding()
  }

  private func unavailable(_ reason: String) -> some View {
    VStack(spacing: 12) {
      Text("Members can't be changed here").font(.headline)
      Text(reason).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    .padding()
  }

  // MARK: Choosing

  private var editing: some View {
    List {
      if let notice = screen.notice { Section { Text(notice).foregroundStyle(.red) } }
      Section {
        if screen.members.isEmpty { Text("This scene has no members.").foregroundStyle(.secondary) }
        ForEach(screen.members) { member in
          HStack {
            VStack(alignment: .leading) {
              Text(member.title).strikethrough(member.isRemoved)
              Text(member.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(member.isRemoved ? "Keep" : "Remove") { screen.toggleRemoval(of: member.id) }.buttonStyle(.borderless)
          }
        }
      } header: {
        Text(screen.membersAreStale ? "Members (may be out of date)" : "Members")
      }
      if !screen.additions.isEmpty {
        Section("To add") {
          ForEach(screen.additions) { row in
            VStack(alignment: .leading) {
              HStack {
                Text(row.title)
                Spacer()
                Button("Undo") { screen.dropAddition(row.id) }.buttonStyle(.borderless)
              }
              Stepper(
                "On-level \(row.onLevelPercent)%",
                value: Binding(get: { row.onLevelPercent }, set: { screen.setLevel(of: row.id, percent: $0) }), in: 0...100, step: 5)
            }
          }
        }
      }
      Section("Devices that can join") {
        if screen.candidates.isEmpty { Text("No other devices.").foregroundStyle(.secondary) }
        ForEach(screen.candidates) { device in
          Button(device.title) { screen.add(device.id) }
        }
      }
      Section {
        Button("Review the change") { Task { await screen.plan() } }.disabled(!screen.canPlan)
      } footer: {
        Text("Reviewing writes nothing. You confirm on the next screen.")
      }
    }
  }

  // MARK: Review

  private var reviewing: some View {
    List {
      if let notice = screen.notice { Section { Text(notice).foregroundStyle(.red) } }
      if let review = screen.review {
        if !review.refusals.isEmpty {
          Section("This can't be applied") {
            ForEach(review.refusals) { finding in
              VStack(alignment: .leading, spacing: 6) {
                Text(finding.text)
                switch finding.action {
                case let .identify(address)?: Button("Identify the device") { Task { await screen.perform(.identify(address)) } }
                case .refresh?: Button("Refresh the scenes") { Task { await screen.perform(.refresh) } }
                case nil: EmptyView()
                }
              }
            }
          }
        }
        if !review.warnings.isEmpty {
          Section("Worth knowing") { ForEach(review.warnings) { Text($0.text) } }
        }
        Section("What would be written") {
          ForEach(review.steps) { step in
            VStack(alignment: .leading) {
              Text("\(step.id). \(step.text)")
              if let caution = step.caution { Text(caution).font(.caption).foregroundStyle(.orange) }
            }
          }
        }
        if review.steps.isEmpty {
          Section { Text("Nothing would change.") }
        }
        if review.canApply, let consentText = review.consentText {
          Section {
            Text(consentText)
            Toggle("I agree to write these records", isOn: Binding(get: { screen.consentGiven }, set: { screen.setConsent($0) }))
            Button("Write the records") { Task { await screen.apply() } }.disabled(!screen.canConfirm)
          } header: {
            Text("Confirm")
          }
        }
        Section { Button("Back to choosing") { screen.backToEditing() } }
      }
    }
  }

  // MARK: Result

  private var finished: some View {
    List {
      if let result = screen.result {
        Section {
          Text(result.title).font(.headline)
          Text(result.message)
        }
        if !result.stepLines.isEmpty {
          Section("Each step") { ForEach(result.stepLines, id: \.self) { Text($0).font(.footnote) } }
        }
        Section {
          if result.offersPlanAgain {
            Button("Plan again") { Task { await screen.planAgain() } }
          }
          if result.offersRefresh {
            Button("Refresh the scenes and plan again") { Task { await screen.refreshAndEditAgain() } }
          }
          Button("Done", action: close)
        }
      }
    }
  }
}

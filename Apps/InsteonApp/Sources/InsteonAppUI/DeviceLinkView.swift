import InsteonClient
import InsteonService
import SwiftUI

/// The view that adds or removes a device, the same on iPhone, iPad and Mac: name, review, consent, apply, result.
public struct DeviceLinkView<Network: DeviceLinking & DeviceCommanding & SceneManaging>: View {
  @State private var screen: DeviceLinkScreen<Network>
  private let close: () -> Void

  /// Creates the view over a screen that already exists.
  public init(screen: DeviceLinkScreen<Network>, close: @escaping () -> Void) {
    _screen = State(initialValue: screen)
    self.close = close
  }

  public var body: some View {
    NavigationStack {
      Group {
        switch screen.phase {
        case .editing: editing
        case .planning: progress("Planning. Nothing is written yet.")
        case .reviewing: reviewing
        case .applying: progress("Writing the records. Don't close this screen.")
        case .finished: finished
        }
      }
      .navigationTitle(screen.action == .add ? "Add device" : "Remove device")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", action: close).disabled(screen.phase.blocksDismissal)
        }
      }
    }
    .interactiveDismissDisabled(screen.phase.blocksDismissal)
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

  private var editing: some View {
    Form {
      if let notice = screen.notice { Section { Text(notice).foregroundStyle(.red) } }
      Section {
        TextField("Insteon address, such as 1A.2B.3C", text: $screen.addressText)
          .autocorrectionDisabled()
        Button("Review the change") { Task { await screen.plan() } }.disabled(!screen.canPlan)
      } footer: {
        Text("Reviewing writes nothing. You confirm on the next screen.")
      }
    }
    .formStyle(.grouped)
  }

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
                case .refresh?: Button("Read the databases") { Task { await screen.perform(.refresh) } }
                case nil: EmptyView()
                }
              }
            }
            if review.offersCascade {
              Button("Also take it out of those scenes") { Task { await screen.planWithScenes() } }
            }
          }
        }
        if !review.scenes.isEmpty {
          Section("Scenes") { ForEach(Array(review.scenes.enumerated()), id: \.offset) { Text($0.element) } }
        }
        if !review.warnings.isEmpty {
          Section("Worth knowing") { ForEach(review.warnings) { Text($0.text) } }
        }
        if !review.steps.isEmpty {
          Section("What would be written") {
            ForEach(review.steps) { step in
              VStack(alignment: .leading) {
                Text("\(step.id). \(step.text)")
                if let caution = step.caution { Text(caution).font(.caption).foregroundStyle(.orange) }
              }
            }
          }
        }
        if review.canApply, let consentText = review.consentText {
          Section("Confirm") {
            Text(consentText)
            Toggle("I agree to write these records", isOn: Binding(get: { screen.consentGiven }, set: { screen.setConsent($0) }))
            Button("Write the records") { Task { await screen.apply() } }.disabled(!screen.canConfirm)
          }
        }
        Section { Button("Back") { screen.backToEditing() } }
      }
    }
  }

  private var finished: some View {
    List {
      if let notice = screen.notice { Section { Text(notice).foregroundStyle(.red) } }
      if let result = screen.result {
        Section {
          Text(result.title).font(.headline)
          Text(result.message)
        }
        if !result.stepLines.isEmpty {
          Section("Each step") { ForEach(Array(result.stepLines.enumerated()), id: \.offset) { Text($0.element).font(.footnote) } }
        }
        Section {
          if result.offersPlanAgain {
            Button("Plan again") { Task { await screen.planAgain() } }
          }
          if result.offersRefresh {
            Button("Read the databases and plan again") { Task { await screen.refreshAndPlanAgain() } }
          }
          Button("Done", action: close)
        }
      }
    }
  }
}

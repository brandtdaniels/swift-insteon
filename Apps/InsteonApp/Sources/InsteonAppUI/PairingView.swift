import SwiftUI

/// What the app shows before a network is chosen: where to paste a pairing document, and the demo.
struct PairingView: View {
  let model: AppModel
  @State private var document = ""

  var body: some View {
    Form {
      Section {
        TextEditor(text: $document)
          .frame(minHeight: 120)
          .font(.body.monospaced())
          .autocorrectionDisabled()
          .accessibilityLabel("Pairing document")
        Button("Pair") { Task { await model.pair(document) } }
          .disabled(document.isEmpty)
      } header: {
        Text("Pairing document")
      } footer: {
        Text(model.pairingNotice ?? "Paste the document that insteon-server pair shows. It holds a credential, shown once. The server has to be reachable from this device, which --advertise-url can say.")
      }
      Section {
        Button("Try the demo") { model.choose(.demo) }
      }
    }
  }
}

/// The paired network's name, and the way to forget it.
struct PairedNetworkView: View {
  let model: AppModel
  let name: String

  var body: some View {
    Form {
      Section {
        Text(name)
        Button("Forget this network", role: .destructive) { Task { await model.forget() } }
      }
    }
    .navigationTitle("Network")
  }
}

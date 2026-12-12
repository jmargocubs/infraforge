// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UIKit

struct ProbeView: View {
    @Bindable var model: ProbeModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Test server") {
                    TextField("Host", text: $model.host)
                    TextField("Port", text: $model.port).keyboardType(.numberPad)
                    TextField("User", text: $model.username)
                    TextField("Tunnel port", text: $model.servicePort).keyboardType(.numberPad)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: [model.host, model.port, model.username, model.servicePort]) {
                    model.settingsChanged()
                }

                Section("This device's key") {
                    Text(model.keyStatus)
                    if !model.publicKey.isEmpty {
                        Button("Copy public key") { UIPasteboard.general.string = model.publicKey }
                    }
                }

                if let host = model.unknownHost {
                    Section("New server") {
                        Text(host.fingerprint).font(.footnote.monospaced()).textSelection(.enabled)
                        Text("Compare with ssh-keygen -lf on the server before trusting.")
                        Button("Trust this server") { model.trustHost() }
                    }
                }
                if model.changedHost {
                    Section {
                        Label("The server's identity changed. Connection blocked.", systemImage: "exclamationmark.shield")
                            .foregroundStyle(.red)
                        Button("Forget the pinned key", role: .destructive) { model.forgetHost() }
                    }
                }

                Section("Checks") {
                    Button("Restricted report") { model.report() }
                    Button("Tunnel to service") { model.tunnel() }
                    Button("Docker (quick access)") { model.quickDocker() }
                    Button("Slow command (timeout and cancel)") { model.slowCommand() }
                    if model.running {
                        Button("Cancel", role: .cancel) { model.cancel() }
                    }
                    Button("Forget pinned host key", role: .destructive) { model.forgetHost() }
                }

                Section("Results") {
                    ForEach(Array(model.log.enumerated().reversed()), id: \.offset) { _, line in
                        Text(line).font(.footnote.monospaced())
                    }
                    ShareLink("Share redacted results", item: model.shareableLog)
                }
            }
            .navigationTitle("InfraForge Probe")
        }
    }
}

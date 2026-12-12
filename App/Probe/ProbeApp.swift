// SPDX-License-Identifier: MPL-2.0
// Milestone 1 connection test. Disposable: this is not the InfraForge interface.
import SwiftUI

@main
struct ProbeApp: App {
    @State private var model = ProbeModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ProbeView(model: model)
                // Keeps server details out of the app-switcher snapshot.
                .overlay {
                    if phase != .active {
                        Rectangle().fill(.background).ignoresSafeArea()
                    }
                }
        }
    }
}

import KettuKit
import SwiftUI

/// Where the composer goes on an archived session, which the host no longer takes messages for:
/// a bar that says so and holds Restore.
struct ArchivedBar: View {
  let model: SessionModel

  var body: some View {
    WithPerceptionTracking {
      let connected = model.host.state.isConnected
      NoComposerBar(icon: .archive) {
        Text("This session is archived and no longer takes messages.")
      } action: {
        Button("Restore") { model.host.unarchive(model.id) }
          .buttonStyle(.secondary(.small))
          .disabled(!connected)
      }
    }
  }
}

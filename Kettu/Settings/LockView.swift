import KettuKit
import SwiftUI

/// Face ID: requiring it to open Kettu and how long Kettu may be away before it asks again, then
/// the answers inside Kettu that ask for it too.
struct LockView: View {
  @Environment(\.appModelOptional) private var app: AppModel?
  @AppStorage(AppLock.unlockKey) private var openKettu = false
  @AppStorage(AppLock.delayKey) private var delay = 0
  @AppStorage(AppLock.allowKey) private var beforeAllowing = false
  @AppStorage(AppLock.fullAccessKey) private var beforeFullAccess = false

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          Toggle(isOn: $openKettu) {
            Label("Require Face ID to open Kettu", icon: .face)
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "While locked, Kettu hides your sessions, replies and artifacts, in the App Switcher too. Notifications still arrive and follow Show details on the Lock Screen. Sessions keep running on your computers."
            )
          }
        }

        if openKettu {
          Section {
            ForEach(AppLock.delays, id: \.self) { seconds in
              ChoiceRow(title: name(seconds), on: delay == seconds) { delay = seconds }
            }
          } header: {
            Text("Lock after")
          } footer: {
            FormFootnoteMark {
              Text("How long Kettu may be out of sight before it asks again.")
            }
          }
        }

        Section {
          Toggle(isOn: $beforeAllowing) {
            Label("Require it to allow a request", icon: .shieldCheck)
          }
          Toggle(isOn: $beforeFullAccess) {
            Label("Require it to choose Full access", icon: .shield)
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "Allowing asks for Face ID each time, here and on a notification, where only Deny shows until you unlock. Denying never asks."
            )
          }
        }
      }
      .formPage(Text("Face ID"))
      .animation(.easeInOut(duration: 0.25), value: openKettu)
      .kettuOnChange(of: openKettu) { _, enabled in app?.lock.setEnabled(enabled) }
    }
  }

  private func name(_ seconds: Int) -> Text {
    switch seconds {
    case 0: Text("Immediately")
    case 60: Text("1 minute")
    default: Text("\(seconds / 60) minutes")
    }
  }
}

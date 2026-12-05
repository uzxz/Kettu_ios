import KettuKit
import SwiftUI

/// The Kettu account: who it is, changed on kettu.sh; the plan with its two limits; every app
/// signed in to it, one signed out by a swipe; and deleting the account on kettu.sh. The app sells
/// nothing and links to no purchase.
struct AccountView: View {
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var clients: [AccountClient]?
  @State private var failed = false
  @State private var problem: String?

  var body: some View {
    WithPerceptionTracking {
      Form {
        if let account = app.account.account {
          Section {
            profile(account).formBareRow()
          } footer: {
            FormFootnoteMark {
              Text("Your name, photo and email are changed on kettu.sh.")
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
            }
          }
          if let plan = account.plan {
            Section {
              if let limits = PlanLimits(account: account) {
                VStack(spacing: 12) {
                  AccountLimitBar(
                    title: Text("Devices"), value: Text(limits.devicesCount), fraction: limits.devicesFraction,
                    large: true)
                  AccountLimitBar(
                    title: Text("Cloud storage"), value: Text(verbatim: limits.storageInPlanUnit),
                    fraction: limits.storageFraction, large: true)
                }
                .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
              }
            } header: {
              Text(LocalizedStringResource("Subscription plan", defaultValue: "Plan"))
              Spacer(minLength: 8)
              Pill(Text(verbatim: plan.name))
            } footer: {
              FormFootnoteMark {
                Text("Every app signed in to your account counts as a device, your computers included.")
              }
            }
          }
        }
        Section {
          devices
        } header: {
          Text("Signed in on")
        } footer: {
          FormFootnoteMark {
            Text("Swipe a row to sign it out. A computer you sign out stays paired and still works on your own network.")
          }
        }
        Section {
          Link(destination: app.account.manageURL) {
            LabeledContent {
              Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
            } label: {
              Label("Delete account…", icon: .trash).labelStyle(DangerLabelStyle())
            }
          }
        } footer: {
          FormFootnoteMark {
            Text("Opens kettu.sh, where you export your data or delete the account.")
          }
        }
      }
      .formPage(Text("Account"))
      .task {
        await app.account.refresh()
        await load()
      }
      .refreshable {
        await app.account.refresh()
        await load()
      }
      .kettuOnChange(of: app.account.isSignedIn) { if !app.account.isSignedIn { dismiss() } }
      .alert(
        "Couldn't sign out the device", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(problem ?? "")
      }
    }
  }

  /// The picture, name and email (`.hero`), and where they change.
  private func profile(_ account: SignedInAccount) -> some View {
    VStack(spacing: 0) {
      AccountAvatar(name: account.profile.displayName, url: account.profile.avatarURL, size: 76)
      Text(verbatim: account.profile.displayName)
        .font(Typography.scaled(21, .semibold, relativeTo: .title3))
        .tracking(-0.4)
        .lineLimit(1)
        .padding(.top, 10)
      if account.profile.name != nil {
        Text(verbatim: account.profile.email)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .padding(.top, 1)
      }
      Link(destination: app.account.manageURL) {
        HStack(spacing: 5) {
          Text("Change on kettu.sh")
          Image(icon: .external).font(Typography.icon(13))
        }
      }
      .buttonStyle(.secondary(.small))
      .padding(.top, 12)
      .accessibilityLabel("Change name, photo and email on kettu.sh")
    }
    .padding(.top, 10)
    .padding(.horizontal, 24)
  }

  @ViewBuilder private var devices: some View {
    if let clients {
      ForEach(clients) { client in
        DeviceRow(client: client)
          .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !client.current {
              Button(role: .destructive) {
                signOut(client)
              } label: {
                Label("Sign out", icon: .logout)
              }
            }
          }
      }
    } else if failed {
      HStack {
        Text("Couldn't load the devices.").foregroundStyle(Palette.ink3)
        Spacer()
        Button("Try again") { Task { await load() } }
      }
    } else {
      FormLoadingRow()
    }
  }

  private func load() async {
    do {
      clients = try await app.account.clients()
      failed = false
    } catch {
      if clients == nil { failed = true }
    }
  }

  private func signOut(_ client: AccountClient) {
    withAnimation { clients?.removeAll { $0.id == client.id } }
    Task {
      do {
        try await app.account.signOutClient(client.id)
      } catch {
        problem = error.localizedDescription
      }
      await load()
      await app.account.refresh()
    }
  }
}

/// An app signed in to the account: its system or device, its name, which Kettu with its system,
/// and when it was last active; this one named as this device.
private struct DeviceRow: View {
  let client: AccountClient

  var body: some View {
    HStack(spacing: 0) {
      TwoLineLabelView(title: Text(verbatim: client.name), note: Text(verbatim: client.kettuLine)) {
        if client.isComputer {
          HostIcon(client.hostInfo, size: 19, relativeTo: .callout)
        } else {
          Image(icon: client.kind == .web ? .globe : client.isTablet ? .tablet : .phone)
        }
      }
      Spacer(minLength: 8)
      if client.current {
        Pill(Text("This \(UIDevice.current.model)"))
      } else if let seen = client.lastSeen() {
        Text(verbatim: seen).font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// A row's label with a second line, led by any mark.
private struct TwoLineLabelView<Icon: View>: View {
  let title: Text
  let note: Text
  @ViewBuilder var icon: Icon

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 1) {
        title.lineLimit(1)
        note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
    } icon: {
      icon
    }
  }
}

extension AccountClient {
  /// "Kettu 0.2.1 · macOS", "Kettu daemon 0.2.1 · Linux".
  var kettuLine: String {
    let app: String =
      switch (kind, version) {
      case (.daemon, let version?): String(localized: "Kettu daemon \(version)")
      case (.web, _): String(localized: "Kettu on the web")
      case (_, let version?): String(localized: "Kettu \(version)")
      default: appName
      }
    let formattedOS = DevicePlatform.name(os)
    return formattedOS.isEmpty ? app : "\(app) · \(formattedOS)"
  }

  var isTablet: Bool {
    DevicePlatform.name(os).lowercased().hasPrefix("ipados") || name.localizedCaseInsensitiveContains("iPad")
  }

  /// When it last used the account, as a row's end says it: Now, a time today, Yesterday, a day.
  func lastSeen(now: Date = .now, calendar: Calendar = .current) -> String? {
    guard let lastUsedAt else { return nil }
    if now.timeIntervalSince(lastUsedAt) < 5 * 60 { return String(localized: "Now") }
    if calendar.isDate(lastUsedAt, inSameDayAs: now) { return lastUsedAt.formatted(date: .omitted, time: .shortened) }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(lastUsedAt, inSameDayAs: yesterday)
    {
      return String(localized: "Yesterday")
    }
    return lastUsedAt.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// Cloud storage as one bar of what is used.
struct StorageBar: View {
  /// "1.2 of 10 GB".
  let line: String
  let fraction: Double

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      LabeledContent {
        Text(verbatim: line).monospacedDigit()
      } label: {
        Label("Cloud storage", icon: .cloud)
      }
      GeometryReader { geo in
        Capsule().fill(Palette.ringTrack)
          .overlay(alignment: .leading) {
            Capsule().fill(Palette.limitOk).frame(width: geo.size.width * min(max(fraction, 0), 1))
          }
      }
      .frame(height: 6)
      .accessibilityHidden(true)
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}

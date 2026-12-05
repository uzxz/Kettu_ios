import AuthenticationServices
import KettuKit
import SwiftUI
import UserNotifications

/// The pages under You, each a route so You, Search and a gallery reach them the same way.
enum YouPage: Hashable {
  case account, name, notifications, lock, input, appearance, appIcon, storage, connection, help, whatsNew, about,
    acknowledgements

  @MainActor @ViewBuilder var view: some View {
    switch self {
    case .account: AccountView()
    case .name: DeviceNameSettingView()
    case .notifications: NotificationsView()
    case .lock: LockView()
    case .input: InputSettingsView()
    case .appearance: AppearanceView()
    case .appIcon: AppIconView()
    case .storage: StorageView()
    case .connection: ConnectionView()
    case .help: HelpView()
    case .whatsNew: WhatsNewView()
    case .about: AboutView()
    case .acknowledgements: AcknowledgementsView()
    }
  }
}

/// You, from the account's picture: the account, the computers and what is on them, this iPhone's
/// own settings, the connection and About, each a tap away.
struct YouView: View {
  @Environment(\.appModel) private var app
  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @AppStorage(AppLock.unlockKey) private var faceID = false
  @AppStorage(RunningSendMode.storageKey) private var runningSendMode = RunningSendMode.queue
  @AppStorage("appearance") private var appearance = Appearance.system
  @AppStorage(PlanLimitDisplayMode.storageKey) private var planLimitDisplayMode = PlanLimitDisplayMode.used
  @State private var icon = AppIconChoice.current
  @State private var failure: SignInFailure?
  @State private var confirmingSignOut = false
  /// The routines turned on across the connected computers, once they answered.
  @State private var routinesOn: Int?
  /// What this iPhone keeps that its computers hold too, once measured.
  @State private var stored: Int64?

  /// Which hosts are online, so what they hold is read again as one connects.
  private var online: [String] { app.hosts.filter { $0.state.isConnected }.map(\.id) }

  var body: some View {
    WithPerceptionTracking {
      let account = app.account.account
      let device = UIDevice.current.model
      Form {
        Section {
          if let account {
            NavigationLink(value: AppRoute.you(.account)) {
              YouAccountCard(account: account)
            }
            .kettuNavigationLinkIndicatorVisibility(.hidden)
            .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
          } else {
            Button(action: signIn) {
              SignInCard()
            }
            .disabled(app.account.isSigningIn)
            .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
          }
          if app.star.shown(app) {
            StarCard().padding(.top, 14).formBareRow().transition(.opacity)
          }
        } footer: {
          if app.star.shown(app) {
            FormFootnoteMark { app.star.cardViaText(app) }
          }
        }

        Section("Computers") {
          ForEach(app.hosts) { computer($0) }
          NavigationLink(value: AppRoute.addComputer) {
            Label("Add a computer…", icon: .plus)
          }
        }

        Section("On your computers") {
          NavigationLink(value: AppRoute.bots(hostId: nil)) {
            LabeledContent {
              if app.totalBotCount > 0 {
                CountBadge(count: app.totalBotCount, blue: true)
              }
            } label: {
              Label("Bots", icon: .bot)
            }
          }
          if let host = marketHost {
            NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .all)) {
              Label("Marketplace", icon: .marketplace)
            }
            NavigationLink(value: AppRoute.routines(hostId: nil)) {
              LabeledContent {
                if let routinesOn { Text("\(routinesOn) on") }
              } label: {
                Label("Routines", icon: .routines)
              }
            }
            NavigationLink(value: AppRoute.usage(hostId: nil)) {
              LabeledContent {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                  if let fullest = YouUsage.fullest(
                    app, now: context.date.timeIntervalSince1970 * 1000, mode: planLimitDisplayMode)
                  {
                    HStack(spacing: 5) {
                      LimitRing(
                        window: fullest.window, size: 15, showRemaining: planLimitDisplayMode.showsRemaining)
                      Text(verbatim: fullest.line)
                    }
                  }
                }
              } label: {
                Label("Usage", icon: .usage)
              }
            }
          }
        }

        Section {
          NavigationLink(value: AppRoute.you(.name)) {
            LabeledContent {
              Text(verbatim: app.deviceName)
            } label: {
              Label("Name", icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
            }
          }
          NavigationLink(value: AppRoute.you(.notifications)) {
            LabeledContent {
              NotificationsModel.shared.authorization.isAllowed ? Text("On") : Text("Off")
            } label: {
              Label("Notifications", icon: .bell)
            }
          }
          NavigationLink(value: AppRoute.you(.lock)) {
            LabeledContent {
              faceID ? Text("On") : Text("Off")
            } label: {
              Label("Face ID", icon: .face)
            }
          }
          NavigationLink(value: AppRoute.you(.input)) {
            LabeledContent {
              Text(runningSendMode.name)
            } label: {
              Label("Input", icon: .keyboard)
            }
          }
          NavigationLink(value: AppRoute.you(.appearance)) {
            LabeledContent {
              Text(appearance.name)
            } label: {
              Label("Appearance", icon: .appearance)
            }
          }
          NavigationLink(value: AppRoute.language) {
            LabeledContent {
              app.language.shownName
            } label: {
              Label("Language", icon: .language)
            }
          }
          NavigationLink(value: AppRoute.you(.appIcon)) {
            LabeledContent {
              AppIconValue(choice: icon)
            } label: {
              Label("App icon", icon: .apps)
            }
          }
          NavigationLink(value: AppRoute.you(.storage)) {
            LabeledContent {
              if let stored { Text(verbatim: StoredPart.bytes(stored)) }
            } label: {
              Label("Storage", icon: .database)
            }
          }
        } header: {
          Text("This \(device)")
        }

        let relayUse = RelayUse(app: app)
        Section {
          NavigationLink(value: AppRoute.you(.connection)) {
            LabeledContent {
              relayValue(for: relayUse)
                .lineLimit(1)
            } label: {
              Label("Relay", icon: .relay)
            }
          }
        } header: {
          Text("Connection")
        } footer: {
          if account == nil {
            FormFootnoteMark {
              if relayUse.hasOwnRelay {
                Text(
                  "Without an account this \(device) uses your computers' own relays or your own network, and gets no notifications."
                )
              } else {
                Text(
                  "Without an account this \(device) reaches your computers on your own network or VPN only, and gets no notifications."
                )
              }
            }
          }
        }

        Section("About") {
          NavigationLink(value: AppRoute.you(.help)) {
            Label("Help", icon: .help)
          }
          NavigationLink(value: AppRoute.you(.whatsNew)) {
            Label("What's new", icon: .sparkles)
          }
          NavigationLink(value: AppRoute.you(.about)) {
            LabeledContent {
              Text(verbatim: AboutView.version)
            } label: {
              Label("About Kettu", icon: .info)
            }
          }
        }

        if account != nil {
          Section {
            DestructiveRow(title: Text("Sign out")) { confirmingSignOut = true }
              .fontWeight(.medium)
              .signOutConfirmation(isPresented: $confirmingSignOut) { Task { await app.account.signOut() } }
          }
        }
      }
      .formPage(Text("You"))
      .animation(.easeInOut(duration: 0.3), value: app.star.shown(app))
      .task { await app.account.refresh() }
      .task { await NotificationsModel.shared.refreshAuthorization() }
      .task(id: online) { await app.star.refresh(app) }
      .task(id: online) { await countRoutines() }
      .task { stored = await StoredPart.total(app) }
      .onAppear { icon = AppIconChoice.current }
      .alert(
        "Couldn't sign in", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
        presenting: failure
      ) { failure in
        if failure == .deviceLimit { Link("Manage devices on kettu.sh", destination: app.account.devicesURL) }
        Button("OK", role: .cancel) {}
      } message: { failure in
        Text(failure.notice)
      }
    }
  }

  /// The computer the Marketplace opens on: the one chosen on Home's top bar, else the first
  /// online, else the first; nil without any.
  private var marketHost: HostModel? {
    app.hostFilter.flatMap { app.host($0) } ?? app.hosts.first(where: \.state.isConnected) ?? app.hosts.first
  }

  /// One computer: its system's logo and name, then how it is reached with its mark (never truncated).
  private func computer(_ host: HostModel) -> some View {
    NavigationLink(value: AppRoute.host(host.id)) {
      HStack(spacing: 12) {
        Label {
          Text(verbatim: host.displayName)
            .lineLimit(1)
            .truncationMode(.middle)
        } icon: {
          HostIcon(host.info, size: 19, relativeTo: .callout)
        }
        Spacer(minLength: 8)
        HStack(spacing: 6) {
          ConnectionMark(signal: host.signal, size: 8)
          Text(verbatim: connection(host))
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .layoutPriority(1)
      }
    }
  }

  /// How a computer is reached, with localized official relay region names and no offline timestamp.
  private func connection(_ host: HostModel) -> String {
    let main = app.account.services.relay
    switch (host.signal, host.reach) {
    case (.offline, _): return String(localized: "Offline")
    case (.online, .relay(let origin, let region)?)
    where RelayUse.isOwnReach(origin: origin, region: region, main: main):
      return String(localized: "Own relay · \(OwnRelay.name(origin))")
    case (.online, .relay(let origin, _)?):
      let name = app.account.regionStatus.name(origin, main: main)
      return String(localized: "Official relay · \(name)")
    default: return host.homeConnection
    }
  }

  /// 展示当前中继状态：官方区域与延迟、自建中继域名、混合连接，或关闭/需要账号/连不上/没在用。
  private func relayValue(for use: RelayUse) -> Text {
    let main = app.account.services.relay
    switch use.summary {
    case .signedOut: return Text("Needs an account")
    case .off: return Text("Off")
    case .kettu(let origins):
      guard let origin = origins.first else { return Text("Connected") }
      let name = app.account.regionStatus.name(origin, main: main)
      if let time = app.account.regionStatus.roundTrip(origin) { return Text(verbatim: "\(name) · \(time)") }
      return Text(verbatim: name)
    case .own(let origins):
      guard let origin = origins.first else { return Text("Connected") }
      let name = OwnRelay.name(origin)
      if origins.count > 1 { return Text(verbatim: "\(name) +\(origins.count - 1)") }
      return Text(verbatim: name)
    case .both(let kettu, let own):
      guard let origin = kettu.first else { return Text("Connected") }
      let name = app.account.regionStatus.name(origin, main: main)
      if let ownOrigin = own.first {
        return Text(verbatim: "\(name) + \(OwnRelay.name(ownOrigin))")
      }
      return Text("\(name) · own relay")
    case .unreachable: return Text("Can't reach")
    case .standby: return Text("Not in use")
    }
  }

  private func countRoutines() async {
    var count: Int?
    for host in app.hosts where host.state.isConnected {
      guard let routines = try? await host.client.routines().routines else { continue }
      count = (count ?? 0) + routines.count { $0.state == .on }
    }
    routinesOn = count
  }

  private func signIn() {
    Task {
      if case .signedOut(_, let failed?) = await app.account.signIn(using: webAuthenticationSession) {
        failure = failed
      }
    }
  }
}

/// The fullest week among the plans of the computers' agents, for You's Usage row.
enum YouUsage {
  struct Fullest {
    var window: CardWindow
    /// "72% of Claude Max's week", or in left mode, "28% left of Claude Max's week".
    var line: String
  }

  @MainActor static func fullest(
    _ app: AppModel, now: Double, mode: PlanLimitDisplayMode = .used
  ) -> Fullest? {
    let cards = PlanCard.cards(app.hosts, readings: app.planReadings).cards
    let week = 7 * 86_400_000.0
    func pick(_ window: (PlanCard) -> CardWindow?) -> (PlanCard, CardWindow)? {
      cards.compactMap { card in window(card).map { (card, $0) } }
        .max { a, b in a.1.reached != b.1.reached ? !a.1.reached : a.1.percent < b.1.percent }
    }
    guard
      let (card, window) = pick({ $0.limits.tightest(now: now, length: week) })
        ?? pick({ $0.limits.tightest(now: now) })
    else { return nil }
    let share = UsageFormat.wholePercent(Double(window.shownPercent(in: mode)))
    let plan = card.plan ?? card.name
    let line: String
    if mode == .left {
      line =
        window.limit.length == week
        ? String(localized: "\(share) left of \(plan)'s week")
        : String(localized: "\(share) left of \(plan)'s \(window.limit.windowName)")
    } else {
      line =
        window.limit.length == week
        ? String(localized: "\(share) of \(plan)'s week")
        : String(localized: "\(share) of \(plan)'s \(window.limit.windowName)")
    }
    return Fullest(window: window, line: line)
  }
}

/// The account at the top of You (`.acct`): its picture, name with the plan, and email, then the
/// plan's two limits as small bars.
private struct YouAccountCard: View {
  let account: SignedInAccount

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        AccountAvatar(name: account.profile.displayName, url: account.profile.avatarURL, size: 56)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 8) {
            Text(verbatim: account.profile.displayName)
              .font(Typography.scaled(18, .semibold, relativeTo: .headline))
              .lineLimit(1)
            if let plan = account.plan { Pill(Text(verbatim: plan.name)) }
          }
          if account.profile.name != nil {
            Text(verbatim: account.profile.email)
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 4)
        Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
      }
      if let limits = PlanLimits(account: account) {
        HStack(alignment: .top, spacing: 16) {
          AccountLimitBar(title: Text("Devices"), value: Text(limits.devicesCount), fraction: limits.devicesFraction)
          AccountLimitBar(
            title: Text("Cloud storage"), value: Text(verbatim: limits.storageInPlanUnit),
            fraction: limits.storageFraction)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// One of the plan's limits as a label, its count and a bar (`.lim-h`, `.bar`); `large` is the
/// account page's one-column size.
struct AccountLimitBar: View {
  let title: Text
  let value: Text
  let fraction: Double
  var large = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        title.foregroundStyle(large ? Palette.ink : Palette.ink3)
          .allowsTightening(true)
          .frame(maxWidth: .infinity, alignment: .leading)
        value.monospacedDigit()
          .fontWeight(large ? .regular : .medium)
          .foregroundStyle(large ? Palette.ink2 : Palette.ink)
      }
      .font(Typography.scaled(large ? 14.5 : 12.5, relativeTo: .footnote))
      .lineLimit(1)
      GeometryReader { geo in
        Capsule().fill(Palette.ringTrack)
          .overlay(alignment: .leading) {
            Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
          }
      }
      .frame(height: 6)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
  }

  private var color: Color {
    fraction >= 1 ? Palette.limitBad : fraction >= 0.9 ? Palette.limitWarn : Palette.limitOk
  }
}

/// The account card while signed out: the fox, Sign in to Kettu and what it brings.
private struct SignInCard: View {
  var body: some View {
    HStack(spacing: 12) {
      FoxMark(size: 52)
      VStack(alignment: .leading, spacing: 2) {
        Text("Sign in to Kettu")
          .font(Typography.scaled(18, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
        Text("Reach your computers from any network, and hear from them when an agent needs you.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .lineSpacing(1.5)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// The chosen app icon at a row's end: its picture and name.
struct AppIconValue: View {
  let choice: AppIconChoice

  var body: some View {
    HStack(spacing: 6) {
      choice.preview.resizable().frame(width: 22, height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        // The Ink icon is nearly the dark card's color, so it gets an edge there.
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color(light: 0x000000, 0, dark: 0xFFFFFF, 0.16), lineWidth: 0.5))
      Text(verbatim: choice.name)
    }
  }
}

extension UNAuthorizationStatus {
  /// Whether iOS lets Kettu show notifications.
  var isAllowed: Bool {
    switch self {
    case .authorized, .provisional, .ephemeral: true
    default: false
    }
  }
}

/// The plan's two limits, devices and cloud storage, as the account service sends them.
struct PlanLimits {
  let plan: AccountPlan
  let usage: AccountUsage

  init?(account: SignedInAccount) {
    guard let plan = account.plan, let usage = account.usage else { return nil }
    self.plan = plan
    self.usage = usage
  }

  var storageFraction: Double { Double(usage.storageBytes) / Double(max(plan.storageBytes, 1)) }
  var devicesFraction: Double { Double(usage.devices) / Double(max(plan.maxDevices, 1)) }

  /// "3 of 5 devices".
  var devicesLine: LocalizedStringKey { "\(usage.devices) of \(plan.maxDevices) devices" }
  /// "3 of 5", "3 / 5" in Chinese.
  var devicesCount: LocalizedStringKey { "\(String(usage.devices)) of \(String(plan.maxDevices))" }

  /// "0.2 of 1 GB": what is used in the plan's own unit, as the limit bars say it.
  var storageInPlanUnit: String {
    let limit = plan.storageBytes
    let (unit, scale): (String, Double) =
      limit >= 1 << 40 ? ("TB", Double(1 << 40)) : limit >= 1 << 30 ? ("GB", Double(1 << 30)) : ("MB", Double(1 << 20))
    func figure(_ bytes: Int64) -> String {
      (Double(bytes) / scale).formatted(.number.precision(.fractionLength(0...1)))
    }
    return String(localized: "\(figure(usage.storageBytes)) of \(figure(limit)) \(unit)")
  }

  /// "1.2 of 10 GB", the unit said once when both share it.
  var storageLine: String { Self.storageLine(used: usage.storageBytes, limit: plan.storageBytes) }

  static func storageLine(used: Int64, limit: Int64) -> String {
    let used = bytes(used)
    let limit = bytes(limit)
    let unit = limit.split(separator: " ").last.map(String.init) ?? ""
    let shown = !unit.isEmpty && used.hasSuffix(" " + unit) ? String(used.dropLast(unit.count + 1)) : used
    return String(localized: "\(shown) of \(limit)")
  }

  /// Bytes as the plan names them, in binary units: 1 GB for 1 GiB.
  static func bytes(_ count: Int64) -> String {
    count.formatted(.byteCount(style: .memory, allowedUnits: [.mb, .gb, .tb], spellsOutZero: false))
  }
}

extension View {
  /// Asks before signing out, which ends reaching hosts through the relay.
  func signOutConfirmation(isPresented: Binding<Bool>, signOut: @escaping () -> Void) -> some View {
    confirmationDialog("Sign out of Kettu?", isPresented: isPresented, titleVisibility: .visible) {
      Button("Sign out", role: .destructive, action: signOut)
    } message: {
      Text("Hosts reached through the relay stay on this \(UIDevice.current.model) and connect again once you sign in.")
    }
  }
}

/// This device's name on the hosts it pairs with from now on, suggested from the account's name.
struct DeviceNameSettingView: View {
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @FocusState private var focused: Bool

  private var cleaned: String? { normalizedDeviceName(name) }

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          TextField(app.suggestedDeviceName, text: $name)
            .focused($focused)
            .submitLabel(.done)
            .onSubmit(save)
        } footer: {
          FormFootnoteMark {
            Text(
              "Computers you pair with from now on show this name. To change it on a computer this \(UIDevice.current.model) already reaches, open that computer's page."
            )
          }
        }
      }
      .formPage(Text("Name"))
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save", action: save).disabled(cleaned == nil || cleaned == app.deviceName)
        }
      }
      .onAppear {
        name = app.deviceName
        focused = true
      }
    }
  }

  private func save() {
    guard let cleaned else { return }
    app.chosenDeviceName = cleaned == app.suggestedDeviceName ? nil : cleaned
    dismiss()
  }
}

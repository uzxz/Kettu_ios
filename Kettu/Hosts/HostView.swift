import KettuKit
import SwiftUI

/// One computer's page: its head with how it is reached and its sessions, what this device is on
/// it, its agents with a switch each, its projects, what the owner manages there, and unpairing.
/// An offline computer's page draws from what this device saved, with what waits for it.
struct HostView: View {
  let host: HostModel
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      if host.wasRemoved {
        HostRemovedView(host: host)
      } else if host.belongsElsewhere(signedIn: app.account.account?.profile.id) {
        HostOtherAccountView(host: host)
      } else {
        HostPageContent(host: host)
      }
    }
  }
}

private struct HostPageContent: View {
  let host: HostModel
  @Environment(\.appModel) private var app
  @State private var confirmRemove = false
  @State private var renaming = false
  @State private var today: UsageTotal?
  @State private var routines: [Routine]?
  @State private var failure: String?
  @State private var openingFolder = false
  @State private var iconPickerProject: Project?
  /// Each project folder's repository as read once, for its row's branch.
  @State private var folders: [String: GitStatus] = [:]

  private var online: Bool { host.state.isConnected }
  /// Offline, as against still connecting: the page is drawn from this device's copy.
  private var away: Bool {
    switch host.state {
    case .hostOffline, .unreachable: true
    default: false
    }
  }
  private var isOwner: Bool { host.info.sharedBy == nil }
  private var admin: HostAdminModel { host.admin }
  private var model: String { UIDevice.current.model }

  var body: some View {
    WithPerceptionTracking {
      Form {
        hero
        if away { offline } else { live }
        Section {
          DestructiveRow(title: Text("Remove from this \(model)")) { confirmRemove = true }
        } footer: {
          FormFootnoteMark {
            Group {
              if away {
                Text("\(host.displayName) turns this \(model) away the next time it connects.")
              } else {
                Text("Its saved copy here goes too. Sessions and settings on \(host.displayName) stay.")
              }
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
          }
        }
      }
      .heroPage(density: .compact, wideIcons: true)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
      }
      .sheet(isPresented: $renaming) {
        WithPerceptionTracking {
          NavigationStack {
            NameEditPage(
              title: String(localized: "Rename"), initial: admin.remote?.hostName ?? host.info.name,
              note: String(localized: "Every device of yours shows this name for the computer.")
            ) { name in
              try await admin.update(HostSettingsPatch().hostName(name))
            }
          }
        }
      }
      .sheet(item: $iconPickerProject) { project in
        ProjectIconPickerSheet(host: host, project: project)
      }
      .alert(Text("Remove \(host.displayName) from this \(model)?"), isPresented: $confirmRemove) {
        Button("Cancel", role: .cancel) {}
        Button("Remove", role: .destructive) { remove() }
      } message: {
        Text(
          "Its sessions and copies leave this \(model), and \(host.displayName) turns it away the next time it connects. Sessions keep running there; you can pair again any time."
        )
      }
      .failureAlert($failure)
      .task(id: online) {
        if isOwner { admin.start() }
        guard online else { return }
        await readSummaries()
      }
      .task(id: online ? host.projects.filter { !$0.missing }.map(\.path) : []) { await readFolders() }
    }
  }

  // MARK: The head

  @ViewBuilder private var hero: some View {
    Section {
      PageHero(title: Text(verbatim: host.displayName), line: stateLine, quiet: quietLine, dim: away) {
        HostIcon(host.info, size: 30).foregroundStyle(Palette.ink)
      }
      if !away {
        let counts = host.homeCounts
        FigureStrip(figures: [
          .init(
            value: counts.running, label: Text("Running"),
            mark: counts.running > 0 ? AnyView(DotMatrix(size: 10).foregroundStyle(Palette.fox)) : nil
          ) { app.open(.hostSessions(host.id, filter: .running)) },
          .init(
            value: counts.needs, label: Text("Needs you"), attention: true, mark: AnyView(WaitDot(size: 7, still: true))
          ) { app.open(.hostSessions(host.id, filter: .waiting)) },
          .init(value: host.visibleSessions.count, label: Text("All")) {
            app.open(.hostSessions(host.id, filter: .all))
          },
        ])
        .padding(.top, 12)
      }
    }
  }

  /// "● Online · Direct (LAN)", "● Online · Official relay · Shanghai", or "○ Offline · last seen yesterday, 18:20".
  private var stateLine: Text {
    let signal = host.signal
    let main = app.account.services.relay
    let mark = Text(Image(systemName: signal == .offline ? "circle" : "circle.fill"))
      .font(.system(size: 8))
      .foregroundStyle(signal.color)
    let words: String =
      switch signal {
      case .online:
        switch host.reach {
        case .direct?: String(localized: "Online · Direct (LAN)")
        case .relay(let origin, let region)? where RelayUse.isOwnReach(origin: origin, region: region, main: main):
          String(localized: "Online · Own relay · \(OwnRelay.name(origin))")
        case .relay(let origin, _)?:
          String(localized: "Online · Official relay · \(app.account.regionStatus.name(origin, main: main))")
        default: String(localized: "Online · Official relay")
        }
      case .offline:
        host.signalDetail().map { String(localized: "Offline · \($0)") } ?? String(localized: "Offline")
      default:
        [signal.name, host.signalDetail()].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
      }
    return Text("\(mark)  \(Text(verbatim: words))")
  }

  /// "macOS 27.1 · Kettu 0.1.15", led by when this device saved it while offline.
  private var quietLine: Text? {
    var parts: [String] = []
    if away, let saved = host.cachedAt {
      parts.append(String(localized: "Cached \(saved.formatted(date: .omitted, time: .shortened))"))
    }
    if let system { parts.append(system) }
    if let version = admin.details?.version ?? host.info.version { parts.append("Kettu \(version)") }
    return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: " · "))
  }

  /// The system and its version as the host reports it, without the architecture.
  private var system: String? {
    admin.details.map { SystemText.split($0.system).system } ?? host.info.system
  }

  // MARK: Online

  @ViewBuilder private var live: some View {
    if !online && host.isRestartingForUpdate {
      Section {
        Banner(tone: .blue, icon: .refresh) {
          Text(
            "\(Text("\(host.displayName) is restarting to install an update.").fontWeight(.medium).foregroundStyle(Palette.ink)) This \(model) will reconnect automatically once it finishes."
          )
        }
        .formBareRow()
      }
    }
    if online && isOwner {
      HostDiagnosticsBanners(host: host) { failure = $0 }
    }
    load
    agents
    projects
    manage
    relayPreferenceSection
    connectionSection
    if host.remote != nil { thisDevice(enabled: true) }
  }

  /// Per-host 3-way relay route preference shown for dual-relay hosts (`auto`, `own`, `official`).
  @ViewBuilder private var relayPreferenceSection: some View {
    if host.isDualRelay {
      Section {
        VStack(alignment: .leading, spacing: 10) {
          Segmented(
            selection: Binding(
              get: { host.relayRoutePreference },
              set: { host.setRelayRoutePreference($0) }
            ),
            options: RelayRoutePreference.allCases,
            large: true
          ) { option in
            switch option {
            case .auto: Text("Auto")
            case .own: Text("Prefer own")
            case .official: Text("Official only")
            }
          }
          .accessibilityLabel(Text("Relay route preference"))

          relayPreferenceDescription
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
      } header: {
        Text("Relay route preference")
      }
    }
  }

  private var relayPreferenceDescription: Text {
    switch host.relayRoutePreference {
    case .auto:
      Text("Direct LAN comes first; otherwise picks the fastest path between official and own relay.")
    case .own:
      Text("Prefers \(host.displayName)'s own relay and falls back to the official relay if unavailable.")
    case .official:
      Text(
        "Uses only the official Kettu relay, skipping the own relay and following your global official region preference."
      )
    }
  }

  /// Connection details for a remote host: active route (localized region only, never raw official
  /// hostnames or IPs), available paths, direct address, and account note for own-relay-only hosts.
  @ViewBuilder private var connectionSection: some View {
    if host.remote != nil || host.ownRelayName != nil {
      Section {
        LabeledContent {
          Text(verbatim: currentRouteDetail)
            .lineLimit(1)
            .truncationMode(.middle)
        } label: {
          Text("Current route")
        }
        LabeledContent {
          Text(verbatim: availablePathsDetail)
            .lineLimit(1)
            .truncationMode(.middle)
        } label: {
          Text("Available paths")
        }
        if let directAddress = shownDirectAddress {
          LabeledContent {
            Text(verbatim: "\(directAddress.host):\(directAddress.port)")
              .font(Typography.mono(13.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
              .textSelection(.enabled)
          } label: {
            Text("Direct address")
          }
        }
        if host.ownRelayName != nil && !host.usesKettuRelay {
          LabeledContent {
            Text("Not needed")
          } label: {
            Text("Kettu account")
          }
        }
      } header: {
        Text("Connection")
      } footer: {
        FormFootnoteMark {
          Text("On the local network this \(model) switches to a direct connection by itself.")
        }
      }
    }
  }

  private var currentRouteDetail: String {
    let main = app.account.services.relay
    let regions = app.account.regionStatus
    guard host.state.isConnected else { return host.statusLabel }
    switch host.reach {
    case .direct?:
      return String(localized: "Direct (LAN)")
    case .relay(let origin, let region)? where RelayUse.isOwnReach(origin: origin, region: region, main: main):
      if let rtt = regions.ownRoundTrip(origin) {
        return String(localized: "Own relay · \(rtt)")
      }
      return String(localized: "Own relay · \(OwnRelay.name(origin))")
    case .relay(let origin, _)?:
      let regionName = regions.name(origin, main: main)
      if let rtt = regions.roundTrip(origin) {
        return String(localized: "Official relay · \(regionName) (\(rtt))")
      }
      return String(localized: "Official relay · \(regionName)")
    default:
      return String(localized: "Online")
    }
  }

  private var availablePathsDetail: String {
    if host.isDualRelay {
      return host.ownRelayEndpoint?.pin != nil
        ? String(localized: "Official relay + Own relay (pinned)")
        : String(localized: "Official relay + Own relay")
    }
    if let own = host.ownRelayName {
      return host.ownRelayEndpoint?.pin != nil
        ? String(localized: "Own relay · \(own) (pinned)")
        : String(localized: "Own relay · \(own)")
    }
    if host.usesKettuRelay {
      return String(localized: "Official Kettu relay")
    }
    return String(localized: "Direct (LAN / VPN)")
  }

  private var shownDirectAddress: DirectAddress? {
    if case .direct(let address)? = host.reach { return address }
    return host.directAddresses.first
  }

  @ViewBuilder private func thisDevice(enabled: Bool) -> some View {
    Section {
      NavigationLink {
        DeviceNameView(host: host)
      } label: {
        LabeledContent {
          if let name = host.deviceName { Text(verbatim: name) }
        } label: {
          Label("Name", icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
        }
      }
      NavigationLink(value: AppRoute.hostNotifications(host.id)) {
        LabeledContent {
          if let notificationsValue { notificationsValue }
        } label: {
          Label("Notifications", icon: .bell)
        }
      }
    } header: {
      Text("This \(model) on \(host.displayName)")
    } footer: {
      FormFootnoteMark {
        if !enabled { Text("Both are kept on \(host.displayName), so they come back when it does.") }
      }
    }
    .disabled(!enabled)
  }

  /// "All on" when every kind the host sends is on, else how many.
  private var notificationsValue: Text? {
    NotificationsModel.shared.states[host.id].map { state in
      let kinds = NotificationKind.offered(state.choices)
      let all = kinds.count
      let on = kinds.count { $0.isOn(in: state.choices) }
      return on == all ? Text("All on") : on == 0 ? Text("Off") : Text("\(on) of \(all)")
    }
  }

  /// The four tiles of its load, with the battery and Details opening the Load page; nothing from
  /// a host too old to report it.
  @ViewBuilder private var load: some View {
    if host.load.offered {
      HostLoadSection(host: host) { app.open(.hostLoad(host.id)) }
    }
  }

  @ViewBuilder private var agents: some View {
    let list = host.setUpAgents
    if !list.isEmpty {
      Section {
        ForEach(list) { agent in
          Button {
            app.open(.manage(host.id, .agent(agent.id)))
          } label: {
            AgentListRow(host: host, agent: agent)
          }
          .buttonStyle(.plain)
          .disabled(!isOwner)
        }
      } header: {
        if isOwner {
          LinkHeader(title: Text("Agents"), count: list.count, link: Text("Manage")) {
            app.open(.manage(host.id, .agents))
          }
        } else {
          CountedHeader(title: Text("Agents"), count: list.count)
        }
      }
    }
  }

  /// The projects most recently used, each opening its page; All lists every one.
  @ViewBuilder private var projects: some View {
    let list = host.projects.filter { !$0.missing }
    let shown = Array(recent(list).prefix(Self.projectsShown))
    Section {
      ForEach(shown) { project in
        Button {
          app.open(.project(hostId: host.id, path: project.path))
        } label: {
          ProjectListRow(
            host: host, project: project,
            branch: folders[project.path].map { $0.repo != nil ? $0.head.branch : nil } ?? latestBranch(project.path))
        }
        .buttonStyle(.plain)
        .contextMenu {
          Button {
            iconPickerProject = project
          } label: {
            Label("Customize icon…", icon: .paint)
          }
          .disabled(!online)
        }
      }
      Button {
        openingFolder = true
      } label: {
        Label("Open a project…", icon: .folderAdd).foregroundStyle(Palette.primaryInk).fontWeight(.medium)
      }
      .labelStyle(TintedLabelStyle())
      .disabled(!online)
    } header: {
      if list.count > Self.projectsShown {
        LinkHeader(title: Text("Projects"), count: list.count, link: Text("All")) {
          app.open(.hostProjects(host.id))
        }
      } else {
        CountedHeader(title: Text("Projects"), count: list.count)
      }
    }
    .sheet(isPresented: $openingFolder) {
      WithPerceptionTracking {
        HostFolderBrowser(host: host, note: folderNote) { path in
          _ = try await host.client.addProject(path)
        }
      }
    }
  }

  private static let projectsShown = 5

  /// The latest opened first.
  private func recent(_ list: [Project]) -> [Project] {
    list.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
  }

  private var folderNote: Text {
    Text(
      "The project stays on \(host.displayName) and is not copied to this \(model); the agent reads and writes it there."
    )
  }

  /// 仅探测展示区前 5 个未读取项目并一次性合并写回状态，避免全项目并发风暴与 N 次整页重建。
  private func readFolders() async {
    guard online else { return }
    let client = host.client
    let paths = host.projects.filter { !$0.missing && folders[$0.path] == nil }.prefix(5).map(\.path)
    guard !paths.isEmpty else { return }
    var batch: [String: GitStatus] = [:]
    await withTaskGroup(of: (String, GitStatus?).self) { group in
      for path in paths {
        group.addTask {
          let watch = GitWatch(client: client, projectPath: path)
          let status = try? await watch.status()
          try? await watch.stop()
          return (path, status)
        }
      }
      for await (path, status) in group {
        if let status { batch[path] = status }
      }
    }
    if !batch.isEmpty { folders.merge(batch) { _, new in new } }
  }

  /// Until the folder is read, the branch the project's latest session in it named.
  private func latestBranch(_ path: String) -> String? {
    // Only sessions in the project folder itself; a worktree's branch is not the folder's.
    host.visibleSessions.filter { $0.projectPath == path && !$0.scratch && $0.worktree == nil }
      .max { $0.updatedAt < $1.updatedAt }?.branch
  }

  @ViewBuilder private var manage: some View {
    Section {
      if isOwner {
        NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .all)) {
          Label("Marketplace", icon: .marketplace)
        }
        .disabled(!online)
      }
      NavigationLink(value: AppRoute.routines(hostId: host.id)) {
        LabeledContent {
          if let routinesValue { Text(verbatim: routinesValue) }
        } label: {
          Label("Routines", icon: .routines)
        }
      }
      .disabled(!online)
      NavigationLink(value: AppRoute.usage(hostId: host.id)) {
        LabeledContent {
          if let today { Text("\(UsageText.tokens(today.total)) today").monospacedDigit() }
        } label: {
          Label("Usage", icon: .usage)
        }
      }
      .disabled(!online)
      if isOwner {
        manageLink(.manage(host.id, .remote), "Remote access and devices", .devices) {
          if let devices = admin.remote?.devices.count { Text("^[\(devices) device](inflect: true)") }
        }
        .disabled(!online)
        manageLink(.hostSettings(host.id), "Settings", .settings) { EmptyView() }
          .disabled(!online)
        // A daemon updates itself from its terminal, but its harnesses' updates are here too.
        manageLink(.manage(host.id, .updates), "Updates", .download) {
          if let badge = host.updateBadge {
            Pill(badge.title, tone: badge.tone)
          } else {
            let count = host.pendingUpdates
            if count > 0 { Pill(Text("\(count) updates"), tone: .blue) }
          }
        }
        .disabled(!online && !host.isRestartingForUpdate)
        manageLink(.manage(host.id, .report), "Report a problem", .bug) { EmptyView() }
          .disabled(!online)
      }
    } header: {
      Text("Manage")
    }
  }

  private func manageLink<Value: View>(
    _ route: AppRoute, _ title: LocalizedStringKey, _ icon: ImageResource, @ViewBuilder value: () -> Value
  ) -> some View {
    NavigationLink(value: route) {
      LabeledContent {
        value()
      } label: {
        Label(title, icon: icon).lineLimit(1)
      }
    }
  }

  private var routinesValue: String? {
    guard let routines else { return nil }
    let on = routines.count { $0.state == .on }
    return on == 0 ? String(localized: "None") : String(localized: "\(on) on")
  }

  // MARK: Offline

  @ViewBuilder private var offline: some View {
    Section {
      if host.isRestartingForUpdate {
        Banner(tone: .blue, icon: .refresh) {
          Text(
            "\(Text("\(host.displayName) is restarting to install an update.").fontWeight(.medium).foregroundStyle(Palette.ink)) This \(model) will reconnect automatically once it finishes."
          )
        }
        .formBareRow()
      } else {
        Banner(icon: .wifiOff) {
          Text(
            "\(Text("You can still read its saved sessions.").fontWeight(.medium).foregroundStyle(Palette.ink)) Sending a message, its settings and everything under Manage wait until \(host.displayName) is back."
          )
        }
        .formBareRow()
      }
    }
    Section {
      NavigationLink(value: AppRoute.hostSessions(host.id, filter: .all)) {
        LabeledContent {
          Text("\(host.visibleSessions.count) · read only")
        } label: {
          Label("Saved sessions", icon: .sessions)
        }
      }
    }
    if isOwner {
      Section {
        Group {
          LabeledContent {
            Text(host.setUpAgents.count, format: .number)
          } label: {
            Label("Agents", icon: .bot)
          }
          Label("Marketplace", icon: .marketplace)
          Label("Routines", icon: .routines)
          Label("Usage", icon: .usage)
          Label("Remote access and devices", icon: .devices)
          Label("Settings", icon: .settings)
        }
        .opacity(0.45)
        .disabled(true)
        if host.isRestartingForUpdate {
          manageLink(.manage(host.id, .updates), "Updates", .download) {
            Pill("Restarting…", tone: .blue)
          }
        } else {
          Label("Updates", icon: .download)
            .opacity(0.45)
            .disabled(true)
        }
        Label("Report a problem", icon: .bug)
          .opacity(0.45)
          .disabled(true)
      } header: {
        Text("Manage")
      }
    }
    relayPreferenceSection
    connectionSection
    if host.remote != nil { thisDevice(enabled: false) }
  }

  // MARK: More

  private var moreMenu: some View {
    Menu {
      Button {
        app.startNewSession(NewSessionTarget(hostId: host.id))
      } label: {
        Label("New session here", icon: .newSession)
      }
      .disabled(!online)
      if isOwner {
        Button {
          renaming = true
        } label: {
          Label("Rename…", icon: .rename)
        }
        .disabled(!online || admin.settings == nil)
      }
      Button {
        host.retry()
      } label: {
        Label("Reconnect", icon: .refresh)
      }
      .disabled(online || host.remote == nil)
      Divider()
      Button(role: .destructive) {
        confirmRemove = true
      } label: {
        Label("Remove from this \(model)…", icon: .unlink)
      }
      .destructiveMenuIcon()
    } label: {
      Image(icon: .more)
    }
    .tint(Palette.ink)
    .accessibilityLabel("More")
  }

  /// Each shows once it comes; the host may take a while to total a day of usage.
  private func readSummaries() async {
    let start = Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000
    let client = host.client
    // The host takes whole milliseconds only.
    let now = (Date.now.timeIntervalSince1970 * 1000).rounded()
    let usage = Task { try? await client.usageTotal(from: start, to: now) }
    routines = (try? await client.routines())?.routines
    today = await usage.value
  }

  private func remove() {
    app.popToRoot()
    app.remove(host)
  }
}

/// A project in a computer's list: its folder, its name with the branch, and how many sessions.
struct ProjectListRow: View {
  let host: HostModel
  let project: Project
  let branch: String?

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 12) {
        ProjectIconMark(
          icon: project.icon,
          size: 20,
          fallback: .line(Palette.iconInk),
          defaultIconTint: Palette.iconInk
        )
        .frame(width: 30)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: project.name).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
          Group {
            if let branch {
              Text("\(Text(Image(icon: .branch))) \(Text(verbatim: branch))")
            } else {
              Text(verbatim: NewSessionView.shortPath(project.path)).truncationMode(.middle)
            }
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        Spacer(minLength: 8)
        HStack(spacing: 6) {
          Image(icon: .sessions).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          Text(host.visibleSessions.count { $0.projectPath == project.path }, format: .number)
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .monospacedDigit()
      }
      .padding(.vertical, 2.5)
      .contentShape(Rectangle())
      .accessibilityElement(children: .combine)
    }
  }
}

/// Every project on a computer, each opening its page.
struct HostProjectsPage: View {
  let host: HostModel
  @State private var iconPickerProject: Project?

  var body: some View {
    WithPerceptionTracking {
      let list = host.projects.filter { !$0.missing }.sorted {
        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
      }
      Form {
        Section {
          ForEach(list) { project in
            NavigationLink(value: AppRoute.project(hostId: host.id, path: project.path)) {
              ProjectListRow(host: host, project: project, branch: nil)
            }
            .contextMenu {
              Button {
                iconPickerProject = project
              } label: {
                Label("Customize icon…", icon: .paint)
              }
              .disabled(!host.state.isConnected)
            }
          }
        } header: {
          CountedHeader(title: Text("Projects"), count: list.count)
        }
      }
      .formPage(Text("Projects"), computer: host, density: .compact)
      .sheet(item: $iconPickerProject) { project in
        ProjectIconPickerSheet(host: host, project: project)
      }
    }
  }
}

extension HostModel {
  /// Kettu's own update and the harnesses' updates on offer.
  var pendingUpdates: Int {
    let kettu: Int =
      if let updates = adminIfCreated?.updates {
        switch updates.effectivePhase {
        case .awaitingConfirmation, .awaitingHostConfirmation, .waitingForIdle: 1
        default:
          switch updates.state {
          case .ready(let version, _) where updates.dismissed != version: 1
          case .available(let version, _, _) where updates.dismissed != version: 1
          default: 0
          }
        }
      } else {
        0
      }
    return kettu + harnessStatuses.count { HarnessOffer($0) != nil }
  }
}

/// A name to type and save on the host, as for the computer or a device.
struct NameEditPage: View {
  let title: String
  let initial: String
  let note: String
  let save: (String) async throws -> Void
  @State private var name = ""
  @State private var saving = false
  @State private var failure: String?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  private var cleaned: String? { normalizedDeviceName(name) }

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(commit)
      } footer: {
        FormFootnoteMark {
          Text(note)
        }
      }
    }
    .formPage(Text(verbatim: title))
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { dismiss() }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: commit).disabled(cleaned == nil || cleaned == initial || saving)
      }
    }
    .onAppear {
      name = initial
      focused = true
    }
    .failureAlert($failure)
  }

  private func commit() {
    guard let cleaned, cleaned != initial, !saving else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        try await save(cleaned)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// What is left of a host that removed this device: what happened, and pairing again or forgetting it.
struct HostRemovedView: View {
  let host: HostModel
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let model = UIDevice.current.model
      VStack(spacing: 0) {
        StartCenterHead(
          title: Text("\(host.displayName) removed this \(model)"),
          detail: Text(
            "Its sessions were deleted from this \(model). To use \(host.info.name) again, add it again from its code.")
        ) {
          ComputerMark(info: host.info, online: false, size: 64)
            .overlay(alignment: .bottomTrailing) {
              Image(icon: .xCircle)
                .font(Typography.icon(22))
                .foregroundStyle(Palette.dangerStrong)
                .background(Palette.app, in: Circle())
                .offset(x: 4, y: 4)
            }
        }
        VStack(spacing: 4) {
          Button {
            app.pairing = PairingStart()
          } label: {
            Label("Scan again", icon: .scan)
          }
          .buttonStyle(.primary(.large, fill: true))
          Button("Remove from list") {
            app.popToRoot()
            app.remove(host)
          }
          .buttonStyle(.startText)
        }
        .frame(maxWidth: 280)
        .padding(.top, 28)
      }
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .formPage(Text(verbatim: host.displayName))
    }
  }
}

/// 独立承载主机实时负载区块并局部挂载 `.followsLoad(host)`，避免每 2 秒负载采样触发整张电脑详情页重建。
private struct HostLoadSection: View {
  let host: HostModel
  let openDetails: () -> Void
  @State private var loadSince: Date?

  var body: some View {
    WithPerceptionTracking {
      let reading = host.load.shownLive
      Section {
        Group {
          if let reading {
            LoadTiles(live: reading, since: loadSince ?? Date())
          } else {
            DotMatrix(phase: .fetch, size: 18, tint: Palette.ink3).frame(maxWidth: .infinity, minHeight: 222)
          }
        }
        .formBareRow()
        .onAppear {
          if loadSince == nil { loadSince = host.load.shownLive?.readings.last?.received ?? Date() }
        }
      } header: {
        LinkHeader(title: Text("Load"), link: Text("Details"), action: openDetails) {
          headerMarks(load: reading?.load)
        }
      }
      .followsLoad(host)
    }
  }

  /// Power and battery marks shown ahead of Details in the Load section header,
  /// shortening battery text on narrow widths so neither mark crowds the link.
  @ViewBuilder private func headerMarks(load: HostLoad?) -> some View {
    let power = load?.power?.primaryReading != nil ? load?.power : nil
    let battery = load?.battery
    if power != nil || battery != nil {
      ViewThatFits(in: .horizontal) {
        marksRow(power: power, battery: battery, compactBattery: false)
        if battery != nil {
          marksRow(power: power, battery: battery, compactBattery: true)
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .padding(.trailing, 8)
    }
  }

  private func marksRow(power: HostPowerLoad?, battery: HostBattery?, compactBattery: Bool) -> some View {
    HStack(spacing: 8) {
      if let power {
        PowerMark(power: power)
      }
      if let battery {
        let text =
          compactBattery
          ? (LoadText.charge(battery) ?? LoadText.battery(battery))
          : LoadText.battery(battery, power: power)
        BatteryMark(battery: battery, text: text, power: power)
      }
    }
    .fixedSize()
  }
}

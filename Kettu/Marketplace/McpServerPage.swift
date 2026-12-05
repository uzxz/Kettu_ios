import KettuKit
import SwiftUI

/// A library server's page: its head with the state, a failed check's fix, and five tabs, Overview,
/// Tools, Calls, Logs for a command server, and Settings. The rest of what it could do is in •••.
enum McpServerTab: Hashable {
  case overview, tools, calls, logs, settings
}

/// A server's page opened from elsewhere, such as Session info: it reads the Marketplace itself and
/// shows the page once the library is in.
struct McpServerRoute: View {
  let host: HostModel
  let serverId: String
  @State private var model: MarketplaceModel

  init(host: HostModel, serverId: String) {
    self.host = host
    self.serverId = serverId
    _model = State(initialValue: MarketplaceModel(host: host))
  }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if model.kept != nil {
          McpServerPage(model: model, serverId: serverId)
        } else {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            .formPage(Text("MCP server"), computer: host)
        }
      }
      .task(id: host.state.isConnected) {
        guard host.state.isConnected else { return }
        await model.open()
      }
    }
  }
}

struct McpServerPage: View {
  let model: MarketplaceModel
  let serverId: String
  @State private var tab: McpServerTab = {
    #if DEBUG
      McpLaunch.tab ?? .overview
    #else
      .overview
    #endif
  }()
  @State private var insight: McpServerInsight?
  @State private var sheet: MarketSheet?
  @State private var removing = false
  @State private var openSession: SessionRef?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.appModel) private var app

  private var host: HostModel { model.host }
  private var library: McpLibrary { McpLibrary.of(host) }
  private var server: MarketServer? { model.keptServer(serverId) }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let server {
          page(server)
        } else {
          KettuContentUnavailableView("This server is no longer in Kettu.", image: .mcp)
        }
      }
      .formPage(Text("MCP server"), computer: host)
      .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
      .kettuNavigationDestination(item: $openSession) { ref in
        WithPerceptionTracking {
          if let host = app.host(ref.hostId) { SessionScreen(model: host.session(ref.sessionId)) }
        }
      }
      .overlay(alignment: .bottom) {
        if let toast = model.toast, sheet == nil {
          MarketToastView(toast: toast) { model.toast = nil }
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
      }
      .animation(.kettuSnappy, value: model.toast)
      .task(id: serverId) {
        // Its tools and what each agent carries change as sessions list them; read them while shown.
        while !Task.isCancelled {
          if let read = try? await host.client.mcpInsight(serverId: serverId) {
            insight = read.first { $0.serverId == serverId }
          }
          try? await Task.sleep(for: .seconds(5))
        }
      }
      // The page a push covers stops its own tasks, so this one follows the checks while shown.
      .task(id: host.id) { await library.follow() }
    }
  }

  /// Tools with its count, and a raised amber dot while changes are held back.
  private func toolsLabel(count toolCount: Int?, held: Bool) -> Text {
    let name =
      toolCount.map { Text("Tools \(Text($0, format: .number).foregroundStyle(Palette.faint))") } ?? Text("Tools")
    guard held else { return name }
    return name + Text(verbatim: " ")
      + Text(Image(systemName: "circle.fill")).font(.system(size: 6)).baselineOffset(7).foregroundStyle(Palette.warning)
  }

  private func page(_ server: MarketServer) -> some View {
    let check = library.state(of: server, connection: model.connections[server.id])
    let tabs: [McpServerTab] =
      server.spec.isRemote ? [.overview, .tools, .calls, .settings] : [.overview, .tools, .calls, .logs, .settings]
    let toolCount: Int? = {
      if let tools = insight?.tools { return tools.count }
      if case .connected(let tools, _, _, _)? = check { return tools }
      return nil
    }()
    return Form {
      Section {
        McpServerHead(model: model, server: server, check: check, tools: toolCount)
      }
      if case .error(let reason, _, _, _, _)? = check {
        Section {
          HStack(alignment: .center, spacing: 10) {
            Image(icon: .alertCircle).font(Typography.icon(17))
            Text(McpWords.fix(reason)).frame(maxWidth: .infinity, alignment: .leading)
            Button("Check again") { Task { await recheck(server) } }.buttonStyle(.secondary(.small))
          }
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.danger)
          .padding(EdgeInsets(top: 11, leading: 13, bottom: 11, trailing: 11))
          .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
          .formBareRow()
        }
        .kettuListSectionSpacing(10)
      }
      Section {
        Segmented(selection: $tab, options: tabs, small: true) { tab in
          switch tab {
          case .overview: Text("Overview")
          case .tools: toolsLabel(count: toolCount, held: library.toolChanges[server.id]?.guardKind == .hold)
          case .calls: Text("Calls")
          case .logs: Text("Logs")
          case .settings: Text("Settings")
          }
        }
        .accessibilityLabel(Text("Server sections"))
        .formBareRow()
      }
      .kettuListSectionSpacing(14)
      switch tab {
      case .overview:
        McpOverviewTab(model: model, server: server, check: check, insight: insight, sheet: $sheet) {
          openSession = SessionRef(hostId: host.id, sessionId: $0)
        }
      case .tools:
        McpToolsTab(
          model: model, server: server, insight: insight, changes: library.toolChanges[server.id], sheet: $sheet)
      case .calls:
        McpCallsTab(model: model, server: server, sheet: $sheet) {
          openSession = SessionRef(hostId: host.id, sessionId: $0)
        }
      case .logs: McpLogsTab(model: model, server: server)
      case .settings: McpSettingsTab(model: model, server: server, sheet: $sheet) { removing = true }
      }
    }
    .kettuContentMargins(.top, 8, for: .scrollContent)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { more(server) }
    }
    .confirmationDialog(
      String(localized: "Remove \(server.title) from Kettu?"), isPresented: $removing, titleVisibility: .visible
    ) {
      Button("Remove", role: .destructive) {
        Task {
          await model.uninstallServer(server)
          dismiss()
        }
      }
    } message: {
      Text("New sessions start without it, and its keys are deleted from \(host.displayName).")
    }
  }

  /// What the Marketplace's page for a kept server offered, kept in •••.
  private func more(_ server: MarketServer) -> some View {
    Menu {
      Toggle(
        isOn: Binding(get: { server.on }, set: { on in Task { await model.changeServer(server.id) { $0.on = on } } })
      ) {
        Label("On", icon: .power)
      }
      if !server.spec.inputs.isEmpty {
        Button {
          sheet = .keys(server)
        } label: {
          Label("Change keys…", icon: .key)
        }
      }
      Button {
        sheet = .serverAgents(server)
      } label: {
        Label("Choose agents…", icon: .users)
      }
      if server.spec.oauthFlow != nil {
        Button {
          sheet = .connect(nil, server)
        } label: {
          Label("Reconnect…", icon: .refresh)
        }
        if case .connected? = model.connections[server.id] {
          Button {
            Task { await model.disconnect(server) }
          } label: {
            Label("Disconnect", icon: .unlink)
          }
        }
      }
      if model.kettuPlugins.plugin(ofItem: server.id) == nil {
        Divider()
        Button(role: .destructive) {
          removing = true
        } label: {
          Label("Remove from Kettu…", icon: .trash)
        }
        .destructiveMenuIcon()
      }
    } label: {
      Image(icon: .more)
    }
    .accessibilityLabel(Text("More"))
  }

  private func recheck(_ server: MarketServer) async {
    do {
      try await library.check(server.id)
    } catch {
      model.show(String(localized: "Could not check this server."), ok: false)
    }
  }
}

/// The page's head card (`.shead`): the 56-point tile, the name, and state · transport · tools.
private struct McpServerHead: View {
  let model: MarketplaceModel
  let server: MarketServer
  let check: McpCheck?
  let tools: Int?

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 14) {
        McpTiles.kept(server, model: model, size: .large)
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: MarketText.title(server.title)).font(Typography.scaled(19, .semibold, relativeTo: .title3))
            .foregroundStyle(Palette.ink).lineLimit(2)
          ViewThatFits(in: .horizontal) {
            McpFacts(facts(withState: true)).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
              McpStateLabel(check: check, spec: server.spec)
              McpFacts(facts(withState: false))
            }
            .font(Typography.scaled(13, relativeTo: .footnote))
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .formRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
      .task { if let url = model.siteURL(.kept(server)) { await SiteIcons.shared.load([url]) } }
    }
  }

  private func facts(withState: Bool) -> [AnyView] {
    var parts: [AnyView] = []
    if withState { parts.append(AnyView(McpStateLabel(check: check, spec: server.spec))) }
    parts.append(AnyView(Text(McpWords.transport(server.spec))))
    if let tools, case .connected? = check { parts.append(AnyView(Text("\(tools) tools"))) }
    return parts
  }
}

extension MarketplaceModel {
  /// Starts a remote server's sign-in. A device code finishes on the phone in the connect sheet it
  /// returns; one in a browser waits on the computer. A server that never said how it signs in is
  /// asked first, as the desktop asks.
  func mcpSignIn(_ server: MarketServer) async -> MarketSheet? {
    var kept = server
    if kept.spec.oauthFlow == nil {
      guard let url = kept.spec.url else { return nil }
      let flow: String?
      do {
        flow = try await host.client.detectSignIn(url: url, headers: [])
      } catch {
        show(String(localized: "Could not start sign-in. Check the address and try again."), ok: false)
        return nil
      }
      guard let flow else {
        show(String(localized: "This server may have to be signed in through its agent."), ok: false)
        return nil
      }
      var json = kept.spec.json.objectValue ?? [:]
      json["oauth"] = ["flow": .string(flow)]
      kept.spec = McpSpec(json: .object(json))
      let spec = kept.spec
      await changeServer(kept.id) { $0.spec = spec }
    }
    if kept.spec.oauthFlow == "device" { return .connect(nil, kept) }
    show(String(localized: "Sign in on \(host.displayName)"), waiting: true)
    return nil
  }
}

// MARK: Overview

/// Overview: the last check with its steps, what runs for a command server, and who gets it.
struct McpOverviewTab: View {
  let model: MarketplaceModel
  let server: MarketServer
  let check: McpCheck?
  let insight: McpServerInsight?
  @Binding var sheet: MarketSheet?
  let open: (String) -> Void
  @State private var signingIn = false

  private var host: HostModel { model.host }
  private var library: McpLibrary { McpLibrary.of(host) }

  var body: some View {
    WithPerceptionTracking {
      status
      if !server.spec.isRemote {
        McpRunningGroup(model: model, server: server, open: open)
      }
      whoGets
      about
    }
  }

  // MARK: Status

  private var status: some View {
    Section {
      HStack(spacing: 10) {
        Text(verbatim: McpWords.state(check, spec: server.spec))
          .font(Typography.scaled(16, .medium, relativeTo: .body))
          .foregroundStyle(Palette.ink)
          .frame(maxWidth: .infinity, alignment: .leading)
        if check == .needsSignIn, server.spec.oauthFlow != "browser" {
          Button("Sign in") {
            Task {
              signingIn = true
              sheet = await model.mcpSignIn(server)
              signingIn = false
            }
          }
          .buttonStyle(.secondary(.small)).disabled(signingIn)
        }
        Button("Check") {
          Task {
            do {
              try await library.check(server.id)
            } catch {
              model.show(String(localized: "Could not check this server."), ok: false)
            }
          }
        }
        .buttonStyle(.secondary(.small))
        .disabled(check == .checking)
      }
      if check == .needsSignIn, server.spec.oauthFlow == "browser" {
        Text("Sign in on \(host.displayName)").font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      if case .connected(let tools, let start, let initialize, let list)? = check {
        step(Text("Start or connect"), Text(McpWords.seconds(start)))
        step(Text("Initialize"), Text(McpWords.seconds(initialize)))
        step(Text("List tools"), Text("\(McpWords.seconds(list)) · \(tools) tools"))
      }
    } header: {
      Text("Status")
    }
    .environment(\.defaultMinListRowHeight, 40)
  }

  private func step(_ name: Text, _ time: Text) -> some View {
    HStack(spacing: 10) {
      Image(icon: .checkCircle).font(Typography.icon(18)).foregroundStyle(Palette.success)
      name.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      time.font(Typography.scaled(14, relativeTo: .footnote)).monospacedDigit().foregroundStyle(Palette.ink3)
    }
    .frame(minHeight: 40)
    .formRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
  }

  // MARK: Who gets it

  private var whoGets: some View {
    let costs = insight?.agents ?? model.agents.map { McpAgentCost(agentId: $0.id, carry: "full", tokens: 0) }
    let known = insight?.tools != nil
    return Section {
      NavigationLink {
        McpProjectsPage(model: model, serverId: server.id)
      } label: {
        LabeledContent {
          Text(projectsWords)
        } label: {
          Label("Projects", icon: .folder)
        }
      }
      ForEach(costs, id: \.agentId) { cost in
        Toggle(
          isOn: Binding(
            get: { server.agents.includes(cost.agentId) },
            set: { on in
              let next = server.agents.setting(cost.agentId, on, in: model)
              Task { await model.changeServer(server.id) { $0.agents = next } }
            })
        ) {
          HStack(spacing: 8) {
            Label {
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: host.agentName(cost.agentId))
                if let note = note(cost) { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
              }
            } icon: {
              AgentMark(cost.agentId, size: 20)
            }
            Spacer(minLength: 6)
            if known, cost.carry != "gateway" {
              Text(verbatim: "~\(McpWords.toolSize(cost.tokens))").monospacedDigit()
                .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
            }
          }
        }
        .accessibilityLabel(Text("Give it to \(host.agentName(cost.agentId))"))
      }
    } header: {
      Text("Who gets it")
    } footer: {
      FormFootnoteMark {
        if known { Text("Tokens each agent carries per turn for this server.") }
      }
    }
  }

  private var projectsWords: String {
    switch server.projects?.mode {
    case "only"?: String(localized: "Only these")
    case "except"?: String(localized: "All but these")
    default: String(localized: "All projects")
    }
  }

  private func note(_ cost: McpAgentCost) -> Text? {
    switch cost.carry {
    case "names": Text("Looks tools up when it needs them, so it carries their names only.")
    case "gateway": Text("Goes through Kettu’s gateway, so this server costs it no context.")
    default:
      AgentMark.harness(cost.agentId) == "antigravity"
        ? Text("Carries this one in full; larger servers go through Kettu’s gateway.") : nil
    }
  }

  // MARK: About

  /// Where it came from and what it runs, which the kept server's page showed before.
  @ViewBuilder private var about: some View {
    let from = server.importedFrom
    Section {
      if from.isEmpty {
        LabeledContent("Source") { Text(sourceWords) }
      } else {
        ForEach(Array(from.enumerated()), id: \.offset) { _, source in
          VStack(alignment: .leading, spacing: 2) {
            Text("Imported from \(McpWords.owner(agentId: source.agentId, app: source.app, host: host))")
              .foregroundStyle(Palette.ink)
            McpPath(path: source.path).foregroundStyle(Palette.ink3)
          }
        }
      }
      if let version = server.version {
        LabeledContent("Version") { Text(verbatim: version) }
      }
    } header: {
      Text("About")
    }
  }

  private var sourceWords: String {
    switch server.source {
    case "manual": String(localized: "Added by you")
    case "plugin": String(localized: "From a plugin")
    default: String(localized: "MCP Registry")
    }
  }
}

/// Running (`.srv` rows): a command server's processes, each with Stop, read every 5 seconds.
private struct McpRunningGroup: View {
  let model: MarketplaceModel
  let server: MarketServer
  let open: (String) -> Void
  @State private var instances: [McpInstanceInfo]?

  private var host: HostModel { model.host }

  var body: some View {
    WithPerceptionTracking {
      let running = (instances ?? []).filter(\.running)
      Section {
        if running.isEmpty {
          if instances != nil {
            Text("Not running. It starts when a session first calls one of its tools.")
              .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
          } else {
            FormLoadingRow()
          }
        }
        ForEach(running) { instance in row(instance) }
      } header: {
        HStack {
          CountedHeader(title: Text("Running"), count: running.count)
          Spacer(minLength: 8)
          Text(McpRunWords.title(server.runMode)).fontWeight(.regular).foregroundStyle(Palette.faint)
        }
      }
      .task(id: server.id) {
        while !Task.isCancelled {
          await read()
          try? await Task.sleep(for: .seconds(5))
        }
      }
    }
  }

  private func read() async {
    instances = (try? await host.client.mcpInstances(server.id)) ?? []
  }

  private func row(_ instance: McpInstanceInfo) -> some View {
    let summary = instance.sessionId.flatMap { host.summary($0) }
    let title: String =
      switch instance.sharing {
      case "all": String(localized: "Shared by every session")
      case "folder": String(localized: "Shared in \(McpWords.short(instance.folder))")
      default: summary?.title ?? String(localized: "A session")
      }
    var first: [String] = []
    if instance.sharing == "session" || instance.sharing == "link" { first.append(McpWords.short(instance.folder)) }
    if let at = instance.startedAt { first.append(String(localized: "started \(McpTime.clock(at))")) }
    let second =
      instance.lastCallAt.map { String(localized: "last call \(McpTime.ago($0))") }
      ?? String(localized: "no call yet")
    let stops = instance.stopsAt.map { String(localized: "stops at \(McpTime.clock($0)) if idle") }
    let tile: AnyView? = summary.map { AnyView(MarketTile(art: .agent($0.agentId), size: .small)) }
    return McpRow(tile: tile, name: Text(verbatim: title)) {
      Text(verbatim: first.joined(separator: " · "))
      Text(verbatim: second)
      if let stops { Text(verbatim: stops) }
    } trailing: {
      Button("Stop") { Task { await stop(instance) } }.buttonStyle(.danger(.small))
    }
    .mcpRowInsets()
    .contentShape(Rectangle())
    .onTapGesture { if let id = instance.sessionId, summary != nil { open(id) } }
  }

  private func stop(_ instance: McpInstanceInfo) async {
    do {
      try await host.client.stopMcp(serverId: server.id, instance: instance.id)
    } catch {
      model.show(String(localized: "Could not stop it: \(error.localizedDescription)"), ok: false)
    }
    await read()
  }
}

/// Which projects get a server: every one, only some or all but some.
private struct McpProjectsPage: View {
  let model: MarketplaceModel
  let serverId: String

  private var host: HostModel { model.host }
  private var server: MarketServer? { model.keptServer(serverId) }

  var body: some View {
    WithPerceptionTracking {
      let mode = server?.projects?.mode ?? "all"
      let paths = server?.projects?.paths ?? []
      Form {
        Section {
          ChoiceRow(title: Text("All projects"), on: mode == "all") { save(nil) }
          ChoiceRow(title: Text("Only these"), on: mode == "only") { save(McpProjects(mode: "only", paths: paths)) }
          ChoiceRow(title: Text("All but these"), on: mode == "except") {
            save(McpProjects(mode: "except", paths: paths))
          }
        }
        if mode != "all" {
          Section {
            if host.projects.isEmpty {
              Text("No projects on this computer yet.").foregroundStyle(Palette.ink3)
            }
            ForEach(host.projects) { project in
              Toggle(
                isOn: Binding(
                  get: { paths.contains(project.path) },
                  set: { on in
                    let next = on ? paths + [project.path] : paths.filter { $0 != project.path }
                    save(McpProjects(mode: mode, paths: next))
                  })
              ) {
                VStack(alignment: .leading, spacing: 1) {
                  Text(verbatim: project.name)
                  McpPath(path: project.path).foregroundStyle(Palette.ink3)
                }
              }
            }
          } header: {
            Text(mode == "only" ? "Only these" : "All but these")
          }
        }
      }
      .formPage(Text("Projects"), computer: host)
    }
  }

  private func save(_ projects: McpProjects?) {
    Task { await model.changeServer(serverId) { $0.projects = projects } }
  }
}

/// The run settings' words, as the desktop's Settings › How it runs has them.
enum McpRunWords {
  static func title(_ mode: String) -> String {
    switch mode {
    case "folder": String(localized: "One per folder")
    case "all": String(localized: "One for all sessions")
    case "agent": String(localized: "Let each agent run it")
    default: String(localized: "One per session")
    }
  }

  static func line(_ mode: String) -> String {
    switch mode {
    case "folder": String(localized: "Sessions in the same folder share it, for a server that indexes a project.")
    case "all":
      String(localized: "Every session shares it, for a server that keeps no state, such as docs or search.")
    case "agent":
      String(
        localized:
          "As before Kettu ran servers: each agent starts its own copy and gets its keys, and calls are not filtered or recorded."
      )
    default:
      String(
        localized:
          "Started in the session’s folder the first time a tool is called, so nothing is shared between sessions.")
    }
  }

  static func minutes(_ minutes: Int) -> String {
    minutes >= 60
      ? String(localized: "\(minutes / 60) hours") : String(localized: "\(minutes) minutes")
  }

  static func seconds(_ seconds: Int) -> String {
    seconds >= 60
      ? String(localized: "\(seconds / 60) minutes") : String(localized: "\(seconds) seconds")
  }
}

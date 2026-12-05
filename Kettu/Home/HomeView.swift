import KettuKit
import SwiftUI

/// How Home lays its list out: by what needs the user, runs or ended, or as the desktop sidebar's
/// computers, projects and sessions.
enum HomeGrouping: String {
  case status, project
}

/// Home, the Sessions tab's root: a dense plain list filtered by the chosen computer. The greeting
/// and how things stand, then Needs you as one card that answers each request in place, Running,
/// and Recent with the menu that groups, filters and opens the archive. A session's sub-sessions
/// and a task's started steps hang under it as a tree that folds; sub-agents are a badge on the row.
struct HomeView: View {
  @Environment(\.appModel) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @State private var asks = PendingAsks()
  @State private var runs = RunLines()
  @State private var views = TaskViews()
  /// Home's reads of waiting and running sessions stop while another page covers it, so they do
  /// not hold up the session opened from it.
  @State private var onScreen = false
  /// The request open on Needs you's card; the newest when nil.
  @State private var openNeed: String?
  /// What Home showed when another page covered it. Drawn from this until it is back, so the
  /// summaries of a session streaming in front do not draw Home again behind it.
  @State private var covered: Covered?

  private struct Covered {
    let groups: HomeGroups
    let empty: Bool
  }
  @AppStorage("homeGrouping") private var grouping = HomeGrouping.status
  /// The project Recent shows, by path; empty for every project.
  @AppStorage("homeProject") private var projectFilter = ""
  /// Tracks the latest selected child/sub-agent auto-expanded in project view so manual folds stick.
  @State private var lastAutoExpanded: SessionRef?
  @State private var iconPickerTarget: ProjectIconTarget?

  private struct ProjectIconTarget: Identifiable {
    let host: HostModel
    let project: Project
    var id: String { "\(host.id)/\(project.path)" }
  }

  /// The computer the list is filtered to, while it is still paired.
  private var filtered: HostModel? { app.hostFilter.flatMap(app.host) }
  private var hosts: [HostModel] { filtered.map { [$0] } ?? app.hosts }

  /// The computers' parents by group, each kept in order by its host as summaries change.
  private func groups(on hosts: [HostModel]) -> HomeGroups {
    HomeGroups(merging: hosts.map(\.homeGroups))
  }

  /// Nothing on any computer. Only once a host has answered: before that Home is still loading.
  private var isEmpty: Bool {
    if let covered { return covered.empty }
    return app.hosts.allSatisfy { $0.homeTree.isEmpty && $0.bots.isEmpty && $0.waitingBotWorkSessions.isEmpty }
      && (app.hosts.isEmpty || app.hosts.contains(where: \.loaded))
  }

  /// While none of those shown is connected: the computers still being reached, else all of them.
  private var reaching: [HostModel] {
    guard !hosts.contains(where: { $0.state.isConnected }) else { return [] }
    let busy = hosts.filter { $0.signal.isBusy }
    return busy.isEmpty ? hosts : busy
  }

  var body: some View {
    WithPerceptionTracking {
      let groups = covered?.groups ?? self.groups(on: hosts)
      let nodes = groups.all
      let needsYou = groups.needsYou
      let running = groups.running
      // Pinned ones lead Recent, in the order they were pinned.
      let recent = groups.recent
      let botWaiting = hosts.flatMap { host in host.waitingBotWorkSessions.map { (host, $0) } }
      let items = NeedItem.items(needsYou, botWaiting: botWaiting, asks: asks)
      List {
        Group {
          if !app.pairingRequests.dismissedCards.isEmpty {
            PendingPairingBanner()
              .padding(.horizontal, 16)
              .padding(.top, 8)
              .padding(.bottom, 4)
          }
          if inSplitLayout {
            HostFilterChips().padding(.horizontal, 20).padding(.top, 8)
          }
          HomeGreeting(
            line: greetingLine(nodes: nodes, needsYou: needsYou, botWaiting: botWaiting, running: running),
            chosen: filtered
          )
          .padding(.bottom, 4)
          // D7: Renders 0px (EmptyView) when connected hosts have 0 Bots.
          HomeBotsSection(hosts: hosts, filteredHostId: filtered?.id)
          if isEmpty {
            HomeEmpty()
          } else if grouping == .project {
            if !items.isEmpty {
              SectionTitle("Needs you", count: items.count)
              NeedsYouCard(items: items, openId: $openNeed, asks: asks, views: views)
            }
            SectionTitle(text: Text("By project"), count: nil) { viewMenu(nodes) }
            HomeByProject(hosts: hosts, project: projectFilter.isEmpty ? nil : projectFilter, runs: runs) {
              targetHost, targetProject in
              iconPickerTarget = ProjectIconTarget(host: targetHost, project: targetProject)
            }
          } else {
            if !items.isEmpty {
              SectionTitle("Needs you", count: items.count)
              NeedsYouCard(items: items, openId: $openNeed, asks: asks, views: views)
              // The parents of what asks, opened, so the row that asks keeps its orange mark there.
              ForEach(needsYou.filter { !$0.children.isEmpty }) { node in rows(node, .needsYou) }
            }
            if !running.isEmpty {
              SectionTitle("Running", count: running.count)
              ForEach(running) { node in rows(node, .running) }
            }
            recentSection(recent, all: nodes)
          }
        }
        .plainRow()
      }
      // Allow compact rows without forcing a minimum list row height.
      .environment(\.defaultMinListRowHeight, 0)
      .plainList()
      .kettuContentMargins(.bottom, 24, for: .scrollContent)
      .modifier(HomeBars())
      .kettuOnChange(of: app.hostFilter) { projectFilter = "" }
      .kettuOnChange(of: app.selection, initial: true) { _, selected in
        guard grouping == .project else { return }
        guard let selected else {
          lastAutoExpanded = nil
          return
        }
        guard selected != lastAutoExpanded else { return }
        guard let host = app.host(selected.hostId), host.summaries[selected.sessionId] != nil else { return }
        lastAutoExpanded = selected
        if let rootId = SessionSubagents.rootParentId(of: selected.sessionId, in: host.summaries) {
          app.folds.set(key: "\(host.id)/\(rootId)", open: true)
        }
      }
      .onAppear {
        onScreen = true
        covered = nil
      }
      .onDisappear {
        onScreen = false
        covered = Covered(groups: groups, empty: isEmpty)
      }
      .task(id: onScreen ? asks.key(askSources(needsYou, botWaiting: botWaiting)) : nil) {
        if onScreen { await asks.refresh(askSources(needsYou, botWaiting: botWaiting)) }
      }
      .task(id: onScreen ? runs.key(followed(nodes)) : nil) {
        if onScreen { await runs.follow(followed(nodes)) }
      }
      .task(id: onScreen ? views.key(viewed(nodes, needsYou: needsYou)) : nil) {
        if onScreen { await views.refresh(viewed(nodes, needsYou: needsYou)) }
      }
      .task(id: onScreen ? missingSteps(nodes) : nil) {
        if onScreen { await loadSteps(nodes) }
      }
      .sheet(item: $iconPickerTarget) { target in
        ProjectIconPickerSheet(host: target.host, project: target.project)
      }
    }
  }

  /// A parent's row, and what hangs under it as the row below.
  @ViewBuilder private func rows(_ node: HomeNode, _ group: HomeGroup) -> some View {
    let open = app.folds.isOpen(node)
    switch node.kind {
    case .session(let summary):
      SessionNodeRow(node: node, summary: summary, group: group, line: runs.line(node.host, summary), open: open) {
        app.folds.set(node, open: !open)
      }
      .equatable()
    case .task(let task):
      TaskNodeRow(node: node, task: task, group: group, open: open, view: views.view(node.host, task.id)) {
        app.folds.set(node, open: !open)
      }
    }
    if open, !node.children.isEmpty {
      TreeKidsRow(node: node, views: views, runs: runs)
    }
  }

  /// Running counts what Running lists: at work now and not waiting for the user, who is counted
  /// once, under need you.
  private func greetingLine(
    nodes: [HomeNode], needsYou: [HomeNode], botWaiting: [HomeSession], running: [HomeNode]
  ) -> HomeGreeting.Line {
    if isEmpty { return .empty }
    if !reaching.isEmpty && filtered == nil { return .reaching(reaching) }
    let ready = nodes.count { OverviewRow.state($0) == .ready }
    let requestItems = NeedItem.items(needsYou, botWaiting: botWaiting, asks: asks)
    let requestAgents = needsYou.flatMap(\.requestAgents) + botWaiting.map(\.summary.agentId)
    return .status(
      requests: requestItems.count, requestAgents: requestAgents,
      running: running.count, runningAgents: running.flatMap(\.runningAgents), ready: ready, host: filtered)
  }

  // MARK: What the rows read

  /// The sessions whose requests Needs you shows: a parent's own, its sub-agents', its children's,
  /// and waiting active Bot work sessions.
  private func askSources(_ needsYou: [HomeNode], botWaiting: [HomeSession]) -> [AskSource] {
    var sources = needsYou.flatMap { node -> [AskSource] in
      var asking = node.subagents.filter(\.waits) + node.children.compactMap(\.asking)
      if let summary = node.session, summary.waits { asking.insert(summary, at: 0) }
      return asking.map { AskSource(host: node.host, sessionId: $0.id, changedAt: $0.updatedAt) }
    }
    for (host, summary) in botWaiting {
      sources.append(AskSource(host: host, sessionId: summary.id, changedAt: summary.updatedAt))
    }
    return sources
  }

  /// The sessions whose running turn a row shows: the parents' own, and the children of open ones.
  private func followed(_ nodes: [HomeNode]) -> [HomeSession] {
    nodes.flatMap { node -> [HomeSession] in
      var rows: [HomeSession] = []
      if let summary = node.session, summary.status.isRunning { rows.append((node.host, summary)) }
      guard app.folds.isOpen(node) else { return rows }
      for child in node.children {
        if case .session(let summary) = child.kind, summary.status.isRunning { rows.append((node.host, summary)) }
      }
      return rows
    }
  }

  /// The tasks a row shows more of than their summary: what one in Needs you waits for, and the
  /// rounds of one whose steps hang open.
  private func viewed(_ nodes: [HomeNode], needsYou: [HomeNode]) -> [HomeNode] {
    let waiting = Set(needsYou.map(\.id))
    return nodes.filter { $0.isTask && (waiting.contains($0.id) || app.folds.isOpen($0)) }
  }

  /// The step sessions of the tasks shown that the lists do not have yet.
  private func missingSteps(_ nodes: [HomeNode]) -> String {
    nodes.compactMap { node -> String? in
      guard let task = node.task, node.host.state.isConnected else { return nil }
      let missing = task.steps.compactMap(\.sessionId).filter { node.host.summaries[$0] == nil }
      return missing.isEmpty ? nil : "\(node.host.id)/\(task.id):\(missing.joined(separator: ","))"
    }
    .joined(separator: ";")
  }

  private func loadSteps(_ nodes: [HomeNode]) async {
    for node in nodes {
      guard let task = node.task, node.host.state.isConnected,
        task.steps.contains(where: { $0.sessionId.map { node.host.summaries[$0] == nil } ?? false })
      else { continue }
      await node.host.loadTaskSessions(task.id)
    }
  }

  // MARK: Recent

  @ViewBuilder private func recentSection(_ recent: [HomeNode], all: [HomeNode]) -> some View {
    let shown = recent.filter { projectFilter.isEmpty || $0.projectPath == projectFilter }
    if !shown.isEmpty || !projectFilter.isEmpty {
      SectionTitle(text: Text("Recent"), count: shown.count) { viewMenu(all) }
      ForEach(shown) { node in rows(node, .recent) }
    } else if all.isEmpty, let filtered {
      Text(
        filtered.state.isConnected
          ? "No sessions on \(filtered.displayName) yet."
          : "\(filtered.displayName) is offline. Its sessions show here once it is back."
      )
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 20)
      .padding(.top, 22)
    }
  }

  /// Each project that has sessions or tasks on the computers shown, most recent first.
  private func projects(_ nodes: [HomeNode]) -> [(path: String, name: String, icon: ProjectIcon?)] {
    var latest: [String: HomeNode] = [:]
    for node in nodes where !node.scratch && node.updatedAt > latest[node.projectPath]?.updatedAt ?? -.infinity {
      latest[node.projectPath] = node
    }
    return latest.values.sorted { $0.updatedAt > $1.updatedAt }
      .map { ($0.projectPath, $0.host.projectName($0.projectPath), $0.host.projectIcon($0.projectPath)) }
  }

  /// One of the view menu's choices, checked while it is the one shown; the system's own toggle,
  /// as the app's switch style has no place in a menu.
  private func choice(_ title: Text, _ icon: ImageResource, on: Bool, pick: @escaping () -> Void) -> some View {
    Toggle(isOn: Binding(get: { on }, set: { if $0 { pick() } })) {
      Label {
        title
      } icon: {
        Image(icon: icon)
      }
    }
    .toggleStyle(.automatic)
  }

  private func projectChoice(_ name: String, icon: ProjectIcon?, on: Bool, pick: @escaping () -> Void) -> some View {
    Toggle(isOn: Binding(get: { on }, set: { if $0 { pick() } })) {
      switch icon {
      case nil:
        Label {
          Text(verbatim: name)
        } icon: {
          Image(icon: .folder)
        }
      case .icon(let builtIn, _):
        Label {
          Text(verbatim: name)
        } icon: {
          Image(icon: builtIn.imageResource)
        }
      case .emoji(let emoji):
        Text(verbatim: "\(emoji) \(name)")
      }
    }
    .toggleStyle(.automatic)
  }

  /// The menu at Recent's title (or By project's): Group by, Show, and the archived sessions.
  private func viewMenu(_ nodes: [HomeNode]) -> some View {
    let projects = projects(nodes)
    return Menu {
      // An inline picker drops its section's title in a system menu, so each choice is a toggle.
      Section("Group by") {
        choice(Text("Status"), .list, on: grouping == .status) { grouping = .status }
        choice(Text("Project"), .folder, on: grouping == .project) { grouping = .project }
      }
      if projects.count > 1 || !projectFilter.isEmpty {
        Section("Show") {
          choice(Text("All projects"), .layers, on: projectFilter.isEmpty) { projectFilter = "" }
          ForEach(projects, id: \.path) { project in
            projectChoice(project.name, icon: project.icon, on: projectFilter == project.path) {
              projectFilter = project.path
            }
          }
        }
      }
      Section {
        if hosts.count == 1, let host = hosts.first {
          Button {
            app.open(.archivedSessions(host.id))
          } label: {
            Label("Archived sessions", icon: .archive)
          }
        } else {
          Menu {
            ForEach(hosts) { host in
              Button {
                app.open(.archivedSessions(host.id))
              } label: {
                Label {
                  Text(verbatim: host.displayName)
                } icon: {
                  Image(host: host.info)
                }
              }
            }
          } label: {
            Label("Archived sessions", icon: .archive)
          }
        }
      }
    } label: {
      Image(icon: .filter)
        .font(Typography.icon(15))
        .foregroundStyle(grouping == .project || !projectFilter.isEmpty ? Palette.control : Palette.ink3)
        .frame(width: 36, height: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("View options")
  }
}

/// Home's bars: the tabs' own top bar on iPhone; on iPad, where Home is the detail column, the
/// navigation bar with search and, when the split sidebar is collapsed, the account entry.
private struct HomeBars: ViewModifier {
  @Environment(\.appModel) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout

  func body(content: Content) -> some View {
    WithPerceptionTracking {
      if inSplitLayout {
        content
          .navigationTitle("Sessions")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .principal) { Text(verbatim: "") }
            AccountToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                app.open(.overview)
              } label: {
                Image(icon: .overview)
              }
              .accessibilityLabel("Overview")
            }
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                app.open(.search)
              } label: {
                Image(icon: .search)
              }
              .accessibilityLabel("Search")
            }
          }
      } else {
        content.tabTopBar(overview: true)
      }
    }
  }
}

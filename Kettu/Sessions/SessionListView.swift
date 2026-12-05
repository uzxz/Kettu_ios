import KettuKit
import SwiftUI

/// Sessions by state and then by day. Pushed from a computer's page it lists that computer's;
/// on iPad and wide foldable screens it is the sidebar, with the sections above the sessions of
/// the computers shown.
struct SessionListView: View {
  /// The sidebar's selection on iPad; nil for the pushed page, where a row opens its session.
  var sidebar: Binding<SidebarItem?>?
  /// One computer's sessions, from its page; nil for the sidebar, which follows the computer filter.
  var hostId: String?
  var filter = HostSessionFilter.all
  @Environment(\.appModel) private var app
  @State private var projectFilter: String?
  /// Tracks the latest selection whose parent was auto-expanded so manual collapses stick until
  /// the user selects a different child session or sub-agent.
  @State private var lastAutoExpanded: SessionRef?

  private struct Entry: Identifiable {
    let host: HostModel
    let summary: SessionSummary
    let subagents: [SessionSummary]
    let children: [SessionSubagents.ExpandableChild]
    let hasWaitingDescendant: Bool
    let hasRunningDescendant: Bool
    let defaultOpen: Bool

    var id: String { "\(host.id)/\(summary.id)" }

    var needsYou: Bool {
      summary.attention == .permission || summary.attention == .error || hasWaitingDescendant
    }

    var isRunning: Bool {
      summary.status.isRunning || hasRunningDescendant
    }
  }

  private typealias Group = (id: String, title: LocalizedStringResource, rows: [Entry])

  private var hosts: [HostModel] {
    guard let chosen = (hostId ?? app.hostFilter).flatMap(app.host) else { return app.hosts }
    return [chosen]
  }

  private var rows: [Entry] {
    hosts.flatMap { host in
      let tree = SessionSubagents.TreeIndex(summaries: host.summaries)
      return host.visibleSessions.map { summary in
        let children = tree.expandableChildren(of: summary.id)
        return Entry(
          host: host,
          summary: summary,
          subagents: tree.directSubagents(of: summary.id),
          children: children,
          hasWaitingDescendant: tree.hasWaitingDescendant(of: summary.id),
          hasRunningDescendant: tree.hasRunningDescendant(of: summary.id),
          defaultOpen: tree.shouldDefaultOpen(parentId: summary.id)
        )
      }
    }
    .filter { projectFilter == nil || $0.summary.projectPath == projectFilter }
    .filter { filter.includes($0.summary) }
    .sorted { $0.summary.updatedAt > $1.summary.updatedAt }
  }

  /// True once the currently selected session has a loaded summary on its host, allowing delayed
  /// auto-expansion on cold launch without observing every summary change.
  private var selectedSummaryLoaded: Bool {
    guard let selected = app.selection, let host = app.host(selected.hostId) else { return false }
    return host.summary(selected.sessionId) != nil
  }

  var body: some View {
    WithPerceptionTracking {
      SwiftUI.Group {
        if let sidebar { sidebarList(sidebar) } else { page }
      }
      .kettuOnChange(of: app.hostFilter) { projectFilter = nil }
    }
  }

  // MARK: Sidebar

  private func sidebarList(_ selection: Binding<SidebarItem?>) -> some View {
    List(selection: selection) {
      Section {
        sectionRow(.sessions, "Sessions", .sessions, badge: app.waitingCount)
        sectionRow(.bots, "Bots", .bot, badge: app.botNeedsYouCount)
        sectionRow(.artifacts, "Artifacts", .artifacts)
        sectionRow(.usage, "Usage", .usage)
      }
      Section {
        HostFilterChips()
        if projects.count > 1 { projectMenu }
      }
      .listRowSeparator(.hidden)
      .listRowBackground(Color.clear)
      .kettuSelectionDisabled()
      let groups = groups
      if groups.isEmpty {
        Text("No sessions yet").foregroundStyle(.secondary).kettuSelectionDisabled()
      }
      ForEach(groups, id: \.id) { group in
        Section {
          ForEach(group.rows) { row in
            let foldKey = row.id
            let hasChildren = !row.children.isEmpty
            let open = hasChildren && app.folds.isOpen(key: foldKey, defaultOpen: row.defaultOpen)
            SessionRow(
              host: row.host,
              summary: row.summary,
              subagents: row.subagents,
              foldedChildren: hasChildren && !open ? row.children.count : nil,
              childrenOpen: hasChildren ? open : nil,
              toggleChildren: hasChildren ? { app.folds.set(key: foldKey, open: !open) } : nil,
              compact: true
            )
            .contextMenu { SessionMenuItems(host: row.host, summary: row.summary) }
            .sessionSwipeActions(app: app, host: row.host, summary: row.summary)
            .tag(SidebarItem.session(SessionRef(hostId: row.host.id, sessionId: row.summary.id)))

            if open {
              ForEach(row.children) { child in
                sidebarChildRow(host: row.host, child: child)
              }
            }
          }
        } header: {
          Text(group.title.shown)
        }
      }
    }
    .listStyle(.sidebar)
    .navigationTitle("")
    .navigationBarTitleDisplayMode(.inline)
    .kettuOnChange(of: app.selection, initial: true) { _, selected in
      ensureSelectedParentExpanded(for: selected)
    }
    .kettuOnChange(of: selectedSummaryLoaded) { _, loaded in
      if loaded { ensureSelectedParentExpanded(for: app.selection) }
    }
    .toolbar {
      AccountToolbarItem(column: .sidebar)
      ToolbarItem(placement: .topBarTrailing) { SearchButton() }
      KettuToolbarSpacer(placement: .topBarTrailing)
      ToolbarItem(placement: .topBarTrailing) { NewSessionButton() }
    }
  }

  @ViewBuilder
  private func sidebarChildRow(host: HostModel, child: SessionSubagents.ExpandableChild) -> some View {
    let ref = SessionRef(hostId: host.id, sessionId: child.summary.id)
    if child.isSubagent {
      SidebarChildRow(host: host, child: child)
        .contextMenu { SessionMenuItems(host: host, summary: child.summary) }
        .tag(SidebarItem.session(ref))
    } else {
      SidebarChildRow(host: host, child: child)
        .contextMenu { SessionMenuItems(host: host, summary: child.summary) }
        .sessionSwipeActions(app: app, host: host, summary: child.summary)
        .tag(SidebarItem.session(ref))
    }
  }

  /// Auto-expands the top-level parent row when a descendant session or sub-agent is selected,
  /// without fighting explicit collapses afterward.
  private func ensureSelectedParentExpanded(for selected: SessionRef?) {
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

  private func sectionRow(
    _ section: AppSection, _ title: LocalizedStringKey, _ icon: ImageResource, badge: Int = 0
  ) -> some View {
    // Keep `.tag` outermost so SwiftUI `List(selection:)` preserves the row's selection tag
    // when a badge modifier is attached.
    Label(title, icon: icon)
      .badge(badge)
      .tag(SidebarItem.section(section))
  }

  // MARK: Page

  private var page: some View {
    List {
      SwiftUI.Group {
        if projects.count > 1 {
          projectMenu.padding(.horizontal, 24).padding(.top, 14)
        }
        let groups = groups
        if groups.isEmpty {
          empty.font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.top, 22)
        }
        ForEach(groups, id: \.id) { group in
          SectionTitle(text: Text(group.title.shown), count: group.rows.count) { EmptyView() }
          ForEach(group.rows) { row in
            SessionLinkRow(host: row.host, summary: row.summary)
          }
        }
      }
      .plainRow()
    }
    .plainList()
    .kettuContentMargins(.bottom, 24, for: .scrollContent)
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private var title: String {
    let name = hostId.flatMap(app.host)?.displayName ?? ""
    switch filter {
    case .all: return name
    case .running: return String(localized: "Running on \(name)")
    case .waiting: return String(localized: "Waiting on \(name)")
    }
  }

  private var empty: Text {
    if filter == .all, let host = hostId.flatMap(app.host) { return Text("No sessions on \(host.displayName) yet.") }
    return Text("No sessions yet")
  }

  // MARK: Project filter

  private var projectMenu: some View {
    let selected = projects.first { $0.path == projectFilter }
    return Menu {
      Picker("Project", selection: $projectFilter) {
        Text("All projects").tag(String?.none)
        ForEach(projects, id: \.path) { project in
          switch project.icon {
          case nil:
            Text(verbatim: project.name).tag(Optional(project.path))
          case .icon(let builtIn, _):
            Label {
              Text(verbatim: project.name)
            } icon: {
              Image(icon: builtIn.imageResource)
            }
            .tag(Optional(project.path))
          case .emoji(let emoji):
            Text(verbatim: "\(emoji) \(project.name)").tag(Optional(project.path))
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        if let icon = selected?.icon {
          ProjectIconMark(
            icon: icon,
            size: 13.5,
            fallback: .line(Palette.ink3),
            defaultIconTint: Palette.ink3,
            relativeTo: .subheadline
          )
          .fixedSize()
        }
        Text(selected?.name ?? String(localized: "All projects")).lineLimit(1)
        Image(icon: .chevronDown).font(.caption2.weight(.semibold))
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  /// The projects that have sessions on the computers shown.
  private var projects: [(path: String, name: String, icon: ProjectIcon?)] {
    var seen: Set<String> = []
    var list: [(path: String, name: String, icon: ProjectIcon?)] = []
    for host in hosts {
      for summary in host.visibleSessions where seen.insert(summary.projectPath).inserted {
        let icon = summary.scratch ? nil : host.projectIcon(summary.projectPath)
        list.append((summary.projectPath, host.projectName(summary.projectPath), icon))
      }
    }
    return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  // MARK: Groups

  private var groups: [Group] {
    let rows = rows
    let needsYou = rows.filter(\.needsYou)
    let rest1 = rows.filter { !$0.needsYou }
    let pinned = rest1.filter { $0.summary.pinnedAt != nil }
      .sorted { ($0.summary.pinnedAt ?? 0) < ($1.summary.pinnedAt ?? 0) }
    let rest2 = rest1.filter { $0.summary.pinnedAt == nil }
    let running = rest2.filter(\.isRunning)
    let rest3 = rest2.filter { !$0.isRunning }
    let unread = rest3.filter { $0.summary.attention == .unread }
    let rest4 = rest3.filter { $0.summary.attention != .unread }
    let calendar = Calendar.current
    let today = rest4.filter { calendar.isDateInToday(Self.date($0.summary)) }
    let yesterday = rest4.filter { calendar.isDateInYesterday(Self.date($0.summary)) }
    let earlier = rest4.filter {
      !calendar.isDateInToday(Self.date($0.summary)) && !calendar.isDateInYesterday(Self.date($0.summary))
    }
    let all: [Group] = [
      ("needsYou", "Needs you", needsYou), ("pinned", "Pinned", pinned), ("running", "Running", running),
      ("unread", "Unread", unread), ("today", "Today", today), ("yesterday", "Yesterday", yesterday),
      ("earlier", "Earlier", earlier),
    ]
    return all.filter { !$0.rows.isEmpty }
  }

  private static func date(_ summary: SessionSummary) -> Date { Date(timeIntervalSince1970: summary.updatedAt / 1000) }
}

/// Indented child sub-session or sub-agent row inside the regular-width split sidebar, carrying
/// its depth indentation, hierarchy mark, agent emblem, title, and live state mark.
private struct SidebarChildRow: View {
  let host: HostModel
  let child: SessionSubagents.ExpandableChild

  private var summary: SessionSummary { child.summary }
  private var active: Bool { summary.attention == .unread || summary.working || summary.waits }

  private var title: String {
    SessionSubagents.displayTitle(
      for: summary,
      subagentFallback: String(localized: "Sub-agent"),
      sessionFallback: String(localized: "New session")
    )
  }

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 8) {
        Image(icon: child.isSubagent ? .bot : .subsession)
          .font(Typography.icon(11.5))
          .foregroundStyle(child.isSubagent ? Palette.ink3 : Palette.faint)
          .frame(width: 13)
          .accessibilityHidden(true)
        Bubble(size: 22) {
          AgentMark(summary.agentId, size: AgentMark.harness(summary.agentId) == "codex" ? 13 : 12)
        }
        Text(verbatim: title)
          .font(.subheadline)
          .fontWeight(active ? .medium : .regular)
          .foregroundStyle(active ? Palette.ink : Palette.ink.opacity(0.88))
          .lineLimit(1)
        Spacer(minLength: 4)
        SubSessionStateMark(summary: summary, size: 11)
      }
      .padding(.leading, child.depth >= 2 ? 30 : 14)
      .padding(.vertical, 3)
      .opacity(host.isOffline ? 0.45 : 1)
      .accessibilityElement(children: .combine)
      .accessibilityLabel(child.isSubagent ? Text("Sub-agent, \(title)") : Text(verbatim: title))
    }
  }
}

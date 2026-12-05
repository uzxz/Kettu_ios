import KettuKit
import SwiftUI

/// Home by project, as the desktop sidebar has it: each computer with how it is connected and
/// folding, its projects with New session, and under each its sessions and tasks on one line,
/// ending in their state. Sessions without a project are under No project. Parent sessions with
/// child sub-sessions or sub-agents can expand inline to switch directly into any descendant.
struct HomeByProject: View {
  let hosts: [HostModel]
  /// The one project shown, by path; nil for all.
  let project: String?
  let runs: RunLines
  var onCustomizeProjectIcon: ((HostModel, Project) -> Void)?
  @Environment(\.appModel) private var app
  @AppStorage("homeFoldedHosts") private var foldedHosts = ""

  var body: some View {
    WithPerceptionTracking {
      ForEach(hosts) { host in
        let folded = isFolded(host)
        HostHeading(host: host, folded: folded) { toggle(host) }
        if !folded {
          let tree = SessionSubagents.TreeIndex(summaries: host.summaries)
          ForEach(groups(host), id: \.path) { group in
            let projectModel = group.scratch ? nil : host.project(group.path)
            ProjectHeading(
              host: host,
              path: group.scratch ? nil : group.path,
              project: projectModel,
              count: group.nodes.count,
              customizeIcon: projectModel.flatMap { target in
                onCustomizeProjectIcon.map { action in { action(host, target) } }
              }
            )
            ForEach(group.nodes) { node in
              let expandable = node.session.map { tree.expandableChildren(of: $0.id) } ?? []
              let defaultOpen = node.session.map { tree.shouldDefaultOpen(parentId: $0.id) } ?? false
              let open = !expandable.isEmpty && app.folds.isOpen(key: node.id, defaultOpen: defaultOpen)
              ProjectItemRow(
                node: node,
                line: node.session.flatMap { runs.line(host, $0) },
                foldedChildren: !expandable.isEmpty && !open ? expandable.count : nil,
                childrenOpen: !expandable.isEmpty ? open : nil,
                toggleChildren: !expandable.isEmpty ? { app.folds.set(key: node.id, open: !open) } : nil
              )
              if open {
                ForEach(expandable) { child in
                  ProjectChildRow(host: host, child: child)
                }
              }
            }
          }
        }
      }
    }
  }

  private var folded: Set<String> { Set(foldedHosts.split(separator: "\n").map(String.init)) }

  private func isFolded(_ host: HostModel) -> Bool { folded.contains(host.id) }

  private func toggle(_ host: HostModel) {
    var set = folded
    if set.contains(host.id) { set.remove(host.id) } else { set.insert(host.id) }
    withAnimation(.kettuSmooth(duration: 0.3)) { foldedHosts = set.sorted().joined(separator: "\n") }
  }

  /// No project first, then the computer's projects in its own order, each with its sessions and
  /// tasks, the latest first.
  private func groups(_ host: HostModel) -> [(path: String, scratch: Bool, nodes: [HomeNode])] {
    let nodes = host.homeTree.sorted { $0.updatedAt > $1.updatedAt }
    var out: [(path: String, scratch: Bool, nodes: [HomeNode])] = []
    let scratch = nodes.filter(\.scratch)
    if !scratch.isEmpty && project == nil { out.append(("", true, scratch)) }
    for item in host.projects where project == nil || item.path == project {
      out.append((item.path, false, nodes.filter { !$0.scratch && $0.projectPath == item.path }))
    }
    return out
  }
}

/// A computer's heading: its system, its name in bold, how it is connected; folded, what runs and
/// how many sessions it has.
private struct HostHeading: View {
  let host: HostModel
  let folded: Bool
  let toggle: () -> Void

  var body: some View {
    WithPerceptionTracking {
      let offline = !host.state.isConnected
      Button(action: toggle) {
        HStack(spacing: 7) {
          HostIcon(host.info, size: 14, relativeTo: .footnote).foregroundStyle(Palette.ink2)
            .opacity(offline ? 0.5 : 1)
          Text(verbatim: host.displayName)
            .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .opacity(offline ? 0.5 : 1)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
          ConnectionMark(signal: host.signal, size: 7).padding(.leading, 3)
          Text(verbatim: host.homeConnection)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 4)
          if folded {
            let nodes = host.homeTree
            if nodes.contains(where: \.running) { DotMatrix(size: 13) }
            Text(nodes.count, format: .number).foregroundStyle(Palette.faint).monospacedDigit()
          }
          Image(icon: folded ? .chevronRight : .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .padding(.horizontal, 20)
        .frame(height: 30)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.top, 12)
      .padding(.bottom, 2)
      .accessibilityValue(folded ? Text("Collapsed") : Text("Expanded"))
    }
  }
}

/// A project's heading with its count and New session in it; No project's folder is dashed.
private struct ProjectHeading: View {
  let host: HostModel
  /// Nil for No project.
  let path: String?
  let project: Project?
  let count: Int
  var customizeIcon: (() -> Void)?
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 10) {
        if let path {
          Button {
            app.open(.project(hostId: host.id, path: path))
          } label: {
            headingLabel(path: path)
          }
          .buttonStyle(.plain)
        } else {
          headingLabel(path: nil)
        }
        Button {
          app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: path))
        } label: {
          Image(icon: .plus).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
            .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!host.state.isConnected)
        .accessibilityLabel("New session")
      }
      .padding(.leading, 21)
      .padding(.trailing, 13)
      .frame(height: 36)
      .contextMenu {
        if let path {
          if let customizeIcon {
            Button(action: customizeIcon) {
              Label("Customize icon…", icon: .paint)
            }
            .disabled(!host.state.isConnected)
          }
          Button {
            app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: path))
          } label: {
            Label("New session", icon: .newSession)
          }
          .disabled(!host.state.isConnected)
          Button {
            app.open(.project(hostId: host.id, path: path))
          } label: {
            Label("Project details", icon: .folder)
          }
        }
      }
    }
  }

  private func headingLabel(path: String?) -> some View {
    HStack(spacing: 10) {
      if path == nil {
        Image(icon: .dashed)
          .font(Typography.icon(17))
          .foregroundStyle(Palette.ink3)
      } else {
        ProjectIconMark(
          icon: project?.icon,
          size: 17,
          fallback: .line(Palette.control),
          defaultIconTint: Palette.iconInk
        )
      }
      (path.map { Text(verbatim: host.projectName($0)) } ?? Text("No project"))
        .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(1)
      if count > 0 {
        Text(count, format: .number).font(Typography.facts).foregroundStyle(Palette.faint).monospacedDigit()
      }
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
  }
}

/// A session or a task under its project: the mark, the title, and its state at the end.
private struct ProjectItemRow: View {
  let node: HomeNode
  let line: RunLine?
  var foldedChildren: Int? = nil
  var childrenOpen: Bool? = nil
  var toggleChildren: (() -> Void)? = nil
  @Environment(\.appModel) private var app

  private var isSelected: Bool {
    guard let session = node.session else { return false }
    return app.selection == SessionRef(hostId: node.host.id, sessionId: session.id)
  }

  var body: some View {
    WithPerceptionTracking {
      switch node.kind {
      case .session(let summary):
        HomeSessionRow(host: node.host, summary: summary, hasKids: !node.children.isEmpty) {
          content(title: summary.shownTitle, unread: summary.attention == .unread, stopped: Self.stopped(summary)) {
            Bubble(size: 20) { AgentMark(summary.agentId, size: 11.5) }
          }
        }
        .overlay(alignment: .leading) {
          if let childrenOpen, let toggleChildren {
            Button(action: toggleChildren) {
              Image(icon: childrenOpen ? .chevronDown : .chevronRight)
                .font(Typography.icon(11, .semibold))
                .foregroundStyle(Palette.faint)
                .frame(width: 24, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .padding(.leading, 22)
            .accessibilityLabel(childrenOpen ? Text("Collapse") : Text("Expand"))
            .accessibilityValue(childrenOpen ? Text("Expanded") : Text("Collapsed"))
          }
        }
      case .task(let task):
        HomeTaskRow(host: node.host, task: task) {
          content(title: task.title, unread: task.unread) { TaskMark(task: task, size: 20) }
        }
      }
    }
  }

  /// A turn that ended on a plan limit or an error, which the row marks like a failure.
  private static func stopped(_ summary: SessionSummary) -> Bool {
    switch RowEnding(summary) {
    case .limit?, .failed?: true
    default: false
    }
  }

  private func content<Mark: View>(
    title: String, unread: Bool, stopped: Bool = false, @ViewBuilder mark: () -> Mark
  ) -> some View {
    HStack(spacing: 9) {
      mark()
      Text(verbatim: title)
        .font(Typography.scaled(14.5, unread ? .semibold : .regular, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      if let foldedChildren {
        HomeFact.below(foldedChildren).font(.caption).fixedSize()
      }
      Spacer(minLength: 4)
      state(unread: unread, stopped: stopped)
    }
    .padding(.leading, 49)
    .padding(.trailing, 20)
    .padding(.vertical, 6)
    .frame(minHeight: 32)
    .background {
      if isSelected {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Palette.selected)
          .padding(.horizontal, 12)
      }
    }
    .contentShape(Rectangle())
    .opacity(node.host.isOffline ? 0.45 : 1)
  }

  /// What waits (the count and the orange dot), what runs, a failure, or unread.
  @ViewBuilder private func state(unread: Bool, stopped: Bool) -> some View {
    HStack(spacing: 4) {
      if node.needsYou {
        Text(node.requests, format: .number).monospacedDigit()
        WaitDot(size: 8, still: true).frame(width: 16, height: 16)
      } else if node.running {
        DotMatrix(size: 14).frame(width: 16, height: 16)
      } else if node.failed || stopped {
        Image(icon: .alert).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong).frame(
          width: Typography.iconSpace(16), height: Typography.iconSpace(16))
      } else if unread {
        UnreadDot().frame(width: 16, height: 16)
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
  }
}

/// Indented child sub-session or sub-agent row under a parent session in project view.
private struct ProjectChildRow: View {
  let host: HostModel
  let child: SessionSubagents.ExpandableChild
  @Environment(\.appModel) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout

  private var summary: SessionSummary { child.summary }
  private var ref: SessionRef { SessionRef(hostId: host.id, sessionId: summary.id) }
  private var isSelected: Bool { app.selection == ref }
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
      Button {
        app.open(ref, regular: inSplitLayout || app.regular)
      } label: {
        HStack(spacing: 8) {
          Image(icon: child.isSubagent ? .bot : .subsession)
            .font(Typography.icon(11))
            .foregroundStyle(child.isSubagent ? Palette.ink3 : Palette.faint)
            .frame(width: 12)
            .accessibilityHidden(true)
          Bubble(size: 18) { AgentMark(summary.agentId, size: 10.5) }
          Text(verbatim: title)
            .font(Typography.scaled(13.5, active ? .medium : .regular, relativeTo: .footnote))
            .foregroundStyle(active ? Palette.ink : Palette.ink.opacity(0.86))
            .lineLimit(1)
          Spacer(minLength: 4)
          SubSessionStateMark(summary: summary, size: 10.5)
        }
        .padding(.leading, child.depth >= 2 ? 82 : 66)
        .padding(.trailing, 20)
        .padding(.vertical, 5)
        .frame(minHeight: 30)
        .background {
          if isSelected {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(Palette.selected)
              .padding(.horizontal, 12)
          }
        }
        .contentShape(Rectangle())
        .opacity(host.isOffline ? 0.45 : 1)
      }
      .buttonStyle(RowPressStyle())
      .contextMenu { SessionMenuItems(host: host, summary: summary) }
      .accessibilityElement(children: .combine)
      .accessibilityLabel(child.isSubagent ? Text("Sub-agent, \(title)") : Text(verbatim: title))
    }
  }
}

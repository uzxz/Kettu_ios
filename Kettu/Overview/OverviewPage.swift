import KettuKit
import SwiftUI

/// Every task and top-level session with something to say, on every computer: what is ready to
/// take, what waits for the user, what runs and what stopped, as Inbox, Flow or Timeline.
struct OverviewPage: View {
  @Environment(\.appModel) private var app
  @State private var layout = OverviewPrefs.layout
  @State private var grouping = OverviewPrefs.grouping
  @State private var filter: OverviewState?
  @State private var bottomInset: CGFloat = 0

  /// iOS 26+ 对齐底部悬浮 TabBar 距屏底 26pt 的位置；iOS 18 贴安全区上方 8pt。
  private var overviewBarBottomPadding: CGFloat {
    if #available(iOS 26.0, *) { 26 - bottomInset } else { 8 }
  }

  var body: some View {
    WithPerceptionTracking {
      let rows = OverviewRow.rows(app.hosts)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if !rows.isEmpty {
            switch layout {
            case .inbox:
              OverviewInbox(rows: rows)
            case .flow, .timeline:
              OverviewCounts(rows: rows, filter: $filter)
              let shown = rows.filter { filter == nil || $0.state == filter }
              if shown.isEmpty {
                Text("Nothing in this state.").foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity).padding(.top, 60)
              } else if layout == .flow {
                grouped(shown) { OverviewFlowRow(row: $0) }
              } else {
                OverviewTimeline { ticks in
                  grouped(shown, timeline: true) { OverviewTimelineRow(row: $0, ticks: ticks) }
                }
              }
            }
          }
          Color.clear.frame(height: 96)
        }
      }
      .background(Palette.app)
      .overlay {
        if rows.isEmpty { OverviewEmpty() }
      }
      .overlay(alignment: .bottom) {
        // iOS 26+ 对齐底部悬浮 TabBar 位置；iOS 18 贴合底部安全区上方 8pt，避免紧压 Home 指示条。
        OverviewViewBar(layout: $layout).padding(.bottom, overviewBarBottomPadding)
      }
      .onGeometryChange(for: CGFloat.self) {
        $0.safeAreaInsets.bottom
      } action: {
        bottomInset = $0
      }
      .navigationTitle("Overview")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if layout != .inbox {
          ToolbarItem(placement: .topBarTrailing) {
            Menu {
              Picker("Group by", selection: $grouping) {
                Text("By state").tag(OverviewGrouping.state)
                Text("By project").tag(OverviewGrouping.project)
              }
            } label: {
              Label("More", icon: .more)
            }
          }
        }
      }
      .kettuOnChange(of: layout) { _, now in OverviewPrefs.layout = now }
      .kettuOnChange(of: grouping) { _, now in OverviewPrefs.grouping = now }
      .task(id: OverviewRow.key(rows)) { await app.overview.refresh(rows) }
    }
  }

  /// The rows under their state's heading, or under their project's. Timeline's headings sit
  /// closer to its rows, whose tracks already part them, on the chart's margins.
  @ViewBuilder
  private func grouped<Row: View>(
    _ rows: [OverviewRow], timeline: Bool = false, @ViewBuilder row: @escaping (OverviewRow) -> Row
  ) -> some View {
    switch grouping {
    case .state:
      ForEach(OverviewState.allCases, id: \.self) { state in
        let list = rows.filter { $0.state == state }
        if !list.isEmpty {
          if timeline {
            OverviewStateHeader(
              state: state, count: list.count, top: 16, bottom: 2, inset: OverviewTimelineRow.inset)
          } else {
            OverviewStateHeader(state: state, count: list.count)
          }
          ForEach(list) { row($0) }
        }
      }
    case .project:
      ForEach(projects(rows), id: \.key) { project in
        OverviewProjectHeader(name: project.name, rows: project.rows, icon: project.icon, scratch: project.scratch)
        ForEach(project.rows) { row($0) }
      }
    }
  }

  /// The rows by computer and project, in the order their first row comes.
  private func projects(_ rows: [OverviewRow]) -> [(
    key: String, name: String, icon: ProjectIcon?, scratch: Bool, rows: [OverviewRow]
  )] {
    var out: [(key: String, name: String, icon: ProjectIcon?, scratch: Bool, rows: [OverviewRow])] = []
    for row in rows {
      let scratch = row.node.scratch
      let key = scratch ? "\(row.host.id)/" : "\(row.host.id)/\(row.node.projectPath)"
      if let index = out.firstIndex(where: { $0.key == key }) {
        out[index].rows.append(row)
      } else {
        var name = scratch ? String(localized: "No project") : row.host.projectName(row.node.projectPath)
        if app.hosts.count > 1 { name += " · \(row.host.displayName)" }
        let icon = scratch ? nil : row.host.projectIcon(row.node.projectPath)
        out.append((key, name, icon, scratch, [row]))
      }
    }
    return out
  }
}

/// A row of Flow: the title and its time, where it comes from, its steps, what it is at when that
/// is more than the step, what it made, and its sub-sessions to unfold. A tap opens it.
struct OverviewFlowRow: View {
  let row: OverviewRow
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var open = false

  var body: some View {
    WithPerceptionTracking {
      let facts = app.overview.facts(row, hostCount: app.hosts.count)
      let subs = row.subSessions
      VStack(alignment: .leading, spacing: 0) {
        Button {
          OverviewOpen.row(row, app: app, regular: sizeClass == .regular)
        } label: {
          HStack(alignment: .top, spacing: 12) {
            OverviewMark(row: row).padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
              HStack(spacing: 8) {
                Text(verbatim: facts.title).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                OverviewTime(row: row, since: facts.since)
              }
              Text(verbatim: facts.sub()).font(.footnote).foregroundStyle(.secondary).lineLimit(1).padding(.top, -3)
              OverviewStepStrip(steps: facts.steps)
              if row.state != .running { OverviewNow(state: row.state, text: facts.now) }
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        VStack(alignment: .leading, spacing: 5) {
          if !facts.outputs.isEmpty { OverviewOutputs(outputs: facts.outputs, host: row.host) }
          if !subs.isEmpty {
            Button {
              withAnimation(.kettuSnappy(duration: 0.25)) { open.toggle() }
            } label: {
              HStack(spacing: 5) {
                Image(icon: .chevronRight).font(Typography.icon(13))
                  .rotationEffect(.degrees(open ? 90 : 0))
                Text("\(subs.count) sub-sessions")
              }
              .font(.footnote.weight(.medium))
              .foregroundStyle(.secondary)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
          }
        }
        .padding(.leading, 40)
        .padding(.top, facts.outputs.isEmpty && subs.isEmpty ? 0 : 5)
        if open {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(subs) { OverviewSubRow(child: $0, host: row.host) }
          }
          .padding(.leading, 40)
          .padding(.top, 2)
        }
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 10)
      .opacity(row.host.isOffline ? 0.45 : 1)
    }
  }
}

/// Where a row leads: its session or its task.
enum OverviewOpen {
  static func row(_ row: OverviewRow, app: AppModel, regular: Bool) {
    switch row.node.kind {
    case .task(let task): app.open(TaskRef(hostId: row.host.id, taskId: task.id))
    case .session(let summary):
      app.open(SessionRef(hostId: row.host.id, sessionId: summary.id), regular: regular)
    }
  }
}

// MARK: Inbox

/// What is ready or waits for the user, with what runs and what stopped folded into a row each; a
/// row pushes its details.
struct OverviewInbox: View {
  let rows: [OverviewRow]
  @State private var unfolded: Set<OverviewState> = []

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      let forYou = rows.filter { $0.state == .ready || $0.state == .you }
      let first = [OverviewState.ready, .you].first { state in rows.contains { $0.state == state } }
      ForEach([OverviewState.ready, .you], id: \.self) { state in
        let list = rows.filter { $0.state == state }
        if !list.isEmpty {
          // The page opens on its first heading, right under the bar.
          OverviewStateHeader(state: state, count: list.count, top: state == first ? 4 : 22)
          ForEach(list) { OverviewInboxRow(row: $0) }
        }
      }
      if forYou.isEmpty {
        Text("Nothing needs you right now.").foregroundStyle(.secondary)
          .padding(.horizontal, 24).padding(.top, 28)
      }
      let rest = rows.filter { $0.state == .running || $0.state == .stopped }
      if !rest.isEmpty {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 24).padding(.top, 14)
      }
      ForEach([OverviewState.running, .stopped], id: \.self) { state in
        let list = rows.filter { $0.state == state }
        if !list.isEmpty {
          folded(state, list)
          if unfolded.contains(state) {
            ForEach(list) { OverviewInboxRow(row: $0) }
          }
        }
      }
    }
  }

  private func folded(_ state: OverviewState, _ list: [OverviewRow]) -> some View {
    let open = unfolded.contains(state)
    return Button {
      withAnimation(.kettuSnappy(duration: 0.25)) {
        if open { unfolded.remove(state) } else { unfolded.insert(state) }
      }
    } label: {
      HStack(spacing: 12) {
        Bubble {
          if state == .running {
            DotMatrix(size: 14)
          } else {
            Image(icon: .alert).font(Typography.icon(16)).foregroundStyle(Palette.dangerStrong)
          }
        }
        Group {
          if state == .running { Text("\(list.count) running") } else { Text("\(list.count) stopped") }
        }
        .fontWeight(.medium)
        .fixedSize()
        Text(verbatim: names(list)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        Spacer(minLength: 0)
        Image(icon: .chevronDown).font(Typography.icon(14)).foregroundStyle(.tertiary)
          .rotationEffect(.degrees(open ? 180 : 0))
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
  }

  private func names(_ list: [OverviewRow]) -> String {
    list.map { row in
      switch row.node.kind {
      case .task(let task): task.title
      case .session(let summary): summary.shownTitle
      }
    }
    .formatted(.list(type: .and).locale(ShownLanguage.locale))
  }
}

struct OverviewInboxRow: View {
  let row: OverviewRow
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let facts = app.overview.facts(row, hostCount: app.hosts.count)
      Button {
        app.open(.overviewDetail(hostId: row.host.id, parentId: row.node.parentId))
      } label: {
        HStack(alignment: .top, spacing: 12) {
          OverviewMark(row: row).padding(.top, 1)
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
              Text(verbatim: facts.title).fontWeight(.medium).lineLimit(1)
              Spacer(minLength: 0)
              OverviewTime(row: row, since: facts.since)
              Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
            }
            Text(verbatim: facts.sub()).font(.footnote).foregroundStyle(Palette.ink3).lineLimit(1).padding(.top, -2)
            OverviewNow(state: row.state, text: facts.now).padding(.top, 3)
            if !facts.outputs.isEmpty {
              OverviewOutputs(outputs: facts.outputs, host: row.host, opens: false).padding(.top, 4)
            }
          }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
      }
      .buttonStyle(RowPressStyle())
      .opacity(row.host.isOffline ? 0.45 : 1)
    }
  }
}

/// The view switch at the thumb, where the tab bar sits on the tabs: a glass segment.
private struct OverviewViewBar: View {
  @Binding var layout: OverviewLayout
  @Namespace private var space

  var body: some View {
    HStack(spacing: 0) {
      item(.inbox, Text("Inbox"))
      item(.flow, Text("Flow"))
      item(.timeline, Text("Timeline"))
    }
    .padding(4)
    .kettuGlass(in: Capsule(), interactive: true)
    .kettuSensoryFeedback(.selection, trigger: layout)
  }

  private func item(_ value: OverviewLayout, _ title: Text) -> some View {
    Button {
      withAnimation(.kettuSnappy(duration: 0.25)) { layout = value }
    } label: {
      title
        .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(layout == value ? Palette.ink : Palette.ink2)
        .padding(.horizontal, 21)
        .frame(height: 44)
        .background {
          if layout == value {
            Capsule().fill(Palette.raised).shadow(color: .black.opacity(0.1), radius: 3, y: 1)
              .matchedGeometryEffect(id: "on", in: space)
          }
        }
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(layout == value ? .isSelected : [])
  }
}

/// Nothing to show: the Overview's mark on a tile, All quiet and what shows here, a third of the
/// way down the page.
private struct OverviewEmpty: View {
  var body: some View {
    GeometryReader { geo in
      content.padding(.top, geo.size.height * 0.34).frame(maxWidth: .infinity)
    }
  }

  private var content: some View {
    VStack(spacing: 0) {
      Tile(icon: .overview, size: .large)
      Text("All quiet")
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.top, 16)
      Text(
        "Tasks and sessions show here while they run, wait for you, stop, or finish with something you have not seen."
      )
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .multilineTextAlignment(.center)
      .lineSpacing(3)
      .padding(.top, 6)
    }
    .padding(.horizontal, 36)
  }
}

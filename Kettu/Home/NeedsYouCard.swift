import KettuKit
import SwiftUI

/// A request on Home's Needs you card: a session that asks, wherever it hangs, a workflow task
/// that waits for the user, or a workflow suggestion that waits for Start. The Routines pages show
/// the same card for a routine's run that waits.
struct NeedItem: Identifiable {
  enum Kind {
    case session(SessionSummary)
    case task(TaskSummary)
    case run(RoutineNeed)
  }

  let host: HostModel
  /// The top-level row it belongs to; nil for a routine's run, which Home does not list.
  let node: HomeNode?
  let kind: Kind
  /// The row it hangs under, when it is not that row itself.
  let parentTitle: String?
  /// When it began to wait, as the host says, else when its session last changed.
  let askedAt: Double

  var id: String {
    switch kind {
    case .session(let summary): "\(host.id)/\(summary.id)"
    case .task(let task): "\(host.id)/task/\(task.id)"
    case .run(let need): "\(host.id)/run/\(need.run.id)"
    }
  }

  var title: String {
    switch kind {
    case .session(let summary): summary.shownTitle
    case .task(let task): task.title
    case .run(let need): need.routine.name
    }
  }

  /// Every request below Needs you's parents plus waiting active Bot work sessions, newest first.
  static func items(
    _ needsYou: [HomeNode], botWaiting: [(host: HostModel, summary: SessionSummary)] = [], asks: PendingAsks
  ) -> [NeedItem] {
    var out: [NeedItem] = []
    for node in needsYou {
      let host = node.host
      let title = node.session?.shownTitle ?? node.task?.title
      func add(_ summary: SessionSummary, under parent: String?) {
        guard !out.contains(where: { $0.id == "\(host.id)/\(summary.id)" }) else { return }
        let at = asks.askedAt(host, summary.id) ?? summary.updatedAt
        out.append(NeedItem(host: host, node: node, kind: .session(summary), parentTitle: parent, askedAt: at))
      }
      switch node.kind {
      case .session(let summary): if summary.waits { add(summary, under: nil) }
      case .task(let task):
        if node.ownWaits {
          out.append(NeedItem(host: host, node: node, kind: .task(task), parentTitle: nil, askedAt: task.updatedAt))
        }
      }
      for agent in node.subagents where agent.waits { add(agent, under: title) }
      for child in node.children {
        if let asking = child.asking {
          add(asking, under: child.session?.id == asking.id ? title : child.session?.shownTitle)
        }
      }
    }
    for (host, summary) in botWaiting {
      guard !out.contains(where: { $0.id == "\(host.id)/\(summary.id)" }) else { continue }
      let at = asks.askedAt(host, summary.id) ?? summary.updatedAt
      out.append(NeedItem(host: host, node: nil, kind: .session(summary), parentTitle: nil, askedAt: at))
    }
    return out.sorted { $0.askedAt > $1.askedAt }
  }
}

/// A routine's run that waits for the user, on the Routines pages: its session holds the request,
/// and the card's head opens it.
struct RoutineNeed {
  let routine: Routine
  let run: RoutineRun
  let sessionId: String
  let open: () -> Void
}

/// Needs you as one card: the open request with what it asks and its answers, the others as
/// two-line rows under it, one tap opening another; answering one opens the next.
struct NeedsYouCard: View {
  let items: [NeedItem]
  /// The request open, by id; the newest when nil or once it is answered.
  @Binding var openId: String?
  let asks: PendingAsks
  let views: TaskViews

  var body: some View {
    WithPerceptionTracking {
      let open = items.first { $0.id == openId } ?? items.first
      VStack(spacing: 0) {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
          let isOpen = item.id == open?.id
          NeedRow(item: item, open: isOpen, asks: asks, view: view(item)) {
            withAnimation(.kettuSmooth(duration: 0.32)) { openId = item.id }
          }
          .overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 54) }
          }
        }
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
      .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 8)
      .padding(.top, 8)
    }
  }

  private func view(_ item: NeedItem) -> TaskView? {
    if case .task(let task) = item.kind { return views.view(item.host, task.id) }
    return nil
  }
}

/// One request on the card: open, its head with the facts and then what it asks with the answers;
/// folded, the title and one line saying what it asks.
private struct NeedRow: View {
  let item: NeedItem
  let open: Bool
  let asks: PendingAsks
  let view: TaskView?
  let choose: () -> Void
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  private var host: HostModel { item.host }

  var body: some View {
    WithPerceptionTracking {
      VStack(alignment: .leading, spacing: 0) {
        Button(action: open ? openTarget : choose) { head }
          .buttonStyle(RowPressStyle())
        if open {
          body(for: item)
            .padding(.horizontal, 12)
            .padding(.bottom, 13)
            .disabled(!host.state.isConnected)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
      }
      .clipped()
    }
  }

  private var head: some View {
    HStack(alignment: .top, spacing: 12) {
      mark.padding(.top, 2)
      // Each line padded to the kit's 1.38 line height, as `Row` does.
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: item.title).font(Typography.rowTitle).foregroundStyle(Palette.ink).lineLimit(1)
          Spacer(minLength: 0)
          if item.node?.pinnedAt != nil {
            Image(icon: .pin).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
          TimelineView(.periodic(from: .now, by: 30)) { context in
            meta(at: context.date).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
          }
          .fixedSize()
        }
        .padding(.vertical, 1.5)
        if open {
          facts.padding(.vertical, 1.2)
        } else {
          HStack(spacing: 6) {
            Image(icon: icon).font(Typography.icon(14)).foregroundStyle(Palette.attDot)
            line.lineLimit(1).foregroundStyle(Palette.ink2)
            Spacer(minLength: 0)
            Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
          }
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .padding(.top, 1)
          .padding(.vertical, 1.35)
        }
      }
    }
    .padding(.leading, 12)
    .padding(.trailing, 14)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityHint(open ? Text("Opens the session") : Text("Shows this request"))
  }

  @ViewBuilder private var mark: some View {
    Group {
      switch item.kind {
      case .session(let summary): Bubble { summary.mark }
      case .task(let task): TaskMark(task: task)
      case .run(let need): Bubble { AgentMark(need.routine.agentId, size: 17) }
      }
    }
    .overlay(alignment: .topTrailing) { AskDot().offset(x: 3, y: -3) }
  }

  /// How long it has waited; a task's step it is at before.
  private func meta(at now: Date) -> Text {
    let ago =
      host.state.isConnected
      ? RelativeTime.short(item.askedAt, now: now) : RelativeTime.clock(item.askedAt)
    if case .task(let task) = item.kind, let at = task.at {
      return Text(verbatim: "\(at)/\(task.steps.count) · \(ago)")
    }
    return Text(verbatim: ago)
  }

  /// A session's own facts, or the row it hangs under, and the computer.
  @ViewBuilder private var facts: some View {
    let gap: CGFloat = 8
    switch item.kind {
    case .session(let summary) where item.parentTitle == nil:
      if let botRef = summary.bot {
        HStack(spacing: 0) {
          BotOriginBadge(ref: botRef, bot: host.bot(botRef.botId), sourceLabel: host.botSourceLabel(for: summary))
            .layoutPriority(1)
          ProjectHomeFact(icon: host.projectIcon(summary.projectPath), name: host.projectName(summary.projectPath))
            .padding(.leading, gap)
            .layoutPriority(1)
          Spacer(minLength: 0)
            .layoutPriority(-2)
          HomeHostFact(host: host, leadingSpacing: gap)
            .layoutPriority(0)
        }
        .font(.footnote)
      } else {
        SessionFacts(host: host, summary: summary)
      }
    case .task(let task):
      HStack(spacing: 0) {
        ProjectHomeFact(icon: host.projectIcon(task.projectPath), name: host.projectName(task.projectPath))
          .layoutPriority(1)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        HomeHostFact(host: host, leadingSpacing: gap)
          .layoutPriority(0)
      }
      .font(.footnote)
    case .run(let need):
      HStack(spacing: 0) {
        if let path = need.routine.projectPath {
          ProjectHomeFact(icon: host.projectIcon(path), name: host.projectName(path))
            .layoutPriority(1)
        } else {
          HomeFact(icon: .chat, text: Text("No project"))
            .layoutPriority(1)
        }
        HomeFact(icon: .clock, text: RoutineFormat.runOf(need.run))
          .padding(.leading, gap)
          .layoutPriority(0)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        HomeHostFact(host: host, leadingSpacing: gap)
          .layoutPriority(0)
      }
      .font(.footnote)
    default:
      HStack(spacing: 0) {
        HomeFact(icon: .subsession, text: Text(verbatim: item.parentTitle ?? ""))
          .layoutPriority(1)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        HomeHostFact(host: host, leadingSpacing: gap)
          .layoutPriority(0)
      }
      .font(.footnote)
    }
  }

  // MARK: What it asks, folded

  private var sessionId: String? {
    if case .session(let summary) = item.kind { return summary.id }
    if case .run(let need) = item.kind { return need.sessionId }
    return nil
  }

  private var ask: OpenRequest? { sessionId.flatMap { asks.ask(host, $0) } }

  private var folder: String? {
    if case .session(let summary) = item.kind { return summary.projectPath }
    if case .run(let need) = item.kind { return need.routine.projectPath }
    return nil
  }

  private var taskNeed: TaskNeed? {
    view?.needs.last { need in
      if case .asking = need { return false }
      if case .unknown = need { return false }
      return true
    }
  }

  private var icon: ImageResource {
    if case .task = item.kind { return .review }
    if sessionId.flatMap({ asks.suggestion(host, $0) }) != nil { return .workflow }
    return ask?.icon ?? .clock
  }

  private var line: Text {
    if case .task(let task) = item.kind { return TaskNeedWords.line(taskNeed, view: view, task: task, host: host) }
    if let suggestion = sessionId.flatMap({ asks.suggestion(host, $0) }) {
      return Text("Suggests a workflow: \(suggestion.title ?? suggestion.task)")
    }
    if let ask { return ask.headline(computer: host.displayName, folder: folder, mono: 13) }
    return host.state.isConnected ? Text("Reading the request…") : Text("Waiting for you")
  }

  // MARK: Open

  @ViewBuilder private func body(for item: NeedItem) -> some View {
    WithPerceptionTracking {
      switch item.kind {
      case .session(let summary):
        if let suggestion = asks.suggestion(host, summary.id) {
          SuggestionBody(suggestion: suggestion, open: openTarget)
        } else if let ask {
          RequestCard(
            request: ask, answerer: asks.answerer(host, summary.id),
            computer: host.displayName, folder: summary.projectPath, drafts: asks.drafts,
            connected: host.state.isConnected, failure: asks.failure(host, summary.id), open: openTarget
          )
          .id(ask.id)
        } else {
          VStack(alignment: .leading, spacing: 0) {
            RequestLead(icon: .clock, text: line)
            CardAnswers {
              Button(action: openTarget) {
                Label("Open session", icon: .external)
              }
              .buttonStyle(.card(.primary))
            }
            .padding(.top, 4)
          }
        }
      case .task(let task):
        TaskNeedBody(need: taskNeed, view: view, task: task, host: host)
      case .run(let need):
        if let ask {
          RequestCard(
            request: ask, answerer: asks.answerer(host, need.sessionId),
            computer: host.displayName, folder: need.routine.projectPath, drafts: asks.drafts,
            connected: host.state.isConnected, failure: asks.failure(host, need.sessionId), open: openTarget
          )
          .id(ask.id)
        } else {
          VStack(alignment: .leading, spacing: 0) {
            RequestLead(icon: .clock, text: line)
            CardAnswers {
              Button(action: openTarget) {
                Label("Open run", icon: .external)
              }
              .buttonStyle(.card(.primary))
            }
            .padding(.top, 4)
          }
        }
      }
    }
  }

  private func openTarget() {
    switch item.kind {
    case .session(let summary):
      app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: sizeClass == .regular)
    case .task(let task):
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    case .run(let need):
      need.open()
    }
  }
}

/// A workflow suggestion that waits: answered on the session's page, where its card is drawn.
private struct SuggestionBody: View {
  let suggestion: KettuKit.WorkflowSuggestion
  let open: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      RequestLead(
        icon: .workflow,
        text: Text(
          "Suggests running \(Text(verbatim: suggestion.title ?? suggestion.task).foregroundStyle(Palette.ink).fontWeight(.medium)) as a workflow"
        ))
      CardAnswers {
        Button(action: open) {
          Label("Open session", icon: .external)
        }
        .buttonStyle(.card(.primary))
      }
      .padding(.top, 4)
    }
  }
}

/// What a task waits for, in words.
enum TaskNeedWords {
  static func step(_ id: String, view: TaskView?, task: TaskSummary) -> String {
    view?.workflow.stepName(id, locale: TaskWords.locale) ?? task.steps.first { $0.id == id }?.name ?? id
  }

  /// What the task waits for; with `strong`, the step's name in ink.
  static func line(_ need: TaskNeed?, view: TaskView?, task: TaskSummary, host: HostModel, strong: Bool = false)
    -> Text
  {
    func name(_ id: String) -> Text {
      let text = Text(verbatim: step(id, view: view, task: task))
      return strong ? text.fontWeight(.medium).foregroundColor(Palette.ink) : text
    }
    return switch need {
    case .review(let id, _): Text("\(name(id)) is waiting for your review")
    case .person(let id, _): Text("Your turn: \(name(id))")
    case .stuck(let id, _, _, _): Text("\(name(id)) is stuck")
    case .blocked(let id, _): Text("\(name(id)) can't start")
    case .endMerge: Text("The task's branch didn't merge at the end")
    default: host.state.isConnected ? Text("Reading what it waits for…") : Text("Waiting for you")
    }
  }
}

/// A task's turn, open: "Step 2 of 6 · Design is waiting for your review", the document it
/// handed in, and one button that goes straight to it.
private struct TaskNeedBody: View {
  let need: TaskNeed?
  let view: TaskView?
  let task: TaskSummary
  let host: HostModel
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      VStack(alignment: .leading, spacing: 0) {
        RequestLead(icon: .review, text: lead)
        if let document {
          HStack(spacing: 6) {
            Image(icon: .doc).font(Typography.icon(15)).foregroundStyle(Palette.ink2)
            Text(verbatim: document.title).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
            Text("Document").font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
              .fixedSize()
          }
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .padding(.leading, 9)
          .padding(.trailing, 10)
          .frame(minHeight: 30)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        CardAnswers {
          Button(action: go) {
            Label {
              button.title
            } icon: {
              Image(icon: button.icon)
            }
          }
          .buttonStyle(.card(.primary))
        }
        .padding(.top, 12)
      }
    }
  }

  /// "Step 2 of 6 · Design is waiting for your review", the step in ink.
  private var lead: Text {
    let words = TaskNeedWords.line(need, view: view, task: task, host: host, strong: true)
    guard let at = task.at else { return words }
    return Text("Step \(at) of \(task.steps.count) · \(words)")
  }

  /// The document a step handed in for review.
  private var document: HandedDocument? {
    guard case .review(_, let roundId) = need else { return nil }
    return view?.rounds.first { $0.id == roundId }?.document
  }

  private var button: (title: Text, icon: ImageResource) {
    switch need {
    case .review(let id, _): (Text("Review \(TaskNeedWords.step(id, view: view, task: task))"), .review)
    case .person: (Text("Answer"), .message)
    default: (Text("Open task"), .external)
    }
  }

  private func go() {
    let ref = TaskRef(hostId: host.id, taskId: task.id)
    if case .review(_, let roundId) = need { app.openDocument(of: ref, roundId: roundId) } else { app.open(ref) }
  }
}

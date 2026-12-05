import KettuKit
import SwiftUI

/// A row's state on the Overview, in the order the page lists them: what is done and waits to be
/// taken comes first.
enum OverviewState: CaseIterable, Hashable {
  case ready, you, running, stopped

  var title: LocalizedStringKey {
    switch self {
    case .ready: "Ready to deliver"
    case .you: "Needs you"
    case .running: "Running"
    case .stopped: "Stopped"
    }
  }

  var color: Color {
    switch self {
    case .ready: Palette.ok
    case .you: TaskInk.amber
    case .running: Palette.attDot
    case .stopped: Palette.dangerStrong
    }
  }
}

enum OverviewLayout: String, CaseIterable {
  case inbox, flow, timeline
}

enum OverviewGrouping: String {
  case state, project
}

/// How a step looks on a row: as the desktop draws a task's steps and a session's plan.
enum StepLook: Hashable {
  case done, running, you, error, waiting, todo
}

struct OverviewStep: Identifiable, Hashable {
  let id: String
  let name: String
  let look: StepLook
  var agentId: String?
  var startedAt: Double?
  var endedAt: Double?
}

/// What a row made, to take: a pull request opens in Safari, an artifact in the viewer.
enum OverviewOutput: Hashable, Identifiable {
  case pullRequest(url: String, number: Int, state: String?)
  case artifact(id: String, title: String)

  var id: String {
    switch self {
    case .pullRequest(let url, _, _): url
    case .artifact(let id, _): id
    }
  }
}

/// A task or a top-level session that has something to say, from Home's parents on every computer.
struct OverviewRow: Identifiable {
  let node: HomeNode
  let state: OverviewState

  var id: String { node.id }
  var host: HostModel { node.host }
  var updatedAt: Double { node.updatedAt }

  /// The desktop's rules: an ended task only while unread, a session that has nothing new to show
  /// left out.
  static func state(_ node: HomeNode) -> OverviewState? {
    switch node.kind {
    case .task(let task):
      if task.archivedAt != nil { return nil }
      if task.status != .running { return task.unread ? .ready : nil }
      if task.error { return .stopped }
      if node.needsYou { return .you }
      return .running
    case .session(let summary):
      if node.needsYou { return .you }
      if summary.attention == .error || summary.status == .failed { return .stopped }
      if case .limit? = RowEnding(summary) { return .stopped }
      if case .failed? = RowEnding(summary) { return .stopped }
      if node.running || summary.status == .starting { return .running }
      let unread =
        summary.attention == .unread || node.children.contains { $0.session?.attention == .unread }
      return unread ? .ready : nil
    }
  }

  /// Every computer's rows, by state and then the latest first.
  static func rows(_ hosts: [HostModel]) -> [OverviewRow] {
    let order = OverviewState.allCases
    return hosts.flatMap { host in
      host.homeTree.compactMap { node in state(node).map { OverviewRow(node: node, state: $0) } }
    }
    .sorted { a, b in
      let (x, y) = (order.firstIndex(of: a.state) ?? 0, order.firstIndex(of: b.state) ?? 0)
      return x != y ? x < y : a.updatedAt > b.updatedAt
    }
  }

  /// What is for the user, ready to take or waiting for an answer: the Overview button's badge.
  static func badge(_ hosts: [HostModel]) -> Int {
    hosts.reduce(0) { $0 + $1.cachedOverviewBadge }
  }

  /// A key that changes whenever a row or what it shows does.
  static func key(_ rows: [OverviewRow]) -> String {
    rows.map { "\($0.id)/\($0.updatedAt)/\($0.host.state.isConnected)" }.joined(separator: ",")
  }
}

/// A row's facts for every view: read from the summaries, a task's full view and a session's
/// outputs on its computer.
struct OverviewFacts {
  var title: String
  var project: String
  /// The workflow's name, or the agent's.
  var by: String
  /// The computer's name, when more than one is paired.
  var hostName: String?
  /// Nil for a session without a plan.
  var steps: [OverviewStep]?
  var now: String
  var outputs: [OverviewOutput]
  /// When what it does now started, for a running row.
  var since: Double
  /// A session's outputs once read.
  var read: SessionOutputs?
  /// What a task waits on, short, such as "Design · your review".
  var waitsOn: String?

  /// "habit-tracker · Feature development · Mac mini", the project left out under its heading.
  func sub(project shown: Bool = true) -> String {
    [shown ? project : nil, by, hostName].compactMap { $0 }.joined(separator: " · ")
  }

  /// The step in front: the first that is neither done nor still to come.
  var front: OverviewStep? {
    steps?.first { $0.look != .done && $0.look != .todo }
  }
}

/// What the Overview reads beyond the summaries: each listed session's outputs, again whenever it
/// changes, and each listed task's full view, for its documents and its workflow's names.
@Perceptible
final class OverviewReads {
  private var outputs: [String: (updatedAt: Double, value: SessionOutputs)] = [:]
  let views = TaskViews()

  func outputs(_ row: OverviewRow) -> SessionOutputs? {
    guard let summary = row.node.session else { return nil }
    return outputs["\(row.host.id)/\(summary.id)"]?.value
  }

  /// 并发拉取缺失或过期的会话输出并一次性合并写入，避免串行请求引发 N 次整页重建，同时限制缓存上限。
  func refresh(_ rows: [OverviewRow]) async {
    await views.refresh(rows.map(\.node).filter(\.isTask))
    let targets: [(key: String, client: HostClient, sessionId: String, updatedAt: Double)] = rows.compactMap { row in
      guard let summary = row.node.session, row.host.state.isConnected else { return nil }
      let key = "\(row.host.id)/\(summary.id)"
      guard outputs[key]?.updatedAt != summary.updatedAt else { return nil }
      return (key, row.host.client, summary.id, summary.updatedAt)
    }
    guard !targets.isEmpty else { return }
    var fetched: [String: (updatedAt: Double, value: SessionOutputs)] = [:]
    await withTaskGroup(of: (String, Double, SessionOutputs)?.self) { group in
      for target in targets {
        group.addTask {
          guard let read = try? await target.client.sessionOutputs(target.sessionId) else { return nil }
          return (target.key, target.updatedAt, read)
        }
      }
      for await result in group {
        if let (key, updatedAt, read) = result { fetched[key] = (updatedAt, read) }
      }
    }
    guard !fetched.isEmpty else { return }
    var next = outputs
    for (key, entry) in fetched { next[key] = entry }
    if next.count > 200 {
      let kept = Set(rows.compactMap { row in row.node.session.map { "\(row.host.id)/\($0.id)" } })
      next = next.filter { kept.contains($0.key) }
    }
    outputs = next
  }

  func facts(_ row: OverviewRow, hostCount: Int) -> OverviewFacts {
    let host = row.host
    let hostName = hostCount > 1 ? host.displayName : nil
    switch row.node.kind {
    case .task(let task):
      let view = views.view(host, task.id)
      let steps = task.steps.map { step in
        OverviewStep(
          id: step.id, name: view.map { TaskWords.step($0, step.id) } ?? step.name, look: Self.look(step.state),
          agentId: step.agentId, startedAt: step.startedAt, endedAt: step.endedAt)
      }
      let front = steps.first { $0.look != .done && $0.look != .todo }
      var documents: [OverviewOutput] = []
      for round in view?.rounds ?? [] {
        guard let document = round.document else { continue }
        documents.removeAll { $0.id == document.artifactId }
        documents.append(.artifact(id: document.artifactId, title: document.title))
      }
      return OverviewFacts(
        title: task.title, project: host.projectName(task.projectPath), by: TaskWords.workflow(view, task),
        hostName: hostName, steps: steps, now: Self.taskNow(row, task, view, front), outputs: documents.reversed(),
        since: front?.startedAt ?? task.updatedAt, waitsOn: Self.taskWaitsOn(row, task, view))
    case .session(let summary):
      let read = outputs(row)
      let steps = Self.planSteps(read, summary, row.state)
      let front = steps?.first { $0.look != .done && $0.look != .todo }
      let prs: [OverviewOutput] =
        summary.prs.map { $0.map { .pullRequest(url: $0.url, number: $0.number, state: $0.state) } }
        ?? summary.pr.map { [.pullRequest(url: $0.url, number: $0.number, state: $0.state)] } ?? []
      let artifacts = (read?.artifacts ?? []).map { OverviewOutput.artifact(id: $0.id, title: $0.title) }
      let now: String =
        switch row.state {
        case .you: String(localized: "\(row.node.requests) requests are waiting for your answer")
        case .stopped: String(localized: "The last turn failed")
        case .running: front?.name ?? String(localized: "Working")
        case .ready: Self.replyLine(read?.reply) ?? String(localized: "Finished")
        }
      return OverviewFacts(
        title: summary.shownTitle,
        project: summary.scratch ? String(localized: "No project") : host.projectName(summary.projectPath),
        by: host.agentName(summary.agentId), hostName: hostName, steps: steps, now: now, outputs: prs + artifacts,
        since: read?.turnStartedAt ?? summary.turnStartedAt ?? summary.updatedAt, read: read)
    }
  }

  private static func look(_ state: StepState) -> StepLook {
    switch state {
    case .done: .done
    case .running: .running
    case .needsYou: .you
    case .error: .error
    case .waiting: .waiting
    case .notReached, .unknown: .todo
    }
  }

  /// What a task is at, in the words its row on Home uses.
  private static func taskNow(_ row: OverviewRow, _ task: TaskSummary, _ view: TaskView?, _ front: OverviewStep?)
    -> String
  {
    guard task.status == .running else { return TaskWords.ended(task.status) }
    let name = { (id: String) in
      view.map { TaskWords.step($0, id) } ?? task.steps.first { $0.id == id }?.name ?? id
    }
    if row.state == .you {
      switch view?.needs.last {
      case .review(let id, _): return String(localized: "\(name(id)) is waiting for your review")
      case .person(let id, _): return String(localized: "Your turn: \(name(id))")
      case .blocked(let id, _): return String(localized: "\(name(id)) can't start")
      case .endMerge: return String(localized: "The task's branch didn't merge at the end")
      case .asking: return String(localized: "\(row.node.requests) requests are waiting for your answer")
      default: return String(localized: "Waiting for you")
      }
    }
    if row.state == .stopped {
      if case .stuck(let id, _, _, _) = view?.needs.last { return String(localized: "\(name(id)) is stuck") }
      return front.map { String(localized: "\($0.name) is stuck") } ?? String(localized: "The last turn failed")
    }
    return front?.name ?? String(localized: "Working")
  }

  /// The step a waiting task is at and what it needs, for a line too short for `taskNow`.
  private static func taskWaitsOn(_ row: OverviewRow, _ task: TaskSummary, _ view: TaskView?) -> String? {
    guard row.state == .you, let view else { return nil }
    switch view.needs.last {
    case .review(let id, _): return String(localized: "\(TaskWords.step(view, id)) · your review")
    case .person(let id, _): return String(localized: "\(TaskWords.step(view, id)) · your turn")
    default: return nil
    }
  }

  /// A session's latest plan as steps, the item in progress in the session's state; before its
  /// outputs are read, the summary's count of the plan with the step in progress named.
  private static func planSteps(_ read: SessionOutputs?, _ summary: SessionSummary, _ state: OverviewState)
    -> [OverviewStep]?
  {
    let front: StepLook =
      switch state {
      case .you: .you
      case .running: .running
      case .stopped: .error
      case .ready: .waiting
      }
    if let plan = read?.plan, !plan.isEmpty {
      return plan.enumerated().map { index, item in
        OverviewStep(
          id: String(index), name: item.content,
          look: item.status == .completed ? .done : item.status == .inProgress ? front : .todo)
      }
    }
    guard read?.plan == nil, let plan = summary.plan, plan.total > 0 else { return nil }
    return (0..<plan.total).map { index in
      if index < plan.done { return OverviewStep(id: String(index), name: "", look: .done) }
      if let current = plan.current, current.index == index {
        return OverviewStep(id: String(index), name: current.text, look: front)
      }
      return OverviewStep(id: String(index), name: "", look: .todo)
    }
  }

  /// The first line of a reply without its Markdown marks.
  static func replyLine(_ reply: String?) -> String? {
    reply?.split(separator: "\n").lazy.map { line in
      line.replacing(/^[#>\-*\s]+/, with: "").replacing(/[*_`]/, with: "").trimmingCharacters(in: .whitespaces)
    }
    .first { !$0.isEmpty }
  }
}

/// How the Overview was last looked at on this iPhone.
enum OverviewPrefs {
  static var layout: OverviewLayout {
    get { UserDefaults.standard.string(forKey: "overview.view").flatMap(OverviewLayout.init) ?? .flow }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "overview.view") }
  }

  static var grouping: OverviewGrouping {
    get { UserDefaults.standard.string(forKey: "overview.groupBy").flatMap(OverviewGrouping.init) ?? .state }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "overview.groupBy") }
  }
}

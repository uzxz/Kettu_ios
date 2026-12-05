import KettuKit
import SwiftUI

/// A request waiting in a session: a tool's permission, a question or a plan to approve, an
/// agent's first use of a mobile device, a change to Kettu's settings, or a use of a terminal or
/// tab the user opened.
enum PendingAsk {
  case tool(ToolEntry)
  case device(DeviceAccessEntry)
  case settings(SettingsChangeEntry)
  case routineChange(RoutineChangeEntry)
  case surface(SurfaceAccessEntry)
  case genui(GenUiEntry)

  /// The request in a thread's entries that waits, the latest first.
  static func latest(in entries: [ThreadEntry]) -> PendingAsk? {
    for entry in entries.reversed() {
      switch entry {
      case .tool(let tool) where tool.permission != nil && tool.permissionResult == nil: return .tool(tool)
      case .deviceAccess(let access) where access.decision == nil: return .device(access)
      case .settingsChange(let change) where change.asked && change.outcome == nil: return .settings(change)
      case .routineChange(let change) where change.outcome == nil: return .routineChange(change)
      case .surfaceAccess(let access) where access.decision == nil: return .surface(access)
      case .genui(let card) where card.status == .waiting: return .genui(card)
      default: continue
      }
    }
    return nil
  }
}

/// A session whose request Home shows, with what changes when the request may have.
struct AskSource {
  let host: HostModel
  let sessionId: String
  let changedAt: Double
}

/// The requests waiting on Home, read for each waiting session, since the session list says only
/// how many there are.
@Perceptible
final class PendingAsks {
  private var asks: [SessionRef: OpenRequest] = [:]
  /// When each session's request began to wait, and its workflow suggestion, from hosts that say.
  private var times: [SessionRef: Double] = [:]
  private var suggestions: [SessionRef: KettuKit.WorkflowSuggestion] = [:]
  /// What each waiting session was last read at, so only the sessions that changed since are read
  /// again, coming back to Home too.
  @PerceptionIgnored private var readKeys: [SessionRef: String] = [:]
  /// How many sessions' requests are read at once.
  private static let parallelReads = 4
  /// What a card hid as it was answered, until the requests are read again, to put back if the
  /// answer fails.
  @PerceptionIgnored private var hidden: [SessionRef: (ask: OpenRequest?, suggestion: KettuKit.WorkflowSuggestion?)] =
    [:]
  /// Why the last answer on a session's card failed, with the request it was for.
  private var failures: [SessionRef: (requestId: String, words: String)] = [:]

  /// What is picked and written so far for the questions and plans on the card.
  @PerceptionIgnored let drafts = RequestDrafts()

  /// The request a session's dock would show, the oldest still open, while its host is online.
  func ask(_ host: HostModel, _ sessionId: String) -> OpenRequest? {
    guard host.state.isConnected else { return nil }
    return asks[SessionRef(hostId: host.id, sessionId: sessionId)]
  }

  /// When the session's open request began to wait, from hosts that say.
  func askedAt(_ host: HostModel, _ sessionId: String) -> Double? {
    times[SessionRef(hostId: host.id, sessionId: sessionId)]
  }

  /// A workflow suggestion that waits in the session, from hosts that list them.
  func suggestion(_ host: HostModel, _ sessionId: String) -> KettuKit.WorkflowSuggestion? {
    guard host.state.isConnected else { return nil }
    return suggestions[SessionRef(hostId: host.id, sessionId: sessionId)]
  }

  /// Changes whenever a waiting session or its host does, so the requests are read again.
  func key(_ sources: [AskSource]) -> String {
    sources.map { "\($0.host.id)/\($0.sessionId)/\(Self.key($0))" }.joined(separator: ",")
  }

  private static func key(_ source: AskSource) -> String {
    "\(source.changedAt)/\(source.host.state.isConnected)"
  }

  /// Reads the requests of the sessions that changed since they were last read, a few at a time,
  /// and lets go of those of sessions that no longer wait.
  func refresh(_ sources: [AskSource]) async {
    let waiting = Set(sources.map(Self.ref))
    for ref in readKeys.keys where !waiting.contains(ref) { set(ref, nil, key: nil) }
    var seen: Set<SessionRef> = []
    var pending: [(ref: SessionRef, key: String, host: HostModel, connected: Bool)] = []
    for source in sources {
      let ref = Self.ref(source)
      let key = Self.key(source)
      guard seen.insert(ref).inserted, readKeys[ref] != key else { continue }
      pending.append((ref: ref, key: key, host: source.host, connected: source.host.state.isConnected))
    }
    var changed = pending.makeIterator()
    await withTaskGroup(of: (ref: SessionRef, key: String, read: Waiting?).self) { group in
      func readNext() {
        guard !Task.isCancelled, let item = changed.next() else { return }
        guard item.connected else { return group.addTask { (item.ref, item.key, nil) } }
        group.addTask { (item.ref, item.key, await Self.waiting(item.host, item.ref.sessionId)) }
      }
      for _ in 0..<Self.parallelReads { readNext() }
      for await done in group {
        // A read given up as Home went or its sessions changed is not taken for nothing waiting.
        if done.read != nil || !Task.isCancelled { set(done.ref, done.read, key: done.key) }
        readNext()
      }
    }
  }

  private static func ref(_ source: AskSource) -> SessionRef {
    SessionRef(hostId: source.host.id, sessionId: source.sessionId)
  }

  /// What a session's requests read as, read at `key`; nil when it no longer waits or could not be
  /// read.
  private func set(_ ref: SessionRef, _ read: Waiting?, key: String?) {
    let ask = read.flatMap { OpenRequest.waiting(in: $0.entries).first(where: { !$0.calm }) }
    if asks[ref] != ask { asks[ref] = ask }
    if times[ref] != read?.askedAt { times[ref] = read?.askedAt }
    if suggestions[ref] != read?.suggestion { suggestions[ref] = read?.suggestion }
    readKeys[ref] = key
    hidden[ref] = nil
  }

  /// Hides the request at once; the session's next summary says what is still waiting.
  func answered(_ host: HostModel, _ sessionId: String) {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    hidden[ref] = (asks[ref], suggestions[ref])
    failures[ref] = nil
    asks[ref] = nil
    suggestions[ref] = nil
  }

  /// The answer did not go: the request it hid comes back at once, with why on its card.
  func answerFailed(_ host: HostModel, _ sessionId: String, _ words: String?) {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    // Requests read again meanwhile say what waits better than what was hidden.
    if let kept = hidden.removeValue(forKey: ref), asks[ref] == nil, suggestions[ref] == nil {
      asks[ref] = kept.ask
      suggestions[ref] = kept.suggestion
    }
    if let words, let id = asks[ref]?.id { failures[ref] = (id, words) }
  }

  /// Why answering the request the session's card shows failed, until it is answered again.
  func failure(_ host: HostModel, _ sessionId: String) -> String? {
    let ref = SessionRef(hostId: host.id, sessionId: sessionId)
    guard let failure = failures[ref], failure.requestId == ask(host, sessionId)?.id else { return nil }
    return failure.words
  }

  /// Answers a session's request on a card: it hides at once and comes back, with why, if the
  /// answer fails.
  func answerer(_ host: HostModel, _ sessionId: String, sent: @escaping @MainActor () -> Void = {}) -> RequestAnswerer {
    RequestAnswerer(
      host: host, sessionId: sessionId,
      failed: { [weak self] in self?.answerFailed(host, sessionId, $0) },
      sent: { [weak self] in
        self?.answered(host, sessionId)
        sent()
      })
  }

  private typealias Waiting = (entries: [ThreadEntry], askedAt: Double?, suggestion: KettuKit.WorkflowSuggestion?)

  /// The session's entries that wait for an answer, when the latest of them began to wait and a
  /// waiting workflow suggestion; or its latest page on a host without a call for them.
  private static func waiting(_ host: HostModel, _ sessionId: String) async -> Waiting? {
    if host.reportsRunState {
      guard let read = try? await host.client.requests(sessionId) else { return nil }
      let entries: [ThreadEntry] = read.entries.map { ThreadEntry(json: $0) }
      let waiting: KettuKit.WorkflowSuggestion? = read.suggestions?.last
      var times: [Double] = entries.compactMap { entry in read.askedAt?[entry.id] }
      if let waiting { times.append(waiting.createdAt) }
      return (entries, times.max(), waiting)
    }
    guard let snapshot = try? await host.client.snapshot(sessionId),
      let thread = try? await ThreadState.reading(snapshot)
    else { return nil }
    return (thread.entries, nil, nil)
  }
}

/// The whole of the tasks Home shows more than a summary of: what one in Needs you waits for, and
/// the rounds of one whose steps hang open. Read again whenever the task's summary changes.
@Perceptible
final class TaskViews {
  private var views: [TaskRef: TaskView] = [:]

  func view(_ host: HostModel, _ taskId: String) -> TaskView? {
    views[TaskRef(hostId: host.id, taskId: taskId)]
  }

  func key(_ nodes: [HomeNode]) -> String {
    nodes.compactMap { node in
      node.task.map { "\(node.host.id)/\($0.id)/\($0.updatedAt)/\(node.host.state.isConnected)" }
    }
    .joined(separator: ",")
  }

  func refresh(_ nodes: [HomeNode]) async {
    var found: [TaskRef: TaskView] = [:]
    for node in nodes {
      guard let task = node.task else { continue }
      let ref = TaskRef(hostId: node.host.id, taskId: task.id)
      if node.host.state.isConnected, let view = try? await node.host.client.task(task.id) {
        found[ref] = view
      } else if let kept = views[ref] {
        found[ref] = kept
      }
    }
    views = found
  }
}

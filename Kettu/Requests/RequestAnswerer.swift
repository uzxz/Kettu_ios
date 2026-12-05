import KettuKit
import SwiftUI

/// Sends the answers to one session's requests, wherever they are answered: the session's dock or
/// a card on Home. An answer that allows waits for Face ID first when the user asked for it; one
/// another device gave first needs no word, since the entry's update shows it.
struct RequestAnswerer {
  let host: HostModel
  let sessionId: String
  /// Says what went wrong, in `FailureWords`, where the answer was given: on Home's card or the
  /// session's page; nil for a failure that needs no word.
  var failed: @MainActor (String?) -> Void
  /// Right after an answer is sent, so a card can hide the request at once.
  var sent: @MainActor () -> Void = {}

  init(
    host: HostModel, sessionId: String, failed: (@MainActor (String?) -> Void)? = nil,
    sent: @escaping @MainActor () -> Void = {}
  ) {
    self.host = host
    self.sessionId = sessionId
    self.failed = failed ?? { [host] in host.actionError = $0 }
    self.sent = sent
  }

  private func send(allows: Bool, _ call: @escaping (HostClient, String) async throws -> Void) {
    Task { @MainActor in
      if allows, !(await AppLock.mayAllow()) { return }
      sent()
      do {
        try await call(host.client, sessionId)
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
      } catch {
        failed(host.words(for: error))
      }
    }
  }

  func permission(_ requestId: String, _ option: PendingPermission.Option, note: String? = nil) {
    send(allows: option.kind.allows) {
      try await $0.respondToPermission($1, requestId: requestId, optionId: option.id, note: note)
    }
  }

  func questions(_ requestId: String, _ answers: [QuestionAnswer]) {
    send(allows: false) { try await $0.respondToQuestions($1, requestId: requestId, answers: answers) }
  }

  func settings(_ entryId: String, _ decision: SettingsChangeEntry.Decision) {
    send(allows: decision == .change) {
      try await $0.answerSettingsChange($1, entryId: entryId, decision: decision)
    }
  }

  func surface(_ entryId: String, _ choice: SurfaceAccessEntry.Choice) {
    send(allows: choice == .allow) { try await $0.answerSurfaceAccess($1, entryId: entryId, choice: choice) }
  }

  func device(_ entryId: String, _ choice: DeviceAccessEntry.Choice) {
    send(allows: choice != .deny) { try await $0.answerDeviceAccess($1, entryId: entryId, choice: choice) }
  }

  func projectMcp(_ entryId: String, _ choice: ProjectMcpEntry.Choice) {
    send(allows: choice != .skip) { try await $0.answerProjectMcp($1, entryId: entryId, choice: choice) }
  }

  func mcpChange(_ entryId: String, _ decision: McpChangeEntry.Decision) {
    send(allows: decision == .confirm) { try await $0.answerMcpChange($1, entryId: entryId, decision: decision) }
  }

  func botChange(_ entryId: String, decision: BotChangeEntry.Decision, keepSessions: Bool? = nil) {
    send(allows: decision == .confirm) {
      try await $0.answerBotChange($1, entryId: entryId, decision: decision, keepSessions: keepSessions)
    }
  }

  func routineChange(_ entryId: String, decision: RoutineChangeEntry.Decision) {
    send(allows: decision == .confirm) {
      try await $0.answerRoutineChange($1, entryId: entryId, decision: decision)
    }
  }

  func projectHooks(_ entryId: String, _ choice: ProjectHooksEntry.Choice) {
    send(allows: choice != .skip) { try await $0.answerProjectHooks($1, entryId: entryId, choice: choice) }
  }

  func memory(_ entryId: String, remember: Bool) {
    send(allows: false) { try await $0.answerMemory($1, entryId: entryId, remember: remember) }
  }

  func control(_ entryId: String, _ outcome: ControlAskEntry.Answer) {
    send(allows: false) { try await $0.answerControlAsk($1, entryId: entryId, outcome: outcome) }
  }

  func app(_ entryId: String, _ choice: HostRequestEntry.AppChoice) {
    send(allows: choice != .deny) { try await $0.answerComputerApp($1, entryId: entryId, choice: choice) }
  }

  func site(_ entryId: String, _ choice: HostRequestEntry.SiteChoice) {
    send(allows: choice != .deny) { try await $0.answerBrowserOrigin($1, entryId: entryId, choice: choice) }
  }

  func declineSetup(_ entryId: String) {
    send(allows: false) { try await $0.declineComputerSetup($1, entryId: entryId) }
  }
}

/// 提问草稿的可观察包装器：底层状态统一复用 `KettuKit.QuestionDraftState`，
/// 确保会话流卡片、首页待处理卡片与单元测试遵循完全一致的作答逻辑。
@Perceptible
final class QuestionDraft {
  private var state: QuestionDraftState
  /// 供首页卡片或兜底 dock 切换到纯输入框模式时使用。
  var writing = false

  init(questions: [PendingQuestion]) {
    self.state = QuestionDraftState(questions: questions)
  }

  var questions: [PendingQuestion] { state.questions }

  var index: Int {
    get { state.index }
    set { state.go(to: newValue) }
  }

  var choices: [Int: Set<Int>] {
    get { state.choices }
    set { state.choices = newValue }
  }

  var texts: [Int: String] {
    get { state.texts }
    set { state.texts = newValue }
  }

  var current: Int { state.current }
  var isLast: Bool { state.isLast }
  var canGoBack: Bool { state.canGoBack }
  var currentQuestion: PendingQuestion? { state.currentQuestion }
  var givenCount: Int { state.givenCount }
  var anyGiven: Bool { state.anyGiven }
  var answers: [QuestionAnswer] { state.answers }

  func given(_ question: Int) -> Bool { state.given(question) }
  func go(to step: Int) { state.go(to: step) }
  func toggle(_ offset: Int, at question: Int? = nil) { state.toggle(offset, at: question) }
  func setText(_ text: String, at question: Int? = nil) { state.setText(text, at: question) }
  func skip(_ question: Int? = nil) { state.skip(question) }

  /// 返回某道题当前已选/已填的摘要文案。
  func answerText(_ question: Int) -> String? {
    state.answerText(question, answeredLabel: String(localized: "Answered"))
  }

  /// 多题步骤条的短标题：优先使用题目的 `header`，为空时回退到题号。
  func stepTitle(at step: Int) -> String {
    guard questions.indices.contains(step) else { return "" }
    return QuestionDraftState.stepTitle(for: questions[step], fallback: String(localized: "Question \(step + 1)"))
  }

  /// 单题卡片中与题干不同的辅助分组标题。
  func headerNote(at step: Int) -> String? {
    guard questions.indices.contains(step) else { return nil }
    return QuestionDraftState.headerNote(for: questions[step])
  }

  /// 拆分 `"选项名 (Recommended)"` 的文本与推荐标记。
  static func split(_ label: String) -> (String, Bool) {
    let result = QuestionDraftState.splitOptionLabel(label)
    return (result.label, result.recommended)
  }
}

/// The drafts of the asks open on a screen, one per request, so the thread's card and the dock
/// share them and paging away keeps what was picked.
@Perceptible
final class RequestDrafts {
  @PerceptionIgnored private var questions: [String: QuestionDraft] = [:]
  /// What Keep planning… says should change, per plan.
  var planNotes: [String: String] = [:]
  /// The mode a plan starts building in, per plan.
  var planModes: [String: String] = [:]

  func questions(_ tool: ToolEntry) -> QuestionDraft {
    if let draft = questions[tool.id] { return draft }
    let draft = QuestionDraft(questions: tool.permission?.questions ?? [])
    questions[tool.id] = draft
    return draft
  }

  func existing(_ toolId: String) -> QuestionDraft? { questions[toolId] }

  /// The modes a plan can start building in. Full access is never offered from a plan.
  static func buildModes(_ tool: ToolEntry) -> [PendingPermission.Option] {
    (tool.permission?.options ?? []).filter { option in
      let words = "\(option.id) \(option.name)".lowercased()
      return option.note != true && !words.contains("bypass") && !words.contains("full access")
    }
  }

  /// The mode a plan starts building in: the one picked, else the agent's preferred one.
  func planMode(_ tool: ToolEntry) -> PendingPermission.Option? {
    let modes = Self.buildModes(tool)
    return modes.first { $0.id == planModes[tool.id] } ?? modes.first { $0.preferred == true } ?? modes.first
  }
}

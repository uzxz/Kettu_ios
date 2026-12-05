import KettuKit
import SwiftUI

/// One answer to a waiting request, as the session's dock and Home's card both offer it.
struct RequestAnswer: Identifiable {
  /// `main` is the primary answer, `decline` the one that says no, `more` sits beside the decline
  /// in the dock, and `extra` is an agent's option of another kind, on a row of its own there.
  enum Role { case main, decline, more, extra }

  let id: String
  let title: Text
  let icon: ImageResource
  let role: Role
  /// The icon's color on an answer that is not the main one.
  var tint: Color?
  let action: () -> Void
}

extension OpenRequest {
  /// The answers given in place, in the dock's order; none for the requests answered in a dock or
  /// card of their own (questions, plans, MCP forms, publishes and reports).
  func answers(_ answerer: RequestAnswerer) -> [RequestAnswer] {
    func main(
      _ id: String, _ title: Text, icon: ImageResource = .check, _ action: @escaping () -> Void
    ) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: icon, role: .main, action: action)
    }
    func decline(_ id: String, _ title: Text, _ action: @escaping () -> Void) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: .close, role: .decline, tint: Palette.dangerStrong, action: action)
    }
    func alwaysAnswer(_ id: String, _ title: Text, _ action: @escaping () -> Void) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: .checkDouble, role: .more, tint: Palette.ok, action: action)
    }
    switch self {
    case .permission(let tool):
      let options = tool.permission?.options ?? []
      let requestId = tool.permission?.requestId ?? ""
      let deny = options.first { $0.kind == .rejectOnce } ?? options.first { !$0.kind.allows }
      let once = options.first { $0.kind == .allowOnce }
      let always = options.first { $0.kind == .allowAlways }
      let shown = Set([deny?.id, once?.id, always?.id].compactMap(\.self))
      var out: [RequestAnswer] = []
      if let first = once ?? always {
        out.append(
          main(first.id, first == once ? Text("Allow once") : Text("Always allow")) {
            answerer.permission(requestId, first)
          })
      }
      if let deny { out.append(decline(deny.id, Text("Deny")) { answerer.permission(requestId, deny) }) }
      if let always, once != nil {
        out.append(alwaysAnswer(always.id, Text("Always allow")) { answerer.permission(requestId, always) })
      }
      for option in options where !shown.contains(option.id) {
        out.append(
          RequestAnswer(
            id: option.id, title: Text(verbatim: option.name), icon: option.kind.allows ? .check : .close,
            role: .extra, tint: Palette.ink3
          ) { answerer.permission(requestId, option) })
      }
      return out
    case .settings(let e):
      return [
        main("change", Text("Change")) { answerer.settings(e.id, .change) },
        decline("keep", Text("Don't change")) { answerer.settings(e.id, .keep) },
      ]
    case .surface(let e):
      return [
        main("allow", Text("Allow for this session")) { answerer.surface(e.id, .allow) },
        decline("deny", Text("Don't allow")) { answerer.surface(e.id, .deny) },
      ]
    case .device(let e):
      return [
        main("session", Text(DeviceAccessEntry.Choice.session.title)) { answerer.device(e.id, .session) },
        decline("deny", Text("Don't allow")) { answerer.device(e.id, .deny) },
        alwaysAnswer("always", Text("Always allow")) { answerer.device(e.id, .always) },
      ]
    case .projectMcp(let e):
      return [
        main("use", Text("Use")) { answerer.projectMcp(e.id, .use) },
        decline("skip", Text("Don’t use")) { answerer.projectMcp(e.id, .skip) },
        alwaysAnswer("all", Text("Use all")) { answerer.projectMcp(e.id, .all) },
      ]
    case .mcpChange(let e):
      let act: Text = e.action == .add ? Text("Add") : e.turnsOn ? Text("Turn on") : Text("Turn off")
      return [
        main("confirm", act) { answerer.mcpChange(e.id, .confirm) },
        decline("decline", Text("Don’t")) { answerer.mcpChange(e.id, .decline) },
      ]
    case .botChange(let e):
      let act: Text =
        switch e.action {
        case .create: Text("Create")
        case .update: Text("Update")
        case .delete: Text("Delete")
        case .roleEdit: Text("Save role")
        }
      return [
        main("confirm", act) { answerer.botChange(e.id, decision: .confirm, keepSessions: e.bot.keepSessions) },
        decline("decline", Text("Don’t")) { answerer.botChange(e.id, decision: .decline) },
      ]
    case .routineChange(let e):
      let confirm: (title: Text, icon: ImageResource) =
        switch e.action {
        case .create: (Text("Create"), .check)
        case .update: (Text("Change"), .check)
        case .delete: (Text("Delete"), .trash)
        case .run: (Text("Run"), .play)
        }
      return [
        main("confirm", confirm.title, icon: confirm.icon) { answerer.routineChange(e.id, decision: .confirm) },
        decline("decline", Text("Don’t")) { answerer.routineChange(e.id, decision: .decline) },
      ]
    case .projectHooks(let e):
      return [
        main("use", Text("Run")) { answerer.projectHooks(e.id, .use) },
        decline("skip", Text("Don't run")) { answerer.projectHooks(e.id, .skip) },
        alwaysAnswer("all", Text("Always run")) { answerer.projectHooks(e.id, .all) },
      ]
    case .memory(let e):
      return [
        main("remember", Text(e.action.allow)) { answerer.memory(e.id, remember: true) },
        decline("forget", Text(e.action.deny)) { answerer.memory(e.id, remember: false) },
      ]
    case .control(let e):
      return [
        main("done", Text("Done")) { answerer.control(e.id, .done) },
        RequestAnswer(id: "skip", title: Text("Skip"), icon: .skip, role: .decline, tint: Palette.ink3) {
          answerer.control(e.id, .skipped)
        },
      ]
    case .hostRequest(let e):
      switch e.subject {
      case .site:
        return [
          main("session", Text("Allow for this session")) { answerer.site(e.id, .session) },
          decline("deny", Text("Don't allow")) { answerer.site(e.id, .deny) },
          alwaysAnswer("project", Text("Always allow")) { answerer.site(e.id, .project) },
        ]
      case .app:
        return [
          main("session", Text("Allow for this session")) { answerer.app(e.id, .session) },
          decline("deny", Text("Don't allow")) { answerer.app(e.id, .deny) },
          alwaysAnswer("always", Text("Always allow")) { answerer.app(e.id, .always) },
        ]
      case .computerSetup:
        // The setup is done only at that computer, so a device can only put it off.
        return [
          RequestAnswer(id: "decline", title: Text("Not now"), icon: .close, role: .decline, tint: Palette.ink3) {
            answerer.declineSetup(e.id)
          }
        ]
      }
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui:
      return []
    }
  }

  /// The request's mark: the tool's kind, the surface it asks for, or what it is.
  var icon: ImageResource {
    switch self {
    case .permission(let tool): tool.kindIcon
    case .settings: .settings
    case .surface(let e): e.surface == .terminal ? .terminal : .browser
    case .device: .phone
    case .projectMcp(let e): e.whole ? .folder : .mcp
    case .mcpChange: .mcp
    case .botChange: .bot
    case .routineChange: .routines
    case .projectHooks: .terminal
    case .memory: .brain
    case .control(let e):
      switch e.surface {
      case .browser: .browser
      case .device: .phone
      case .terminal: .terminal
      case .computer: .laptop
      }
    case .hostRequest(let e):
      switch e.subject {
      case .site: .globe
      case .app: .browser
      case .computerSetup: .laptop
      }
    case .questions: .chatQuestion
    case .plan: .plan
    case .mcpAsk: .mcp
    case .publish: .marketplace
    case .report: .bug
    case .suggestion: .flow
    case .genui: .sliders
    }
  }

  /// What is asked, short enough for one line: the dock's head, and a folded request on Home.
  /// `mono` is the size of a command or a path within it.
  func headline(computer: String, folder: String?, mono size: CGFloat) -> Text {
    func mono(_ text: String) -> Text {
      Text(verbatim: text).font(Typography.mono(size, relativeTo: .subheadline)).foregroundColor(Palette.ink)
    }
    func bold(_ text: String) -> Text {
      Text(verbatim: text).fontWeight(.semibold).foregroundColor(Palette.ink)
    }
    switch self {
    case .permission(let tool):
      let subject = mono(PermissionSubject.of(tool, folder: folder))
      // Without a path or a command, the step's own title says it all.
      if tool.toolKind != .execute ? tool.locations.isEmpty : tool.rawInput == nil {
        return Text(verbatim: tool.title)
      }
      switch tool.toolKind {
      case .execute: return Text("Run \(subject)")
      case .edit: return Text("Edit \(subject)")
      case .delete: return Text("Delete \(subject)")
      case .move: return Text("Move \(subject)")
      case .read: return Text("Read file \(subject)")
      case .fetch: return Text("Fetch \(subject)")
      default: return Text("\(Text(tool.permissionTitle)) \(subject)")
      }
    case .settings(let e):
      return Text("Change \(bold(String(localized: "\(e.items.count) settings"))) on \(computer)")
    case .surface(let e):
      return e.surface == .terminal
        ? Text("Use your terminal \(mono(e.targetName))") : Text("Use your tab \(bold(e.targetName))")
    case .device(let e):
      return Text("Use \(bold(e.deviceName))")
    case .projectMcp(let e):
      if e.whole { return bold(String(localized: "This project’s own settings")) }
      return Text("Start \(bold(String(localized: "\(e.servers.count) MCP servers")))")
    case .mcpChange(let e):
      if let server = e.server { return Text("Add \(bold(server.name)) on \(computer)") }
      let titles = Set(e.items.map(\.title))
      let what = titles.count == 1 ? titles.first ?? "" : String(localized: "\(e.items.count) MCP server switches")
      return e.turnsOn ? Text("Turn on \(bold(what))") : Text("Turn off \(bold(what))")
    case .botChange(let e):
      switch e.action {
      case .create: return Text("Create Bot \(bold(e.bot.name))")
      case .update: return Text("Update Bot \(bold(e.bot.name))")
      case .delete: return Text("Delete Bot \(bold(e.bot.name))")
      case .roleEdit: return Text("Update role for \(bold(e.bot.name))")
      }
    case .routineChange(let e):
      switch e.action {
      case .create: return Text("Create routine \(bold(e.routine.name))")
      case .update: return Text("Change routine \(bold(e.routine.name))")
      case .delete: return Text("Delete routine \(bold(e.routine.name))")
      case .run: return Text("Run routine \(bold(e.routine.name))")
      }
    case .projectHooks(let e):
      return Text("Run \(bold(String(localized: "\(e.hooks.count) project hooks")))")
    case .memory(let e):
      let title = e.draft?.title ?? e.title
      switch e.action {
      case .remember: return Text("Remember \(bold("\u{201C}\(title)\u{201D}")) everywhere")
      case .update: return Text("Change \(bold("\u{201C}\(title)\u{201D}")) everywhere")
      case .forget: return Text("Forget \(bold("\u{201C}\(title)\u{201D}")) everywhere")
      }
    case .control(let e):
      let target = e.target.map { " · \($0)" } ?? ""
      switch e.step {
      case .signIn: return Text("Sign in\(target)")
      case .code: return Text("Enter a code\(target)")
      case .check: return Text("Pass a check\(target)")
      case .other: return Text("Do a step\(target)")
      }
    case .hostRequest(let e):
      switch e.subject {
      case .site(let origin): return Text("Open \(mono(origin))")
      case .app(let name): return Text("Use \(bold(name)) on \(computer)")
      case .computerSetup: return Text("Set up computer use on \(computer)")
      }
    case .questions(let tool):
      return Text(verbatim: tool.permission?.questions?.first?.question ?? tool.question ?? tool.title)
    case .plan(let tool):
      let steps = PlanSteps.of(tool.permission?.plan?.markdown ?? "").count
      return steps > 0 ? Text("\(Text("Plan ready")) · \(Text("\(steps) steps"))") : Text("Plan ready")
    case .mcpAsk(let tool):
      switch tool.permission?.elicitation {
      case .form(let server, _, _), .url(let server, _, _):
        return Text("\(Text(verbatim: server).fontWeight(.semibold).foregroundStyle(Palette.ink)) asks for input")
      default: return Text(verbatim: tool.title)
      }
    case .publish(let e):
      return e.action == .unlist
        ? Text("Unlist \(bold(e.item.name))") : Text("Publish \(bold(e.item.name))")
    case .report(let e):
      return Text("Send \(Text(verbatim: e.title).fontWeight(.semibold).foregroundStyle(Palette.ink)) to Kettu")
    case .suggestion(let card):
      return bold(SuggestionText.name(card))
    case .genui(let e):
      return bold(e.title)
    }
  }
}

/// A plan's steps as its Markdown lists them: the numbered items, else the bullets, at the top
/// level and without their inline marks.
enum PlanSteps {
  static func of(_ markdown: String) -> [AttributedString] {
    var numbered: [String] = []
    var bullets: [String] = []
    for line in markdown.split(whereSeparator: \.isNewline) {
      let text = String(line)
      if let match = text.firstMatch(of: /^ {0,3}\d{1,3}[.)]\s+(.+)$/) {
        numbered.append(String(match.1))
      } else if let match = text.firstMatch(of: /^ ?[-*+]\s+(?:\[[ xX]\]\s+)?(.+)$/) {
        bullets.append(String(match.1))
      }
    }
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (numbered.isEmpty ? bullets : numbered).map { item in
      (try? AttributedString(markdown: item, options: options)) ?? AttributedString(item)
    }
  }
}

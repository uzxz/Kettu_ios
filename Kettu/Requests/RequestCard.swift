import KettuKit
import SwiftUI

/// A waiting request open on a card (`.nq-body`), as Home's Needs you shows it: a line saying what
/// the agent wants, what is asked in enough detail to decide, and two answers side by side, the
/// main one wider. It gives the dock's answers through the same answerer and drafts, so a request
/// is answered the same way from either.
struct RequestCard: View {
  let request: OpenRequest
  let answerer: RequestAnswerer
  /// The computer the session runs on.
  let computer: String
  /// The session's folder, which files are named within.
  var folder: String?
  let drafts: RequestDrafts
  /// A saved copy shown offline can't answer.
  var connected = true
  /// Why the last answer given here failed.
  var failure: String?
  /// Opens the session, for what is read or answered there: the whole plan, an MCP server's form,
  /// a publish or a problem report.
  let open: () -> Void
  @State private var answered = 0

  var body: some View {
    WithPerceptionTracking {
      VStack(alignment: .leading, spacing: 10) {
        card
        if let failure {
          Banner(tone: .bad, icon: .alert) { Text(verbatim: failure).fixedSize(horizontal: false, vertical: true) }
            .transition(.opacity)
        }
      }
      .animation(.easeOut(duration: 0.2), value: failure)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text("Request"))
    }
  }

  private var card: some View {
    Group {
      switch request {
      case .questions(let tool):
        CardQuestion(tool: tool, draft: drafts.questions(tool), answerer: answerer, answered: $answered)
      case .plan(let tool):
        CardPlan(tool: tool, drafts: drafts, answerer: answerer, open: open, answered: $answered)
      case .mcpAsk, .publish, .report, .suggestion, .genui:
        VStack(alignment: .leading, spacing: 0) {
          RequestLead(icon: request.icon, text: request.headline(computer: computer, folder: folder, mono: 13))
          CardAnswers {
            Button(action: open) {
              Label("Open session", icon: .external)
            }
            .buttonStyle(.card(.primary))
          }
          .padding(.top, 4)
        }
      default:
        VStack(alignment: .leading, spacing: 0) {
          RequestLead(icon: request.icon, text: lead)
          content
          answers.padding(.top, 12)
        }
      }
    }
    .disabled(!connected)
    .kettuSensoryFeedback(.success, trigger: answered)
  }

  /// "Wants to run a command", what is asked after the agent's own words.
  private var lead: Text {
    func wants(_ what: Text) -> Text {
      Text("Wants to \(what.fontWeight(.medium).foregroundStyle(Palette.ink))")
    }
    switch request {
    case .permission(let tool): return wants(Text(tool.wantsWhat))
    case .settings(let e): return wants(Text("change \(e.items.count) settings"))
    case .surface(let e):
      if e.rename != nil { return wants(Text("rename your terminal")) }
      return wants(e.surface == .terminal ? Text("use your terminal") : Text("use your tab"))
    case .device: return wants(Text("use your device"))
    case .projectMcp(let e):
      return e.whole
        ? wants(Text("use this project’s own settings")) : wants(Text("start \(e.servers.count) MCP servers"))
    case .mcpChange(let e):
      return e.action == .add ? wants(Text("add an MCP server")) : wants(Text("change MCP servers"))
    case .botChange(let e):
      switch e.action {
      case .create: return wants(Text("create a Bot"))
      case .update: return wants(Text("update a Bot"))
      case .delete: return wants(Text("delete a Bot"))
      case .roleEdit: return wants(Text("update a Bot role"))
      }
    case .routineChange(let e):
      switch e.action {
      case .create: return wants(Text("create a routine"))
      case .update: return wants(Text("change a routine"))
      case .delete: return wants(Text("delete a routine"))
      case .run: return wants(Text("run a routine now"))
      }
    case .projectHooks(let e): return wants(Text("run \(e.hooks.count) project hooks"))
    case .memory(let e):
      switch e.action {
      case .remember: return wants(Text("save to global memory"))
      case .update: return wants(Text("change global memory"))
      case .forget: return wants(Text("forget from global memory"))
      }
    case .control(let e):
      let step: Text =
        switch e.step {
        case .signIn: Text("sign in")
        case .code: Text("enter a code")
        case .check: Text("pass a check")
        case .other: Text("do a step")
        }
      return Text("Wants you to \(step.fontWeight(.medium).foregroundStyle(Palette.ink))")
    case .hostRequest(let e):
      switch e.subject {
      case .site: return wants(Text("open a new site"))
      case .app: return wants(Text("use an app"))
      case .computerSetup: return wants(Text("set up computer use"))
      }
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui:
      return Text(verbatim: "")
    }
  }

  @ViewBuilder private var content: some View {
    switch request {
    case .permission(let tool):
      if let diff = tool.firstDiff {
        HStack(spacing: 7) {
          Text(verbatim: PermissionSubject.of(tool, folder: folder))
            .font(Typography.mono(13.5, relativeTo: .footnote))
            .tracking(-0.27)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.head)
          let counts = tool.diffCounts
          LineCounts(added: counts.added, removed: counts.removed, size: 13.5)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 7)
        CompactDiff(oldText: diff.old, newText: diff.new, inset: 10)
          .frame(maxHeight: 118, alignment: .top)
          .clipped()
          .background(Palette.card)
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      } else {
        RequestCommand(text: PermissionSubject.of(tool, folder: folder))
      }
      if let reason = tool.description, !reason.isEmpty {
        RequestWhy(text: Text(verbatim: reason))
      }
    case .settings(let e):
      RequestRows {
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.name).foregroundStyle(Palette.ink2).lineLimit(1)
            Spacer(minLength: 6)
            Text(verbatim: item.from.text).strikethrough(color: Palette.faint).foregroundStyle(Palette.faint)
              .lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text(verbatim: item.to.text).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("\(item.name), from \(item.from.text) to \(item.to.text)"))
        }
      }
    case .surface(let e):
      RequestResource(
        icon: e.surface == .terminal ? .terminal : .browser, name: e.targetName, mono: e.surface == .terminal,
        note: Text("Opened by you"))
      RequestWhy(text: e.reason)
    case .device(let e):
      RequestResource(icon: .phone, name: e.deviceName)
    case .projectMcp(let e):
      RequestRows {
        ForEach(Array(e.servers.enumerated()), id: \.offset) { _, server in
          target(server.name, server.target)
        }
        ForEach(Array((e.items ?? []).enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            item.kind.label.foregroundStyle(Palette.ink2).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 6)
            Text(verbatim: item.target).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .lineLimit(1).truncationMode(.middle)
          }
        }
      }
    case .mcpChange(let e):
      RequestRows {
        if let server = e.server {
          target(server.title, server.target)
        }
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.title).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 6)
            McpTargetWords(target: item.target, host: answerer.host).foregroundStyle(Palette.ink3).lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text(item.to ? "On" : "Off").fontWeight(.medium).foregroundStyle(Palette.ink)
          }
        }
      }
    case .botChange(let e):
      RequestResource(icon: .bot, name: "\(e.bot.name) (@\(e.bot.handle))")
      if !e.bot.description.isEmpty {
        RequestWhy(text: Text(verbatim: e.bot.description), lines: 2)
      }
    case .routineChange(let e):
      RequestResource(
        icon: .routines,
        name: e.routine.name,
        note: e.action == .run ? nil : Text(verbatim: RoutineFormat.words(e.routine.schedule, short: true)))
      if e.action == .create, !e.routine.prompt.isEmpty {
        RequestWhy(text: Text(verbatim: e.routine.prompt), lines: 2)
      } else if e.action == .update, let before = e.before, before.prompt != e.routine.prompt, !e.routine.prompt.isEmpty
      {
        RequestWhy(text: Text(verbatim: e.routine.prompt), lines: 2)
      } else if e.action == .delete, let sessions = e.sessions, sessions > 0 {
        RequestWhy(text: Text("Its \(sessions) run sessions are deleted with it."), lines: 2)
      }
    case .projectHooks(let e):
      RequestRows {
        ForEach(Array(e.hooks.enumerated()), id: \.offset) { _, hook in
          target(hook.event, hook.target)
        }
      }
    case .memory(let e):
      RequestResource(icon: .brain, name: e.draft?.title ?? e.title)
      if let body = e.draft?.body, !body.isEmpty {
        RequestWhy(text: Text(verbatim: body), lines: 3)
      }
    case .control(let e):
      if let target = e.target {
        RequestResource(icon: request.icon, name: target)
      }
      if !e.reason.isEmpty {
        RequestWhy(text: Text(verbatim: e.reason))
      }
    case .hostRequest(let e):
      switch e.subject {
      case .site(let origin): RequestResource(icon: .globe, name: origin, mono: true)
      case .app(let name): RequestResource(icon: .browser, name: name, note: Text(verbatim: computer))
      case .computerSetup: RequestWhy(text: Text("It is set up on \(computer) itself."))
      }
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui:
      EmptyView()
    }
  }

  private func target(_ name: String, _ target: String) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: name).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1).layoutPriority(1)
      Spacer(minLength: 6)
      Text(verbatim: target).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        .lineLimit(1).truncationMode(.middle)
    }
  }

  /// The main answer and the one that declines, side by side; the dock's others wait in the session.
  private var answers: some View {
    let all = request.answers(answerer)
    let main = all.first { $0.role == .main }
    let decline = all.first { $0.role == .decline }
    return CardAnswers {
      if let decline { answer(decline, kind: .secondary) }
      if let main { answer(main, kind: .primary) }
    }
  }

  private func answer(_ item: RequestAnswer, kind: KettuButtonStyle.Kind) -> some View {
    Button {
      answered += 1
      item.action()
    } label: {
      Label {
        item.title
      } icon: {
        Image(icon: item.icon).foregroundStyle(item.tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
      }
    }
    .buttonStyle(.card(kind))
    .tint(kind == .primary ? Palette.primaryInk : Palette.ink)
  }
}

/// A request card's first line (`.nq-lead`): the request's mark in the fox orange and what the
/// agent wants, its point in ink.
struct RequestLead: View {
  let icon: ImageResource
  let text: Text

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.attDot)
      text.foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 2)
    .padding(.top, 1)
    .padding(.bottom, 8)
  }
}

/// The command a request would run (`.req-cmd`), as typed, on the code ground.
struct RequestCommand: View {
  let text: String

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    Text(verbatim: text)
      .font(Typography.mono(13.5, relativeTo: .footnote))
      .tracking(-0.27)
      .foregroundStyle(Palette.threadInk)
      .lineSpacing(2)
      .lineLimit(4)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .background(Palette.codeBlock, in: shape)
      .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }
}

/// The agent's reason for a request (`.req-why`), beside a gray bar.
struct RequestWhy: View {
  let text: Text
  var lines = 4

  var body: some View {
    text
      .font(Typography.scaled(14, relativeTo: .footnote))
      .foregroundStyle(Palette.threadMuted)
      .lineSpacing(2)
      .lineLimit(lines)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 10)
      .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
      .padding(.top, 8)
  }
}

/// What a request would use (`.nq-res`): a terminal, a tab or a device, by its name, on the sunk
/// gray.
struct RequestResource: View {
  let icon: ImageResource
  let name: String
  var mono = false
  var note: Text?

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: icon).font(Typography.icon(16)).foregroundStyle(Palette.ink2)
      Text(verbatim: name)
        .font(
          mono
            ? Typography.mono(14, relativeTo: .subheadline) : Typography.scaled(14.5, .medium, relativeTo: .subheadline)
        )
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 6)
      if let note {
        note.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
      }
    }
    .padding(.horizontal, 11)
    .frame(minHeight: 37)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// Rows of what a request changes or starts (`.nq-set`), 40 points each on the sunk gray.
struct RequestRows<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      if #available(iOS 18.0, *) {
        Group(subviews: content) { rows in
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            row
              .frame(minHeight: 40)
              .overlay(alignment: .top) {
                if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
              }
          }
        }
      } else {
        content.frame(minHeight: 40)
      }
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .padding(.horizontal, 12)
    .padding(.vertical, 2)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// A request card's answers (`.nq-acts`): one across, or two side by side with the last, the main
/// one, half again as wide.
struct CardAnswers<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    AnswerRow(spacing: 8) { content }
  }
}

private struct AnswerRow: Layout {
  let spacing: CGFloat

  /// As the kit's flex row does it: each button keeps its 14 point sides, the room left is shared
  /// one to one and a half, and a button whose words would not fit keeps their width.
  private func widths(_ width: CGFloat, _ subviews: Subviews) -> [CGFloat] {
    let count = subviews.count
    let safeWidth = GeometrySafety.nonNegativeFinite(width)
    let safeSpacing = GeometrySafety.nonNegativeFinite(spacing)
    guard count == 2 else {
      let each = max(0, (safeWidth - safeSpacing * CGFloat(max(count - 1, 0))) / CGFloat(max(count, 1)))
      return Array(repeating: each, count: count)
    }
    let sides: CGFloat = 28
    let room = max(0, safeWidth - safeSpacing)
    let share = max(0, room - 2 * sides) / 2.5
    var widths = [min(room, sides + share), max(0, room - min(room, sides + share))]
    if room >= 2 * sides {
      widths = [sides + share, sides + share * 1.5]
    }
    for index in 0..<2 {
      let words = GeometrySafety.nonNegativeFinite(subviews[index].sizeThatFits(.unspecified).width)
      if words > widths[index] {
        widths[index] = min(words, room)
        widths[1 - index] = max(0, room - widths[index])
        break
      }
    }
    return widths
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = GeometrySafety.proposalWidth(proposal.width) ?? 320
    let heights = zip(subviews, widths(width, subviews)).map { view, w in
      GeometrySafety.nonNegativeFinite(view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
    }
    return CGSize(width: width, height: heights.max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let safeSpacing = GeometrySafety.nonNegativeFinite(spacing)
    let safeHeight = GeometrySafety.nonNegativeFinite(bounds.height)
    var x = bounds.minX
    for (view, w) in zip(subviews, widths(bounds.width, subviews)) {
      view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: safeHeight))
      x += w + safeSpacing
    }
  }
}

/// An ask's question on a card: the question, its choices, and Something else… or Skip beside
/// Send answer, Next on all but the last of several.
private struct CardQuestion: View {
  let tool: ToolEntry
  @Perception.Bindable var draft: QuestionDraft
  let answerer: RequestAnswerer
  @Binding var answered: Int
  @FocusState private var focused: Bool
  @State private var picked = 0

  private var question: PendingQuestion? {
    draft.questions.indices.contains(draft.current) ? draft.questions[draft.current] : nil
  }

  var body: some View {
    WithPerceptionTracking {
      VStack(alignment: .leading, spacing: 0) {
        if draft.questions.count > 1 {
          AdaptiveHeaderRow(spacing: 8, stackedSpacing: 4) {
            RequestLead(icon: .chatQuestion, text: Text("Question \(draft.current + 1) of \(draft.questions.count)"))
          } trailing: {
            StepDots(count: draft.questions.count, current: draft.current) { draft.given($0) }
              .padding(.bottom, 8)
          }
        }
        if let question {
          Text(verbatim: question.question)
            .font(Typography.scaled(16, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineSpacing(3)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.bottom, 10)
          if draft.writing || question.secret {
            AnswerField(draft: draft, secret: question.secret, focused: $focused).onAppear { focused = true }
          } else {
            options(question)
          }
          CardAnswers {
            other(question)
            Button {
              if draft.isLast { submit() } else { go(draft.current + 1) }
            } label: {
              if !draft.isLast {
                Text("Next")
              } else if draft.questions.count == 1 {
                Text("Send answer")
              } else {
                Text("Submit \(draft.givenCount) answers")
              }
            }
            .buttonStyle(.card(.primary))
            .disabled(draft.isLast && draft.givenCount == 0)
          }
          .padding(.top, 12)
        }
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      .kettuSensoryFeedback(.selection, trigger: picked)
      .kettuOnChange(of: draft.writing) { _, writing in focused = writing }
    }
  }

  /// Something else… opens the field, Options goes back to the choices, and Skip passes a
  /// question that takes no words.
  @ViewBuilder private func other(_ question: PendingQuestion) -> some View {
    if draft.writing && !question.secret {
      Button {
        withAnimation(.easeOut(duration: 0.2)) { draft.writing = false }
      } label: {
        Label("Options", icon: .chevronLeft)
      }
      .buttonStyle(.card(.secondary))
    } else if question.allowsText && !question.secret {
      Button {
        withAnimation(.easeOut(duration: 0.2)) { draft.writing = true }
      } label: {
        Text("Something else…")
      }
      .buttonStyle(.card(.secondary))
    } else {
      Button {
        draft.skip()
        if draft.isLast { submit() } else { go(draft.current + 1) }
      } label: {
        Text("Skip")
      }
      .buttonStyle(.card(.secondary))
    }
  }

  private func options(_ question: PendingQuestion) -> some View {
    VStack(spacing: 6) {
      ForEach(Array(question.options.enumerated()), id: \.offset) { offset, choice in
        let selected = draft.choices[draft.current, default: []].contains(offset)
        let (label, recommended) = QuestionDraft.split(choice.label)
        Button {
          draft.toggle(offset)
          picked += 1
        } label: {
          HStack(alignment: .top, spacing: 10) {
            ChoiceMark(multi: question.multiSelect, on: selected).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
              AdaptiveOptionTitle(
                title: label,
                showBadge: recommended,
                font: Typography.scaled(15, relativeTo: .callout),
                color: Palette.ink
              ) {
                Pill(Text("Recommended"), tone: .fox)
              }
              if let description = choice.description, !description.isEmpty {
                Text(verbatim: description)
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
                  .multilineTextAlignment(.leading)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
              }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(OptionStyle(selected: selected, compact: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
      let typed = draft.texts[draft.current] ?? ""
      if !typed.isEmpty {
        Button {
          withAnimation(.easeOut(duration: 0.2)) { draft.writing = true }
        } label: {
          HStack(spacing: 10) {
            Image(icon: .edit).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
            Text(verbatim: typed).font(Typography.scaled(15, relativeTo: .callout)).foregroundStyle(Palette.ink)
              .lineLimit(2)
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(OptionStyle(selected: true, compact: true))
      }
    }
  }

  private func go(_ step: Int) {
    withAnimation(.easeOut(duration: 0.2)) {
      draft.writing = false
      draft.index = max(0, min(step, draft.questions.count - 1))
    }
  }

  private func submit() {
    guard let requestId = tool.permission?.requestId else { return }
    focused = false
    answered += 1
    answerer.questions(requestId, draft.answers)
  }
}

/// A plan to approve on a card: Plan ready with how many steps, the first three, View plan, which
/// opens it in the session, and Approve, which starts building in the mode picked there, else the
/// agent's preferred one.
private struct CardPlan: View {
  let tool: ToolEntry
  let drafts: RequestDrafts
  let answerer: RequestAnswerer
  let open: () -> Void
  @Binding var answered: Int

  var body: some View {
    WithPerceptionTracking {
      let steps = PlanSteps.of(tool.permission?.plan?.markdown ?? "")
      VStack(alignment: .leading, spacing: 0) {
        RequestLead(icon: .plan, text: lead(steps.count))
        if !steps.isEmpty {
          VStack(spacing: 0) {
            ForEach(Array(steps.prefix(3).enumerated()), id: \.offset) { index, step in
              HStack(spacing: 9) {
                Text(verbatim: "\(index + 1)")
                  .font(Typography.scaled(12, .medium, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
                  .frame(width: 20, height: 20)
                  .raised(.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(step).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 0)
              }
              .frame(height: 36)
              .overlay(alignment: .top) {
                if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
              }
            }
            if steps.count > 3 {
              Text("\(steps.count - 3) more")
                .foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .padding(.leading, 29)
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
            }
          }
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .padding(.horizontal, 12)
          .padding(.vertical, 2)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        CardAnswers {
          Button(action: open) {
            Label("View plan", icon: .plan)
          }
          .buttonStyle(.card(.secondary))
          Button(action: approve) {
            Label("Approve", icon: .check)
          }
          .buttonStyle(.card(.primary))
          .disabled(drafts.planMode(tool) == nil)
        }
        .padding(.top, 12)
      }
    }
  }

  private func lead(_ steps: Int) -> Text {
    let ready = Text("Plan ready").fontWeight(.medium).foregroundStyle(Palette.ink)
    return steps > 0 ? Text("\(ready) · \(Text("\(steps) steps"))") : ready
  }

  private func approve() {
    guard let mode = drafts.planMode(tool), let requestId = tool.permission?.requestId else { return }
    answered += 1
    answerer.permission(requestId, mode)
  }
}

extension ToolEntry {
  /// The first change the call would make, as its old and new text.
  var firstDiff: (old: String?, new: String)? {
    for item in content {
      if case .diff(_, let old, let new) = item { return (old, new) }
    }
    return nil
  }
}

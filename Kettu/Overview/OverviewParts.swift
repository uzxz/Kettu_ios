import KettuKit
import SwiftUI

/// A task's ring, or a session's agent with the typing badge while it runs and a red mark once it
/// failed.
struct OverviewMark: View {
  let row: OverviewRow
  var size: CGFloat = 28

  var body: some View {
    switch row.node.kind {
    case .task(let task):
      TaskMark(task: task, size: size)
    case .session(let summary):
      Bubble(size: size) {
        if row.state == .stopped {
          Image(icon: .alert).font(.system(size: size * 0.6))
            .foregroundStyle(Palette.dangerStrong)
        } else {
          AgentMark(summary.agentId, size: size * (AgentMark.harness(summary.agentId) == "codex" ? 0.64 : 0.6))
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if row.state == .running && size >= 24 {
          TypingBadge(live: row.host.state.isConnected).offset(x: 7, y: 4)
        }
      }
    }
  }
}

/// When a row changed: "Now" within a minute, "3 min ago" today, else the time or the day.
enum OverviewAgo {
  static func text(_ at: Double, now: Date) -> Text {
    let date = Date(timeIntervalSince1970: at / 1000)
    if now.timeIntervalSince(date) < 60 { return Text("Now") }
    guard Calendar.current.isDateInToday(date) else { return Text(verbatim: RelativeTime.clock(at)) }
    return Text("\(RelativeTime.short(at, now: now)) ago")
  }
}

/// A state's heading with its dot and how many rows it holds, in the section labels' type.
struct OverviewStateHeader: View {
  let state: OverviewState
  let count: Int
  /// Less for the first heading of a page that opens on it, and in Timeline.
  var top: CGFloat = 22
  var bottom: CGFloat = 4
  var inset: CGFloat = 24

  var body: some View {
    HStack(spacing: 7) {
      Circle().fill(state.color).frame(width: 7, height: 7)
      Text("\(Text(state.title))  \(Text(count, format: .number).foregroundStyle(Palette.faint).fontWeight(.regular))")
        // The kit's line height, 1.38.
        .padding(.vertical, 1.25)
    }
    .font(Typography.section)
    .foregroundStyle(Palette.ink3)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
    .padding(.horizontal, inset)
    .padding(.top, top)
    .padding(.bottom, bottom)
  }
}

/// A project's heading with how many of its rows are in each state.
struct OverviewProjectHeader: View {
  let name: String
  let rows: [OverviewRow]
  var icon: ProjectIcon? = nil
  var scratch = false

  var body: some View {
    HStack(spacing: 10) {
      if scratch {
        Image(icon: .dashed).font(Typography.icon(13)).foregroundStyle(.tertiary)
      } else if let icon {
        ProjectIconMark(
          icon: icon,
          size: 13,
          fallback: .line(Palette.ink3),
          defaultIconTint: Palette.ink3,
          relativeTo: .footnote
        )
        .fixedSize()
      } else {
        Image(icon: .folder).font(Typography.icon(13)).foregroundStyle(.tertiary)
      }
      Text(verbatim: name).foregroundStyle(.secondary).lineLimit(1)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      ForEach(OverviewState.allCases, id: \.self) { state in
        let count = rows.count { $0.state == state }
        if count > 0 {
          HStack(spacing: 4) {
            Circle().fill(state.color).frame(width: 7, height: 7)
            Text(count, format: .number).monospacedDigit()
          }
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("\(Text(state.title)) \(Text(count, format: .number))"))
        }
      }
    }
    .padding(.horizontal, 24)
    .padding(.top, 22)
    .padding(.bottom, 4)
  }
}

/// The four states' counts; one picked shows only that state, All shows them all again.
struct OverviewCounts: View {
  let rows: [OverviewRow]
  @Binding var filter: OverviewState?

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        chip(nil, Text("All"), rows.count)
        ForEach(OverviewState.allCases, id: \.self) { state in
          chip(state, Text(state.title), rows.count { $0.state == state })
        }
      }
      .padding(.horizontal, 20)
    }
    .kettuSensoryFeedback(.selection, trigger: filter)
  }

  private func chip(_ state: OverviewState?, _ title: Text, _ count: Int) -> some View {
    let on = state == filter
    return Button {
      withAnimation(.kettuSnappy(duration: 0.2)) { filter = state }
    } label: {
      HStack(spacing: 6) {
        if let state { Circle().fill(state.color).frame(width: 7, height: 7) }
        title.fontWeight(.medium)
        Text(count, format: .number).monospacedDigit().opacity(on ? 0.7 : 1)
          .foregroundStyle(on ? Palette.onFill : Palette.ink3)
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(on ? Palette.onFill : Palette.ink2)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .background(on ? Palette.inkFill : Palette.subtle, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// What a row is at, in its state's color: amber while it waits for the user, red once stopped.
struct OverviewNow: View {
  let state: OverviewState
  let text: String

  var body: some View {
    Text(verbatim: text)
      .font(.subheadline)
      .foregroundStyle(
        state == .you
          ? AnyShapeStyle(TaskInk.amberText)
          : state == .stopped ? AnyShapeStyle(Palette.dangerStrong) : AnyShapeStyle(.primary)
      )
      .lineLimit(2)
  }
}

/// The steps as tags: a check per finished one, the one in front named in its color, the next named
/// and the rest counted; "No plan" for a session without one.
struct OverviewStepStrip: View {
  let steps: [OverviewStep]?

  var body: some View {
    HStack(spacing: 4) {
      if let steps {
        let frontIndex = steps.firstIndex { $0.look != .done && $0.look != .todo }
        let done = steps.count { $0.look == .done }
        let rest = frontIndex.map { Array(steps[($0 + 1)...]) } ?? steps.filter { $0.look == .todo }
        ForEach(0..<min(done, 12), id: \.self) { _ in OverviewDoneMark() }
        if let frontIndex { OverviewCurrentTag(step: steps[frontIndex]) }
        let next = rest.first { $0.look == .todo && !$0.name.isEmpty }
        if let next {
          Text(verbatim: next.name).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 6).frame(height: 20)
            .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
        let more = rest.count { $0.look == .todo } - (next == nil ? 0 : 1)
        if more > 0 {
          Text(verbatim: "+\(more)").foregroundStyle(.tertiary).monospacedDigit().fixedSize()
        }
        if frontIndex == nil && more == 0 && next == nil {
          Text("all done").foregroundStyle(.secondary).padding(.leading, 2)
        }
      } else {
        Text("No plan").foregroundStyle(.tertiary)
      }
    }
    .font(.system(size: 12.5))
    .accessibilityElement(children: .combine)
  }
}

struct OverviewDoneMark: View {
  var body: some View {
    DoneCheck(size: 18)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Done")
  }
}

/// The step in front, filled in its look's color and never cut.
struct OverviewCurrentTag: View {
  let step: OverviewStep
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var color: Color {
    switch step.look {
    case .you: TaskInk.amberText
    case .error: Palette.dangerStrong
    case .running: Palette.attDot
    default: Palette.ink2
    }
  }

  var body: some View {
    HStack(spacing: 4) {
      switch step.look {
      case .running: RunDots(live: true, dot: 3, gap: 2)
      case .you: Image(icon: .hand).font(Typography.icon(12))
      case .error: Image(icon: .close).font(Typography.icon(12))
      default: EmptyView()
      }
      Text(verbatim: step.name).fontWeight(.semibold).lineLimit(1)
    }
    .foregroundStyle(color)
    .padding(.horizontal, 7)
    .frame(height: 20)
    .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
    .layoutPriority(1)
  }
}

/// What a row made, as chips that open: its pull requests and its artifacts.
struct OverviewOutputs: View {
  let outputs: [OverviewOutput]
  let host: HostModel
  var max = 2
  /// Off inside a row that is itself a button, which opens them from its page.
  var opens = true

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 6) {
        ForEach(outputs.prefix(max)) { output in
          if opens {
            OverviewOutputLink(output: output, host: host, label: chip)
          } else {
            let look = OverviewOutputLink<EmptyView>.look(output)
            chip(look.icon, look.color, look.title)
          }
        }
        if outputs.count > max {
          Text(verbatim: "+\(outputs.count - max)").font(.footnote).foregroundStyle(.tertiary).monospacedDigit()
        }
      }
    }
  }

  private func chip(_ icon: ImageResource, _ color: Color, _ title: String) -> some View {
    HStack(spacing: 4) {
      Image(icon: icon).font(Typography.icon(14)).foregroundStyle(color)
      Text(verbatim: title).fontWeight(.medium).lineLimit(1)
    }
    .font(.footnote)
    .foregroundStyle(.primary)
    .padding(.horizontal, 8)
    .frame(height: 26)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
  }
}

/// An output's way in: a pull request in Safari, an artifact in the viewer.
struct OverviewOutputLink<Label: View>: View {
  let output: OverviewOutput
  let host: HostModel
  @ViewBuilder let label: (_ icon: ImageResource, _ color: Color, _ title: String) -> Label
  @Environment(\.appModel) private var app
  @Environment(\.openURL) private var openURL

  var body: some View {
    WithPerceptionTracking {
      Button {
        switch output {
        case .pullRequest(let url, _, _): if let url = URL(string: url) { openURL(url) }
        case .artifact(let id, _): app.open(.artifact(hostId: host.id, id: id, sheet: nil))
        }
      } label: {
        let look = Self.look(output)
        label(look.icon, look.color, look.title)
      }
      .buttonStyle(.plain)
    }
  }

  static func look(_ output: OverviewOutput) -> (icon: ImageResource, color: Color, title: String) {
    switch output {
    case .pullRequest(_, let number, let state):
      (
        state == "merged" ? .merge : state == "closed" ? .prClosed : .pr,
        state == "merged" ? Palette.ghMerged : state == "closed" ? Palette.ghClosed : Palette.ghOpen, "#\(number)"
      )
    case .artifact(_, let title): (.artifacts, Palette.control, title)
    }
  }
}

/// A sub-session under its session: its agent, its title and its state in a word.
struct OverviewSubRow: View {
  let child: HomeChild
  let host: HostModel
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  private var state: OverviewState? {
    guard let session = child.session else { return nil }
    if child.waits { return .you }
    if session.attention == .error || session.status == .failed { return .stopped }
    return child.running ? .running : nil
  }

  var body: some View {
    WithPerceptionTracking {
      Button {
        if let id = child.sessionId {
          app.open(SessionRef(hostId: host.id, sessionId: id), regular: sizeClass == .regular)
        }
      } label: {
        HStack(spacing: 9) {
          Bubble(size: 22) {
            AgentMark(child.agentId ?? "", size: AgentMark.harness(child.agentId ?? "") == "codex" ? 14 : 13)
          }
          Text(verbatim: child.session?.shownTitle ?? "").font(.subheadline).lineLimit(1)
          Spacer(minLength: 4)
          HStack(spacing: 4) {
            if state == .running { RunDots(live: host.state.isConnected, dot: 3, gap: 2) }
            if let state { Text(state.title) } else { Text("Idle") }
          }
          .font(.footnote)
          .foregroundStyle(state == .you ? AnyShapeStyle(TaskInk.amberText) : AnyShapeStyle(.secondary))
          .fixedSize()
        }
        .frame(height: 34)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }
}

/// How long a running row has been at what it does, or how long ago the others changed.
struct OverviewTime: View {
  let row: OverviewRow
  let since: Double

  var body: some View {
    let running = row.state == .running && row.host.state.isConnected
    TimelineView(.periodic(from: .now, by: running ? 1 : 30)) { context in
      Group {
        if row.state == .running {
          Text(verbatim: Elapsed.text(context.date.timeIntervalSince1970 - since / 1000))
        } else {
          Text(verbatim: RelativeTime.short(row.updatedAt, now: context.date))
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .monospacedDigit()
      .fixedSize()
    }
  }
}

extension OverviewRow {
  /// The session's own sub-sessions, as the desktop's Flow unfolds them; a task has none here.
  var subSessions: [HomeChild] {
    guard node.session != nil else { return [] }
    return node.children.filter {
      if case .session = $0.kind { $0.level == 1 } else { false }
    }
  }
}

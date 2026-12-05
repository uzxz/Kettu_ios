import KettuKit
import SwiftUI

/// 缓存 Overview 时间轴格式化器，避开泛型视图不支持静态存储属性的限制，避免每次渲染重建 DateFormatter。
private enum OverviewTimelineFormat {
  static let clock: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("jmm")
    formatter.dateFormat = formatter.dateFormat.replacingOccurrences(of: "a", with: "")
      .trimmingCharacters(in: .whitespaces)
    return formatter
  }()
}

/// The last two hours, ticked every half hour and ending at Now; the rows under it lay a task's
/// steps or a session's turn on the same stretch.
struct OverviewTimeline<Rows: View>: View {
  @ViewBuilder let rows: (_ ticks: TimelineTicks) -> Rows

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let ticks = TimelineTicks(now: context.date.timeIntervalSince1970 * 1000)
      VStack(alignment: .leading, spacing: 0) {
        axis(ticks).padding(.top, 11).padding(.bottom, 4)
        VStack(alignment: .leading, spacing: 0) { rows(ticks) }.background { grid(ticks) }
      }
    }
  }

  /// The ticks' lines and the Now line down the whole chart, behind the rows' tracks.
  private func grid(_ ticks: TimelineTicks) -> some View {
    GeometryReader { geo in
      let inset = OverviewTimelineRow.inset
      let width = max(0, GeometrySafety.nonNegativeFinite(geo.size.width) - 2 * inset)
      ZStack(alignment: .topLeading) {
        ForEach(ticks.marks, id: \.self) { at in
          Rectangle().fill(Palette.line).frame(width: 0.5).offset(x: inset + width * ticks.share(at))
        }
        Rectangle().fill(Palette.fox).frame(width: 1.5).offset(x: inset + width - 1.5)
      }
    }
    .accessibilityHidden(true)
  }

  private func axis(_ ticks: TimelineTicks) -> some View {
    GeometryReader { geo in
      let width = GeometrySafety.nonNegativeFinite(geo.size.width)
      let clock = OverviewTimelineFormat.clock
      ZStack(alignment: .topLeading) {
        // Each time ends just before its tick, as Now does before the end; one with no room
        // beside Now or the edge is left out.
        ForEach(ticks.marks.filter { width * min(ticks.share($0), 1 - ticks.share($0)) > 34 }, id: \.self) { at in
          Text(verbatim: clock.string(from: Date(timeIntervalSince1970: at / 1000)))
            .monospacedDigit().foregroundStyle(Palette.faint)
            .fixedSize()
            .frame(width: 80, alignment: .trailing)
            .position(x: width * ticks.share(at) - 44, y: 8)
        }
        Text("Now").fontWeight(.medium).foregroundStyle(Palette.attDot)
          .fixedSize()
          .frame(width: 80, alignment: .trailing)
          .position(x: width - 44, y: 8)
      }
    }
    .font(Typography.scaled(11.5, relativeTo: .caption2))
    .frame(height: 16)
    .padding(.horizontal, OverviewTimelineRow.inset)
    .accessibilityHidden(true)
  }
}

/// The stretch the timeline shows, ending now, and its half-hour ticks.
struct TimelineTicks: Equatable {
  static let span: Double = 120 * 60_000
  static let tick: Double = 30 * 60_000

  let now: Double
  var start: Double { now - Self.span }

  /// The ticks on the half hours inside the stretch.
  var marks: [Double] {
    stride(from: (start / Self.tick).rounded(.up) * Self.tick, to: now, by: Self.tick).map { $0 }
  }

  /// Where a time falls, as a share of the width.
  func share(_ at: Double) -> CGFloat {
    CGFloat(min(max((at - start) / Self.span, 0), 1))
  }
}

/// A row's stretch on the timeline: a task's steps or a session's turn.
struct TimelineBar: Identifiable {
  let id: String
  let name: String
  let look: StepLook
  let from: Double
  let to: Double
}

extension TimelineBar {
  /// A task's steps that started. One at work runs to now; one waiting for the user worked until
  /// it handed in, or until the task last changed, and waits from there to now.
  static func task(_ steps: [OverviewStep], changedAt: Double, now: Double) -> [TimelineBar] {
    steps.flatMap { step -> [TimelineBar] in
      guard let from = step.startedAt else { return [] }
      switch step.look {
      case .running where step.endedAt == nil:
        return [TimelineBar(id: step.id, name: step.name, look: .running, from: from, to: now)]
      case .you:
        return waiting(id: step.id, name: step.name, from: from, asked: step.endedAt ?? changedAt, now: now)
      default:
        return [TimelineBar(id: step.id, name: step.name, look: step.look, from: from, to: step.endedAt ?? from)]
      }
    }
  }

  /// A session's running turn, or its last ended one. A turn that waits for the user worked until
  /// the session last changed, when it asked, and waits from there to now.
  static func session(_ row: OverviewRow, _ facts: OverviewFacts, now: Double) -> [TimelineBar] {
    let started = facts.read?.turnStartedAt ?? row.node.session?.turnStartedAt ?? row.updatedAt
    switch row.state {
    case .running:
      return [TimelineBar(id: "turn", name: facts.now, look: .running, from: started, to: now)]
    case .you:
      return waiting(id: "turn", name: facts.now, from: started, asked: row.updatedAt, now: now)
    case .ready, .stopped:
      let took = facts.read?.turnMs ?? 0
      return [
        TimelineBar(
          id: "turn", name: facts.now, look: row.state == .stopped ? .error : .done, from: row.updatedAt - took,
          to: row.updatedAt)
      ]
    }
  }

  private static func waiting(id: String, name: String, from: Double, asked: Double, now: Double) -> [TimelineBar] {
    let asked = min(max(asked, from), now)
    let work = TimelineBar(id: "\(id)/work", name: "", look: .done, from: from, to: asked)
    let wait = TimelineBar(id: id, name: name, look: .you, from: asked, to: now)
    return asked > from ? [work, wait] : [wait]
  }
}

/// A row of Timeline: its mark, title and what it is at on one line, its bars across the full width
/// under it.
struct OverviewTimelineRow: View {
  let row: OverviewRow
  let ticks: TimelineTicks
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var named: TimelineBar.ID?

  /// The chart's margins, which its grid keeps too.
  static let inset: CGFloat = 20

  var body: some View {
    WithPerceptionTracking {
      let facts = app.overview.facts(row, hostCount: app.hosts.count)
      let bars =
        (row.node.isTask
        ? TimelineBar.task(facts.steps ?? [], changedAt: row.updatedAt, now: ticks.now)
        : TimelineBar.session(row, facts, now: ticks.now))
        .filter { $0.to > ticks.start }
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          OverviewMark(row: row, size: 20)
          Text(verbatim: facts.title).font(Typography.scaled(15, .medium, relativeTo: .subheadline)).tracking(-0.225)
            .lineLimit(1)
          Spacer(minLength: 8)
          tag(facts).font(Typography.scaled(12.5, relativeTo: .footnote)).lineLimit(1).fixedSize()
        }
        .padding(.trailing, 7)
        GeometryReader { geo in
          let width = GeometrySafety.nonNegativeFinite(geo.size.width)
          let track = RoundedRectangle(cornerRadius: 6, style: .continuous)
          ZStack(alignment: .leading) {
            track.fill(Palette.subtle)
            if bars.isEmpty {
              Text("Earlier than this").font(.system(size: 10.5)).foregroundStyle(.tertiary).padding(.leading, 8)
            }
            ForEach(bars) { bar in
              let left = width * CGFloat(GeometrySafety.clamped(Double(ticks.share(bar.from)), min: 0, max: 1))
              let right = width * CGFloat(GeometrySafety.clamped(Double(ticks.share(bar.to)), min: 0, max: 1))
              let barWidth = width > 0 ? min(width, max(right - left, 4)) : 0
              TimelineSpan(look: bar.look, name: barWidth > 56 ? bar.name : "", faded: bar.from < ticks.start)
                .frame(width: barWidth, height: 18)
                .offset(x: GeometrySafety.clamped(left, min: 0, max: max(0, width - barWidth)))
                .onLongPressGesture { named = bar.id }
                .popover(
                  isPresented: Binding(get: { named == bar.id }, set: { if !$0 { named = nil } }),
                  attachmentAnchor: .rect(.bounds), arrowEdge: .bottom
                ) {
                  Text(verbatim: bar.name.isEmpty ? facts.title : bar.name).font(.subheadline).padding(.horizontal, 12)
                    .presentationCompactAdaptation(.popover)
                }
            }
          }
          .clipShape(track)
        }
        .frame(height: 18)
      }
      .padding(.horizontal, Self.inset)
      .padding(.top, 6)
      .padding(.bottom, 7)
      .contentShape(Rectangle())
      .onTapGesture { OverviewOpen.row(row, app: app, regular: sizeClass == .regular) }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isButton)
      .opacity(row.host.isOffline ? 0.45 : 1)
    }
  }

  /// What it is at, in its state's color: how long ago it finished or failed, what it waits on, or
  /// how long its turn has run.
  private func tag(_ facts: OverviewFacts) -> some View {
    let now = Date(timeIntervalSince1970: ticks.now / 1000)
    return Group {
      switch row.state {
      case .ready:
        OverviewAgo.text(row.updatedAt, now: now).foregroundStyle(Palette.ink3)
      case .running:
        Text(verbatim: RelativeTime.short(facts.since, now: now)).foregroundStyle(Palette.ink3)
      case .you:
        Group {
          if let waitsOn = facts.waitsOn {
            Text(verbatim: waitsOn)
          } else if row.node.requests > 0 {
            Text("\(row.node.requests) requests")
          } else {
            Text(OverviewState.you.title)
          }
        }
        .foregroundStyle(TaskInk.amberText)
      case .stopped:
        Group {
          if now.timeIntervalSince1970 * 1000 - row.updatedAt < 60_000 {
            Text("Failed")
          } else {
            Text("Failed \(OverviewAgo.text(row.updatedAt, now: now))")
          }
        }
        .foregroundStyle(Palette.danger)
      }
    }
  }
}

/// A stretch in its look's color: gray once done, fox orange at work, amber stripes while it waits
/// for the user, red when it failed. A rim in the page's color keeps neighbours apart.
struct TimelineSpan: View {
  let look: StepLook
  let name: String
  var faded = false

  private var color: Color {
    switch look {
    case .done: Palette.ink.opacity(0.15)
    case .running: Palette.fox
    case .you: TaskInk.amber
    case .error: Palette.limitBad
    case .waiting, .todo: TaskInk.track
    }
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    ZStack(alignment: .leading) {
      if look == .you {
        shape.fill(color.opacity(0.28))
          .overlay(TimelineHatch().stroke(color, lineWidth: 3).clipShape(shape))
      } else {
        shape.fill(color)
      }
      if !name.isEmpty {
        Text(verbatim: name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
          .foregroundStyle(look == .done || look == .you ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
          .padding(.horizontal, 5)
      }
    }
    .background(shape.fill(Palette.app).padding(-1))
    .overlay(alignment: .leading) {
      // 仅对左侧超出时间窗口的条叠加渐变淡出，避免为所有时间条无条件启用离屏 .mask。
      if faded {
        LinearGradient(colors: [Palette.app, Palette.app.opacity(0)], startPoint: .leading, endPoint: .trailing)
          .frame(maxWidth: 28)
          .padding(-1)
          .allowsHitTesting(false)
      }
    }
  }
}

nonisolated struct TimelineHatch: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    guard GeometrySafety.isValidRect(rect), rect.width > 0, rect.height > 0 else { return path }
    let step = 6 * 2.squareRoot()
    var x = -rect.height
    while x < rect.width {
      path.move(to: CGPoint(x: x, y: rect.height))
      path.addLine(to: CGPoint(x: x + rect.height, y: 0))
      x += step
    }
    return path
  }
}

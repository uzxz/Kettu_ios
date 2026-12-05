import Charts
import KettuKit
import SwiftUI

// MARK: Range and filters

/// The range as a segmented control, the calendar for every other range, and the filters with how
/// many are set.
struct UsageRangeRow: View {
  @Perception.Bindable var model: UsagePageModel

  static let segments: [UsageRange] = [.days(1), .days(7), .days(30)]

  /// A range the segmented control does not hold: a preset or one from the calendar.
  private var other: Bool { !Self.segments.contains(model.range) }

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 8) {
        Segmented(
          selection: Binding<UsageRange?>(
            get: { other ? nil : model.range }, set: { if let range = $0 { model.range = range } }),
          options: Self.segments.map(Optional.some), large: true
        ) { range in
          Text(range.map(UsageNaming.short) ?? "")
        }
        .accessibilityLabel("Range")
        button(.calendar, size: 19, on: other, count: 0) { model.choosingRange = true }
          .accessibilityLabel("Time range")
          .accessibilityValue(other ? Text(UsageNaming.long(model.range, page: model.page)) : Text(verbatim: ""))
        button(.filter, size: 18, on: false, count: model.filterCount) { model.filtering = true }
          .accessibilityLabel("Filters")
          .accessibilityValue(model.filterCount > 0 ? Text("\(model.filterCount) set") : Text(verbatim: ""))
      }
    }
  }

  private func button(_ icon: ImageResource, size: CGFloat, on: Bool, count: Int, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(icon: icon)
        .font(Typography.icon(size))
        .foregroundStyle(on ? Palette.primaryInk : Palette.ink2)
        .frame(width: 40, height: 40)
        .background(on ? Palette.primaryBg : Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
          if count > 0 {
            Text(count, format: .number)
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 4)
              .frame(minWidth: 17, minHeight: 17)
              .background(Palette.control, in: Capsule())
              .background(Palette.app, in: Capsule().inset(by: -2))
              .offset(x: 4, y: -4)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// What the figures are narrowed to, and when the agents' logs were last synced.
struct UsageFilterLine: View {
  let model: UsagePageModel
  let names: UsageNames

  var body: some View {
    WithPerceptionTracking {
      let fromComputer = model.status?.fromComputer == true
      let parts = [
        model.agent.map(names.agentName) ?? String(localized: "All agents"),
        fromComputer
          ? (model.scope == .computer ? String(localized: "This computer") : String(localized: "Only Kettu")) : nil,
        UsageNaming.metric(model.metric.kind(model.scope)),
      ]
      HStack(spacing: 6) {
        Text(verbatim: parts.compactMap(\.self).joined(separator: " · ")).lineLimit(1)
        Spacer(minLength: 8)
        if fromComputer && model.scope == .computer { sync }
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
    }
  }

  @ViewBuilder private var sync: some View {
    if model.syncing {
      HStack(spacing: 4) {
        ProgressView().controlSize(.mini)
        Text("Syncing…")
      }
      .fixedSize()
    } else if model.syncError != nil {
      Text("Couldn't sync").foregroundStyle(Palette.dangerStrong).fixedSize()
        .accessibilityHint(Text(model.syncError ?? ""))
    } else if let synced = model.status?.syncedAt {
      HStack(spacing: 4) {
        Image(icon: .refresh).font(Typography.icon(13))
        Text("Synced \(UsageFormat.readAt(synced))")
      }
      .fixedSize()
    }
  }
}

/// The names the page gives ranges and metrics.
enum UsageNaming {
  static func short(_ range: UsageRange) -> String {
    switch range {
    case .days(1): String(localized: "Today")
    case .days(let n): String(localized: "\(n) days")
    case .all: String(localized: "All time")
    case .custom: String(localized: "Custom")
    }
  }

  /// The range in the cards' headers: "Today", "Last 7 days", "Oct 1 – 30".
  static func long(_ range: UsageRange, page: UsagePage?) -> String {
    switch range {
    case .days(1): return String(localized: "Today")
    case .days(365): return String(localized: "A year")
    case .days(let n): return String(localized: "Last \(n) days")
    case .all: return String(localized: "All time")
    case .custom:
      guard let page else { return String(localized: "Custom") }
      if page.calendar.isOneDay(page.range) && page.range.from == page.calendar.add(days: -1, to: page.today) {
        return String(localized: "Yesterday")
      }
      return UsageFormat.range(page.range, calendar: page.calendar)
    }
  }

  static func metric(_ kind: UsageMetric.Kind) -> String {
    switch kind {
    case .tokens: String(localized: "Tokens")
    case .requests: String(localized: "Requests")
    case .turns: String(localized: "Turns")
    case .cost: String(localized: "Cost")
    }
  }

  /// What a total in the metric counts, under a donut's figure.
  static func unit(_ kind: UsageMetric.Kind) -> String {
    switch kind {
    case .tokens: String(localized: "tokens")
    case .requests: String(localized: "requests")
    case .turns: String(localized: "turns")
    case .cost: String(localized: "est.")
    }
  }
}

// MARK: The cards' parts

/// A usage card's header: its title, and a quiet note or a control at its end.
struct UsageCardHeader<Trail: View>: View {
  let title: Text
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      title.font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
        .fixedSize()
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 4)
      trail
    }
  }
}

extension UsageCardHeader where Trail == UsageCardNote {
  init(title: Text, note: Text) {
    self.init(title: title) { UsageCardNote(text: note) }
  }
}

/// A usage card header's quiet note.
struct UsageCardNote: View {
  let text: Text

  var body: some View {
    text.font(Typography.scaled(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
  }
}

/// A legend's line: a swatch, the name, the amount and, when given, the share.
struct UsageLegendRow: View {
  let color: Color
  let name: String
  let value: String
  var share: String?
  var size: CGFloat = 13

  var body: some View {
    HStack(spacing: 6) {
      RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 9, height: 9)
      Text(verbatim: name).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 4)
      Text(verbatim: value).fontWeight(.medium).foregroundStyle(Palette.ink).fixedSize()
      if let share {
        Text(verbatim: share).foregroundStyle(Palette.ink3).frame(width: 30, alignment: .trailing).fixedSize()
      }
    }
    .font(Typography.scaled(size, relativeTo: .footnote))
    .monospacedDigit()
    .accessibilityElement(children: .combine)
  }
}

/// A card with nothing in the range.
struct UsageNothing: View {
  let cost: Bool

  var body: some View {
    Text(cost ? "No cost in this range." : "No usage in this range.")
      .font(Typography.scaled(14, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 12)
  }
}

// MARK: Overview

/// The range in four figures, the total, the average per active hour or day, the busiest and the
/// requests, over what its tokens are made of.
struct OverviewCard: View {
  let model: UsagePageModel
  let page: UsagePage
  let days: [DayTotal]

  private var kind: UsageMetric.Kind { model.metric.kind(model.scope) }

  var body: some View {
    WithPerceptionTracking {
      let tokens = page.calendar.figures(days, range: page.range)
      VStack(alignment: .leading, spacing: 0) {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
          let stats = stats()
          GridRow {
            stat(stats[0])
            stat(stats[1])
          }
          GridRow {
            stat(stats[2])
            stat(stats[3])
          }
        }
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.top, 14).padding(.bottom, 12)
        TokenComposition(facts: tokens)
      }
      .kitCard()
    }
  }

  private struct Stat {
    var value: String
    var label: String
    var note: String
  }

  private func stat(_ stat: Stat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(verbatim: stat.value)
        .font(Typography.scaled(22, .semibold, relativeTo: .title2))
        .tracking(-0.4)
        .foregroundStyle(Palette.ink)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(minHeight: 28)
      Text(verbatim: stat.label)
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .padding(.top, 1)
      Text(verbatim: stat.note)
        .font(Typography.scaled(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
    }
    .lineLimit(1)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  /// The range by the hour for a one-day range, up to the hour under way.
  private func hourly(_ metric: UsageMetric) -> UsageFigures? {
    guard let hours = page.hours, let totals = page.hourTotals(agent: model.agent) else { return nil }
    let soFar = page.calendar.hoursSoFar(hours.starts, now: Date.now.timeIntervalSince1970 * 1000)
    return page.calendar.figures(totals, range: soFar, metric: metric, scope: model.scope)
  }

  private func stats() -> [Stat] {
    let figures = page.calendar.figures(days, range: page.range, metric: model.metric, scope: model.scope)
    let total = Stat(
      value: kind == .cost && !figures.priced ? String(localized: "No price") : figure(figures.total, kind),
      label: kind == .cost ? String(localized: "Cost estimate") : UsageNaming.metric(kind),
      note: UsageNaming.long(model.range, page: page))
    // The fourth figure is the requests, or the tokens when the page already counts requests.
    let other: UsageMetric = model.metric == .tokens ? .requests : .tokens
    let otherKind = other.kind(model.scope)
    let otherFigures = page.calendar.figures(days, range: page.range, metric: other, scope: model.scope)
    if let hourly = hourly(model.metric) {
      let otherHourly = self.hourly(other)
      let busiest = hourly.peak.map { Calendar.current.component(.hour, from: UsageFormat.date($0.day)) }
      return [
        total,
        Stat(
          value: hourly.average.map { figure($0, kind) } ?? "—", label: String(localized: "Per active hour"),
          note: String(localized: "\(hourly.activeDays) active hours")),
        Stat(
          value: hourly.peak.map { figure($0.total, kind) } ?? "—", label: String(localized: "Busiest hour"),
          note: busiest.map { UsageFormat.hourSpan($0) } ?? "—"),
        Stat(
          value: whole(otherFigures.total, otherKind), label: UsageNaming.metric(otherKind),
          note: otherHourly?.average.map { String(localized: "\(whole($0, otherKind)) per active hour") } ?? "—"),
      ]
    }
    return [
      total,
      Stat(
        value: figures.average.map { figure($0, kind) } ?? "—", label: String(localized: "Per active day"),
        note: String(localized: "\(figures.activeDays) active days")),
      Stat(
        value: figures.peak.map { figure($0.total, kind) } ?? "—", label: String(localized: "Busiest day"),
        note: figures.peak.map { UsageFormat.weekdayDay($0.day) } ?? "—"),
      Stat(
        value: whole(otherFigures.total, otherKind), label: UsageNaming.metric(otherKind),
        note: otherFigures.average.map { String(localized: "\(whole($0, otherKind)) per active day") } ?? "—"),
    ]
  }

  /// Requests in full, as people count them; tokens compact.
  private func whole(_ value: Double, _ kind: UsageMetric.Kind) -> String {
    kind == .tokens ? UsageFormat.figure(value) : UsageFormat.whole(value.rounded())
  }

  /// A large figure in the metric, to three digits.
  private func figure(_ value: Double, _ kind: UsageMetric.Kind) -> String {
    kind == .cost ? UsageFormat.usd(value) : UsageFormat.figure(value)
  }
}

/// What the range's tokens are made of, always in tokens: a bar in five grays and each part.
private struct TokenComposition: View {
  let facts: UsageFigures

  private var parts: [(LocalizedStringKey, Int)] {
    var parts: [(LocalizedStringKey, Int)] = [
      ("Cache read", facts.parts.cacheRead), ("Cache write", facts.parts.cacheWrite), ("Input", facts.parts.input),
      ("Output", facts.parts.output),
    ]
    if facts.parts.reasoning > 0 { parts.append(("Reasoning", facts.parts.reasoning)) }
    return parts
  }

  var body: some View {
    let total = Double(max(1, facts.tokens))
    let parts = parts
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        Text("Token composition")
          .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if facts.parts.cacheRead > 0 {
          Text("\(UsageFormat.share(Double(facts.parts.cacheRead) / total)) read from prompt cache")
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
      GeometryReader { proxy in
        let shown = parts.enumerated().filter { $0.element.1 > 0 }
        let room = max(0, GeometrySafety.nonNegativeFinite(proxy.size.width) - CGFloat(max(0, shown.count - 1)) * 2)
        HStack(spacing: 2) {
          ForEach(shown, id: \.offset) { index, part in
            Rectangle().fill(Palette.mix(index))
              .frame(width: total > 0 ? max(2, room * CGFloat(Double(part.1) / total)) : 2)
          }
        }
      }
      .frame(height: 10)
      .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
      .padding(.top, 10)
      .accessibilityHidden(true)
      VStack(spacing: 6) {
        ForEach(Array(stride(from: 0, to: parts.count, by: 2)), id: \.self) { start in
          HStack(spacing: 14) {
            ForEach(start..<start + 2, id: \.self) { index in
              if index < parts.count {
                HStack(spacing: 5) {
                  RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.mix(index)).frame(
                    width: 9, height: 9)
                  Text(parts[index].0).foregroundStyle(Palette.ink2).lineLimit(1).minimumScaleFactor(0.85)
                  Spacer(minLength: 4)
                  Text(UsageFormat.count(parts[index].1)).fontWeight(.medium).foregroundStyle(Palette.ink)
                    .fixedSize()
                  Text(UsageFormat.share(Double(parts[index].1) / total)).foregroundStyle(Palette.ink3)
                    .frame(minWidth: 28, alignment: .trailing).fixedSize()
                }
                .font(Typography.scaled(12.5, relativeTo: .footnote))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
              } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
              }
            }
          }
        }
      }
      .padding(.top, 10)
    }
  }
}

// MARK: Breakdown

/// A share of a breakdown.
struct UsageSlice: Identifiable {
  var id: String
  var name: String
  var value: Double
  var priced: Bool
  var color: Color
}

/// The range by agent, model or project: a donut with the total inside, the five largest beside
/// it and the rest folded into one.
struct BreakdownCard: View {
  let model: UsagePageModel
  let page: UsagePage
  let names: UsageNames
  @State private var grouping = Grouping.model

  enum Grouping: Hashable { case agent, model, project }

  private var kind: UsageMetric.Kind { model.metric.kind(model.scope) }

  var body: some View {
    WithPerceptionTracking {
      let slices = slices(grouping)
      let total = slices.reduce(0) { $0 + $1.value }
      VStack(alignment: .leading, spacing: 0) {
        UsageCardHeader(title: Text("Breakdown")) {
          Segmented(selection: $grouping, options: [.agent, .model, .project], small: true) { grouping in
            switch grouping {
            case .agent: Text("Agent")
            case .model: Text("Model")
            case .project: Text("Project")
            }
          }
          .accessibilityLabel("Breakdown")
          .frame(width: 200)
        }
        if slices.isEmpty || total <= 0 {
          UsageNothing(cost: kind == .cost)
        } else {
          HStack(spacing: 14) {
            donut(slices, total: total)
            VStack(spacing: 7) {
              ForEach(slices) { slice in
                UsageLegendRow(
                  color: slice.color, name: slice.name,
                  value: slice.priced ? UsageFormat.value(slice.value, kind) : String(localized: "No price"),
                  share: UsageFormat.share(slice.value / total))
              }
            }
          }
          .padding(.top, 12)
        }
      }
      .kitCard()
    }
  }

  @ViewBuilder
  private func donut(_ slices: [UsageSlice], total: Double) -> some View {
    Group {
      if #available(iOS 17.0, *) {
        Chart(slices) { slice in
          SectorMark(angle: .value("Amount", slice.value), innerRadius: .ratio(0.727), angularInset: 1)
            .foregroundStyle(slice.color)
        }
        .chartLegend(.hidden)
      } else {
        legacyDonut(slices, total: total)
      }
    }
    .frame(width: 132, height: 132)
    .overlay {
      VStack(spacing: 0) {
        Text(UsageFormat.value(total, kind))
          .font(Typography.scaled(20, .semibold, relativeTo: .title3))
          .tracking(-0.4)
          .foregroundStyle(Palette.ink)
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.6)
        Text(UsageNaming.unit(kind)).font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.ink3)
      }
      .padding(.horizontal, 24)
    }
    .accessibilityHidden(true)
  }

  private func legacyDonut(_ slices: [UsageSlice], total: Double) -> some View {
    let sum = total > 0 ? total : slices.reduce(0) { $0 + max(0, $1.value) }
    var ranges: [(slice: UsageSlice, start: Double, end: Double)] = []
    var cursor = 0.0
    let gap = slices.count > 1 ? 0.004 : 0.0
    for slice in slices where slice.value > 0 {
      let frac = sum > 0 ? slice.value / sum : 0
      let start = cursor + gap / 2
      let end = max(start, cursor + frac - gap / 2)
      ranges.append((slice, start, end))
      cursor += frac
    }
    return ZStack {
      ForEach(ranges, id: \.slice.id) { item in
        Circle()
          .trim(from: item.start, to: item.end)
          .stroke(item.slice.color, style: StrokeStyle(lineWidth: 18, lineCap: .butt))
          .rotationEffect(.degrees(-90))
      }
    }
    .padding(9)
  }

  private func slices(_ grouping: Grouping) -> [UsageSlice] {
    let summary = page.summary
    let rows: [BreakdownRow] =
      switch grouping {
      case .agent: UsageCalendar.agentRows(summary, agent: model.agent, metric: model.metric, scope: model.scope)
      case .model: UsageCalendar.modelRows(summary, agent: model.agent, metric: model.metric, scope: model.scope)
      case .project: UsageCalendar.projectRows(summary, agent: model.agent, metric: model.metric, scope: model.scope)
      }
    let folded = UsageCalendar.fold(rows)
    let order = names.order
    var slices = folded.rows.enumerated().map { index, row in
      let name: String =
        switch grouping {
        case .agent: names.agentName(row.key)
        case .model: row.name ?? String(localized: "Unknown model")
        case .project: row.path.map(names.projectName) ?? String(localized: "No project")
        }
      return UsageSlice(
        id: row.key, name: name, value: row.value ?? 0, priced: row.value != nil,
        color: grouping == .agent ? Palette.series(row.key, order: order) : Palette.share[index % Palette.share.count])
    }
    if let rest = folded.rest {
      slices.append(
        UsageSlice(
          id: "\n", name: String(localized: "\(rest.count) others"), value: rest.value ?? 0, priced: rest.value != nil,
          color: Palette.rest))
    }
    return slices
  }
}

// MARK: Footer

/// How costs are estimated, under the cards while the page counts cost.
struct UsageFooter: View {
  let model: UsagePageModel

  var body: some View {
    WithPerceptionTracking {
      if model.metric == .cost, let asOf = model.page?.summary.pricesAsOf, !asOf.isEmpty {
        let date = (try? Date(asOf, strategy: .iso8601.year().month().day()))?.formatted(
          .dateTime.month(.abbreviated).day())
        Text("Costs are estimates at API prices of \(date ?? asOf); on a subscription they are not what you pay.")
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

import KettuKit
import SwiftUI

/// New session's opening: the brand's shaded fox over one serif line, the desktop's greeting for
/// the moment.
struct NewSessionHero: View {
  @Environment(\.appModel) private var app
  /// Which of the moment's lines shows, drawn once per page.
  @State private var seed = Int.random(in: 0..<1000)
  @ScaledMetric(relativeTo: .title) private var fox: CGFloat = 40

  var body: some View {
    WithPerceptionTracking {
      VStack(spacing: 16) {
        Image(.onboardingSiteFox).resizable().interpolation(.high).frame(width: fox, height: fox)
          .accessibilityHidden(true)
        TimelineView(.everyMinute) { context in
          Text(verbatim: NewSessionGreeting.line(at: context.date, app: app, seed: seed))
            .font(Typography.prose(28, relativeTo: .title))
            .tracking(-0.4)
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityAddTraits(.isHeader)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 28)
      .padding(.top, 40)
    }
  }
}

/// The desktop's greeting: the part of the day, or a moment that replaces it (no session started
/// yet, back after a week, Monday morning, Friday afternoon, the weekend), each with its lines.
enum NewSessionGreeting {
  enum Moment { case first, back, morning, afternoon, evening, late, monday, friday, weekend }

  static func moment(at date: Date, lastStarted: Double?) -> (period: Moment, moment: Moment) {
    let hour = Calendar.current.component(.hour, from: date)
    let period: Moment =
      switch hour {
      case 5..<12: .morning
      case 12..<18: .afternoon
      case 18..<23: .evening
      default: .late
      }
    guard let lastStarted else { return (period, .first) }
    if date.timeIntervalSince1970 * 1000 - lastStarted >= 7 * 86_400_000 { return (period, .back) }
    if period == .late { return (period, period) }
    let day = Calendar.current.component(.weekday, from: date)
    if day == 2 && period == .morning { return (period, .monday) }
    if day == 6 && period == .afternoon { return (period, .friday) }
    if day == 1 || day == 7 { return (period, .weekend) }
    return (period, period)
  }

  @MainActor static func line(at date: Date, app: AppModel, seed: Int) -> String {
    let started = app.hosts.flatMap(\.visibleSessions).filter { $0.origin == .user }.map(\.createdAt).max()
    // Until a computer answers, the sessions are not known: no "Hi, I'm Kettu" before that.
    let known = app.hosts.contains { $0.loaded }
    let (period, moment) = moment(at: date, lastStarted: started ?? (known ? nil : 0))
    if moment == .first { return String(localized: "Hi, I’m Kettu") }
    let hello = hello(moment == .back ? .back : period)
    let name = app.account.account?.profile.name?.trimmingCharacters(in: .whitespaces)
    let greeting = name.map { $0.isEmpty ? hello : String(localized: "\(hello), \($0)") } ?? hello
    let own = lines(moment)
    // A period offers its greeting beside its own lines; the other moments replace both.
    let all = moment == period || moment == .back ? [greeting] + own : own
    return all[seed % all.count]
  }

  private static func hello(_ moment: Moment) -> String {
    switch moment {
    case .morning: String(localized: "Good morning")
    case .afternoon: String(localized: "Good afternoon")
    case .evening: String(localized: "Good evening")
    case .back: String(localized: "Welcome back")
    default: String(localized: "Up late")
    }
  }

  private static func lines(_ moment: Moment) -> [String] {
    switch moment {
    case .morning: [String(localized: "Where shall we start?"), String(localized: "What’s first?")]
    case .afternoon: [String(localized: "What’s next?"), String(localized: "Time for the hard part")]
    case .evening: [String(localized: "Anything to wrap up?"), String(localized: "Long day?")]
    case .late: [String(localized: "Take it slow"), String(localized: "One more, then rest")]
    case .monday: [String(localized: "New week. What’s first?"), String(localized: "Easing into Monday")]
    case .friday: [String(localized: "Friday. Wrap it up"), String(localized: "Good week?")]
    case .weekend: [String(localized: "Busy weekend?"), String(localized: "Something light today?")]
    case .first, .back: []
    }
  }
}

/// Pick up where you left off: the user's latest three sessions on the computers shown, each with
/// its agent's mark, its title and what it is doing; a tap opens it.
struct PickUpList: View {
  @Environment(\.appModel) private var app

  private struct Item: Identifiable {
    let host: HostModel
    let summary: SessionSummary
    var id: String { "\(host.id)/\(summary.id)" }
  }

  private var items: [Item] {
    app.hosts.filter { !$0.wasRemoved }
      .flatMap { host in
        host.visibleSessions.filter { $0.origin == .user && $0.parentId == nil && !host.isArchived($0.id) }
          .map { Item(host: host, summary: $0) }
      }
      .sorted { $0.summary.updatedAt > $1.summary.updatedAt }
      .prefix(3)
      .map(\.self)
  }

  var body: some View {
    WithPerceptionTracking {
      let items = items
      if !items.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          SectionTitle("Pick up where you left off")
          ForEach(items) { item in
            Button {
              app.open(SessionRef(hostId: item.host.id, sessionId: item.summary.id), regular: app.regular)
            } label: {
              row(item)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.top, 16)
      }
    }
  }

  private func row(_ item: Item) -> some View {
    HStack(spacing: 10) {
      AgentMark(item.summary.agentId, size: 17).frame(width: 18)
      Text(verbatim: item.summary.shownTitle)
        .font(Typography.scaled(15.5, relativeTo: .callout))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
      Spacer(minLength: 8)
      TimelineView(.periodic(from: .now, by: 60)) { context in
        state(item.summary, now: context.date)
      }
      .font(Typography.facts)
      .foregroundStyle(Palette.faint)
      .fixedSize()
    }
    .padding(.horizontal, 20)
    .frame(minHeight: 40)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func state(_ summary: SessionSummary, now: Date) -> some View {
    if summary.status == .awaitingPermission || summary.permissionCount > 0 {
      Text("Waiting for your approval")
    } else if summary.status == .running || summary.status == .starting {
      HStack(spacing: 6) {
        DotMatrix(size: 11)
        Text("Working")
      }
    } else if summary.status == .failed || summary.attention == .error {
      Text("Stopped with an error")
    } else if summary.status == .authRequired {
      Text("Waiting for sign-in")
    } else {
      Text("Finished \(Self.ago(summary.updatedAt, now: now))")
    }
  }

  /// "3 min ago", "1 h ago", as the desktop writes how long ago a session finished.
  static func ago(_ ms: Double, now: Date = .now) -> String {
    let seconds = max(0, now.timeIntervalSince1970 - ms / 1000)
    if seconds < 60 { return String(localized: "just now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min ago") }
    if seconds < 86_400 { return String(localized: "\(Int(seconds / 3600)) h ago") }
    if seconds < 604_800 { return String(localized: "\(Int(seconds / 86_400)) d ago") }
    return String(localized: "\(Int(seconds / 604_800)) w ago")
  }
}

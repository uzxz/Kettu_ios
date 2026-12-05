import KettuKit
import SwiftUI

/// Usage of the computers the tabs' filter shows, added up from what each one returns: today's
/// tokens and the fullest week, the plan limits, then the range and the filters over the figures,
/// the trend, the breakdown, the hours of the day and every day of the year.
struct UsageView: View {
  @Environment(\.appModel) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @State private var model = UsagePageModel()
  @State private var scrolled = false
  @State private var scrollToY: CGFloat?
  @State private var spending: ResetRequest?
  /// What the last spent reset did, shown a few seconds over the tab bar.
  @State private var notice: String?
  /// The one computer a pushed page shows; nil follows the tabs' filter.
  private let hostId: String?
  private let pushed: Bool

  init(hostId: String? = nil, pushed: Bool = false) {
    self.hostId = hostId
    self.pushed = pushed
  }

  private var hosts: [HostModel] {
    if pushed { return hostId.flatMap(app.host).map { [$0] } ?? app.hosts }
    return app.hostFilter.flatMap(app.host).map { [$0] } ?? app.hosts
  }

  private var live: [HostModel] { hosts.filter { $0.state.isConnected } }

  /// The tab's own top bar, which needs the solid ground under it.
  private var ownBar: Bool { !pushed && !inSplitLayout }

  var body: some View {
    WithPerceptionTracking {
      let hosts = hosts
      let names = UsageNames(hosts: hosts)
      ScrollView {
        // 改为懒加载容器，避免首次切入 Usage Tab 同步构造全部图表与热力图造成首帧冻结。
        LazyVStack(alignment: .leading, spacing: 0) {
          if !pushed, inSplitLayout {
            HostFilterChips().padding(.horizontal, 20).padding(.top, 8)
          }
          if hosts.isEmpty {
            KettuContentUnavailableView(
              "No computer yet", image: .computer,
              description: Text("Usage shows here once a computer is added.")
            )
            .padding(.top, 60)
          } else {
            content(hosts, names: names)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 24)
      }
      .modifier(UsageScrollPositionModifier(scrollToY: $scrollToY))
      .kettuOnScrollGeometryChange(for: Bool.self) {
        $0.contentOffset.y + $0.contentInsets.top > 4
      } action: { _, now in
        scrolled = now
      }
      .overlay(alignment: .top) {
        if ownBar { TopBarGround(shown: scrolled) }
      }
      .listGround()
      .modifier(
        UsageBars(
          pushed: pushed, host: pushed && hosts.count == 1 ? hosts.first : nil,
          busy: model.readingLimits || model.syncing
        ) {
          Task { await model.refresh(live) }
        }
      )
      .overlay(alignment: .bottom) {
        if let notice {
          ToastPill(icon: .check, text: Text(verbatim: notice))
            .padding(.bottom, 90)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: notice) {
              kettuAnnounce(notice)
              try? await Task.sleep(for: .seconds(4))
              withAnimation { self.notice = nil }
            }
        }
      }
      .task(id: hosts.map { "\($0.id)/\($0.state.isConnected)" }) { await model.open(hosts) }
      #if DEBUG
        .task { await stage() }
      #endif
      .kettuOnChange(of: model.range) { reload() }
      .kettuOnChange(of: model.scope) { reload() }
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
        // Today, and the heatmap that ends on it, move on.
        reload()
      }
      .sheet(isPresented: $model.choosingRange) {
        UsageRangeSheet(model: model)
      }
      .sheet(isPresented: $model.filtering) {
        UsageFilterSheet(model: model, hosts: hosts, names: names)
      }
      .sheet(item: $spending) { request in
        UsageResetSheet(card: request.card, title: request.title) { message in
          withAnimation { notice = message }
        }
      }
    }
  }

  private func reload() {
    model.load(hosts)
  }

  #if DEBUG
    /// Sets the gallery's page up as a frame shows it, once its computers have answered.
    private func stage() async {
      guard UsageGallery.isOn, let stage = UsageGallery.stage else { return }
      try? await Task.sleep(for: .seconds(2.5))
      let cards = PlanCard.cards(app.hosts, readings: app.planReadings).cards
      switch stage {
      case "scrolled": scrollToY = 560
      case "charts": scrollToY = 1095
      case "range": model.choosingRange = true
      case "filters": model.filtering = true
      case "spend":
        if let card = cards.first(where: { $0.resets?.spendable == true }) {
          spending = ResetRequest(card: card, title: PlanCard.title(card, among: cards))
        }
      case "account", "reset", "reset-failed", "reset-done":
        let harness = stage == "account" ? "claude-code" : "codex"
        if let card = cards.first(where: { $0.agentId == harness }) {
          app.open(.planLimits(hostId: card.hostId, card: card.id))
        }
      default: break
      }
    }
  #endif

  @ViewBuilder private func content(_ hosts: [HostModel], names: UsageNames) -> some View {
    let cards = PlanCard.cards(hosts, readings: app.planReadings, used: model.used, reads: model.limitReads)
    UsageHello(model: model, hosts: hosts, cards: cards.cards)
    ForEach(hosts.filter { !$0.state.isConnected }) { host in
      UsageHostLine(
        host: host,
        text: UsagePageModel.saved[host.id].map {
          Text("is offline · as read \(UsageFormat.readAt($0.readAt.timeIntervalSince1970 * 1000))")
        } ?? Text("is offline · its usage shows once it is back"))
    }
    ForEach(hosts.filter { $0.state.isConnected && model.late.contains($0.id) }) { host in
      UsageHostLine(host: host, text: Text("has not answered yet"))
    }
    notices(hosts, names: names)
    PlanLimitsSection(cards: cards.cards, unreported: cards.unreported) { card in
      spending = ResetRequest(card: card, title: PlanCard.title(card, among: cards.cards))
    }
    if model.page != nil || !live.isEmpty {
      UsageRangeRow(model: model)
        .padding(.horizontal, 16)
        .padding(.top, 22)
      UsageFilterLine(model: model, names: names)
        .padding(.horizontal, 20)
        .padding(.top, 10)
      if let page = model.page {
        dashboard(page, names: names)
      } else if model.loading {
        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
      }
      UsageFooter(model: model)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }
  }

  @ViewBuilder private func notices(_ hosts: [HostModel], names: UsageNames) -> some View {
    if let status = model.status, status.unavailable {
      UsageNotice(
        text: Text(
          "The usage database on \(names.place) can't be read. Restart Kettu there; if it still can't, report the problem."
        ))
    } else if let error = model.error {
      UsageNotice(
        text: model.page == nil
          ? Text("The usage could not be read: \(error)")
          : Text("The usage could not be read. The figures below are the last ones read."),
        action: ("Try again", { reload() }))
    }
    if let scanning = model.status?.scanning, scanning.bytes > 0 {
      UsageImporting(progress: scanning, logs: model.status?.logs ?? [], names: names)
    }
  }

  @ViewBuilder private func dashboard(_ page: UsagePage, names: UsageNames) -> some View {
    let days = page.days(agent: model.agent)
    if page.summary.days.isEmpty && page.summary.first == nil {
      UsageEmpty(names: names, fromComputer: model.status?.fromComputer == true)
    } else {
      Group {
        OverviewCard(model: model, page: page, days: days)
        TrendCard(model: model, page: page, days: days, names: names)
        BreakdownCard(model: model, page: page, names: names)
        TimeOfDayCard(model: model, page: page)
        HeatmapCard(model: model, page: page, days: days)
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)
    }
  }
}

/// A reset credit to spend, from a card.
struct ResetRequest: Identifiable {
  let id = UUID()
  let card: PlanCard
  let title: String
}

/// The page's bars: the tabs' own top bar on the tab's root, with Refresh before search; a
/// navigation bar with the computer under the title when pushed, and on iPad.
private struct UsageBars: ViewModifier {
  let pushed: Bool
  let host: HostModel?
  /// Reading the limits or syncing the logs.
  let busy: Bool
  let refresh: () -> Void
  @Environment(\.inSplitLayout) private var inSplitLayout

  func body(content: Content) -> some View {
    WithPerceptionTracking {
      if pushed {
        content
          .kettuNavigationTitle(Text("Usage"), subtitle: host?.displayName)
          .navigationBarTitleDisplayMode(.inline)
          .kettuToolbarVisibility(.hidden, for: .tabBar)
          .toolbar { ToolbarItem(placement: .topBarTrailing) { barButton } }
      } else if inSplitLayout {
        content
          .navigationTitle("Usage")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            AccountToolbarItem()
            ToolbarItem(placement: .topBarTrailing) { barButton }
          }
      } else {
        content.tabTopBar {
          GlassButton(action: refresh) { face }
            .disabled(busy)
            .accessibilityLabel("Refresh")
            .accessibilityHint("Reads the plan limits again and syncs the agents' logs")
        }
      }
    }
  }

  private var barButton: some View {
    Button(action: refresh) { face }
      .disabled(busy)
      .accessibilityLabel("Refresh")
      .accessibilityHint("Reads the plan limits again and syncs the agents' logs")
  }

  @ViewBuilder private var face: some View {
    if busy {
      ProgressView().controlSize(.small)
    } else {
      Image(icon: .refresh).font(Typography.icon(20))
    }
  }
}

/// The names of what the computers shown report: an agent's is the first computer's that has it.
struct UsageNames {
  let hosts: [HostModel]

  /// Every agent, in the computers' own order.
  var order: [String] {
    var seen: Set<String> = []
    return hosts.flatMap { $0.agents.map(\.id) }.filter { seen.insert($0).inserted }
  }

  func agentName(_ id: String) -> String {
    (hosts.first { host in host.agents.contains { $0.id == id } } ?? hosts.first)?.agentName(id) ?? id
  }

  func projectName(_ path: String) -> String {
    (hosts.first { host in host.projects.contains { $0.path == path } } ?? hosts.first)?.projectName(path) ?? path
  }

  /// The computer by its name, or how many they are.
  var place: String {
    hosts.count == 1 ? hosts[0].displayName : String(localized: "\(hosts.count) computers")
  }
}

/// The tab's opening sentence: today's tokens, and the fullest week of the accounts shown.
private struct UsageHello: View {
  let model: UsagePageModel
  let hosts: [HostModel]
  let cards: [PlanCard]
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used

  var body: some View {
    WithPerceptionTracking {
      let totals = hosts.compactMap { model.todayTotal($0.id) }
      let tokens = totals.reduce(0) { $0 + $1.total }
      TabHello(title: title(totals: totals, tokens: tokens)) {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          if let fullest = fullest(now: context.date.timeIntervalSince1970 * 1000) {
            HStack(spacing: 5) {
              AgentMark(fullest.card.agentId, size: 16)
              Group {
                if displayMode == .left {
                  Text(LocalizedStringResource("Plan limit hello left", defaultValue: "\(fullest.title) has"))
                } else {
                  Text("\(fullest.title) is at")
                }
              }
              .lineLimit(1)
              LimitRing(window: fullest.window, size: 15, showRemaining: displayMode.showsRemaining)
              Text(fullest.window.limit.sentence(fullest.window.shownPercent(in: displayMode), mode: displayMode))
                .fontWeight(.medium)
                .foregroundStyle(Palette.ink)
                .fixedSize()
            }
            .accessibilityElement(children: .combine)
          }
        }
      }
      .padding(.top, 6)
    }
  }

  private func title(totals: [UsageTotal], tokens: Int) -> Text {
    if totals.isEmpty {
      return hosts.contains(where: { $0.state.isConnected })
        ? Text("Reading today's usage…").foregroundColor(Palette.ink3)
        : Text("No computer is online").foregroundColor(Palette.ink3)
    }
    return tokens == 0 ? Text("Nothing used today") : Text("\(UsageFormat.count(tokens)) tokens today")
  }

  /// The fullest week of any account shown, a used-up one first; else the fullest window of any
  /// length when none reports a week.
  private func fullest(now: Double) -> (card: PlanCard, title: String, window: CardWindow)? {
    let week = 7 * 86_400_000.0
    func pick(_ window: (PlanCard) -> CardWindow?) -> (card: PlanCard, title: String, window: CardWindow)? {
      cards.compactMap { card in window(card).map { (card, PlanCard.title(card, among: cards), $0) } }
        .max { a, b in a.window.reached != b.window.reached ? !a.window.reached : a.window.percent < b.window.percent }
    }
    return pick { $0.limits.tightest(now: now, length: week) } ?? pick { $0.limits.tightest(now: now) }
  }
}

/// A line under the greeting about one computer: its system's logo, its name and what is wrong.
private struct UsageHostLine: View {
  let host: HostModel
  let text: Text

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 7) {
        HostIcon(host.info, size: 13, relativeTo: .footnote)
        Text(verbatim: host.displayName).fontWeight(.medium).foregroundStyle(Palette.ink2).fixedSize()
        text.lineLimit(1)
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 10)
      .accessibilityElement(children: .combine)
    }
  }
}

/// The figures read for one range and source, with the days they were read for.
struct UsagePage {
  var calendar: UsageCalendar
  var today: Double
  /// The day starts the summary's `day` indexes into, plus the end of the last day.
  var starts: [Double]
  var range: DayRange
  var summary: UsageSummary
  /// A one-day range's sums per hour, for its trend.
  var hours: (starts: [Double], summary: UsageSummary)?
  /// The days the summary's hours of the day cover: the range, or the last 30 days for one day.
  var clock: DayRange

  func days(agent: String?) -> [DayTotal] {
    calendar.dayTotals(summary, starts: starts, agent: agent)
  }

  /// A one-day range's hours, each with its sums.
  func hourTotals(agent: String?) -> [DayTotal]? {
    hours.map { calendar.dayTotals($0.summary, starts: $0.starts, agent: agent) }
  }
}

/// The page's filters and figures; the filters last while the app runs, as on the desktop. Each
/// computer keeps its own usage, so the page reads every one shown and adds the answers up.
@Perceptible
final class UsagePageModel {
  struct Filters {
    var range = UsageRange.days(1)
    var agent: String?
    var scope = UsageScope.computer
    var metric = UsageMetric.tokens
  }

  /// What this device last read of a host, shown while the host is offline.
  struct Saved {
    var page: UsagePage
    var status: UsageStatus?
    var readAt: Date
  }

  /// A host's tokens on the day they were read for.
  struct Today {
    var day: Double
    var total: UsageTotal
  }

  /// How the page's own read of an agent's plan limits goes.
  enum LimitRead { case reading, failed }

  @PerceptionIgnored private static var kept = Filters()
  @PerceptionIgnored static var saved: [String: Saved] = [:]
  /// Each host's tokens today, kept while the app runs.
  @PerceptionIgnored static var todayKept: [String: Today] = [:]
  /// When opening the page last asked each host's agents for their plan limits.
  @PerceptionIgnored private static var limitsAsked: [String: Date] = [:]
  /// How long a host's read may take before the page says the host has not answered.
  private static let patience = Duration.seconds(5)

  /// Opens Usage next with only this agent's figures, as an account's page does.
  static func show(agent: String?) { kept.agent = agent }

  var range: UsageRange {
    didSet {
      Self.kept.range = range
      selected = nil
    }
  }
  var agent: String? {
    didSet {
      Self.kept.agent = agent
      selected = nil
    }
  }
  var scope: UsageScope { didSet { Self.kept.scope = scope } }
  var metric: UsageMetric { didSet { Self.kept.metric = metric } }
  /// The trend's picked bar, by its first moment.
  var selected: Double?
  var choosingRange = false
  var filtering = false
  /// The figures of the hosts shown, added up.
  private(set) var page: UsagePage?
  private(set) var status: UsageStatus?
  private(set) var loading = false
  private(set) var syncing = false
  private(set) var error: String?
  private(set) var syncError: String?
  /// By `PlanCard.readKey`.
  private(set) var limitReads: [String: LimitRead] = [:]
  /// Each host's agents with usage, by the host's id.
  private(set) var used: [String: [String]] = [:]
  private(set) var today = UsagePageModel.todayKept
  /// The hosts whose read has gone unanswered for a while.
  private(set) var late: Set<String> = []

  @PerceptionIgnored private var pages: [String: UsagePage] = [:]
  @PerceptionIgnored private var statuses: [String: UsageStatus] = [:]
  /// The hosts the page shows, as it last opened or read them.
  @PerceptionIgnored private var hosts: [HostModel] = []
  /// Per host: the read under way, and whether it is to read again once it ends because the filters
  /// or the host's usage changed meanwhile. A host has one read at a time, so no burst of changes
  /// can make the page ask a host more than once more.
  @PerceptionIgnored private var readers: [String: Task<Void, Never>] = [:]
  @PerceptionIgnored private var stale: Set<String> = []
  /// Per host: what its last read failed with.
  @PerceptionIgnored private var failures: [String: String] = [:]
  /// Per host: the range catching up last read it for, so it does so once per range.
  @PerceptionIgnored private var caughtUp: [String: DayRange] = [:]
  /// The host read last, whose range the page shows.
  @PerceptionIgnored private var latest: String?
  @PerceptionIgnored private var syncs: Set<String> = []

  init() {
    range = Self.kept.range
    agent = Self.kept.agent
    scope = Self.kept.scope
    metric = Self.kept.metric
  }

  var readingLimits: Bool { limitReads.values.contains(.reading) }

  /// The filters set apart from the page's defaults: an agent, Only Kettu and a metric other than
  /// tokens.
  var filterCount: Int {
    (agent == nil ? 0 : 1) + (scope == .computer || status?.fromComputer != true ? 0 : 1) + (metric == .tokens ? 0 : 1)
  }

  /// A host's tokens today, when they were read today.
  func todayTotal(_ hostId: String) -> UsageTotal? {
    let calendar = UsageCalendar()
    guard let kept = today[hostId], kept.day == calendar.day(of: Date.now.timeIntervalSince1970 * 1000) else {
      return nil
    }
    return kept.total
  }

  /// Shows what was last read of the hosts, then reads those online again and follows their
  /// changes while the page shows. Each host is read on its own, so one that is slow or silent
  /// holds back only its own figures.
  func open(_ hosts: [HostModel]) async {
    self.hosts = hosts
    pages = [:]
    statuses = [:]
    failures = [:]
    caughtUp = [:]
    latest = nil
    for host in hosts {
      pages[host.id] = Self.saved[host.id]?.page
      statuses[host.id] = Self.saved[host.id]?.status
    }
    show()
    selected = nil
    let live = hosts.filter { $0.state.isConnected }
    guard !live.isEmpty else { return }
    // The page opens again each time a connection comes or goes; the limits are not asked each time.
    let due = live.filter { host in Self.limitsAsked[host.id].map { Date.now.timeIntervalSince($0) > 60 } ?? true }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.readLimits(opening: due) }
      for host in live {
        group.addTask { await self.start(host) }
        group.addTask { await self.follow(host) }
      }
    }
  }

  /// A host's first reads, then its agents' logs synced.
  private func start(_ host: HostModel) async {
    read(host)
    async let state: Void = readStatus(host)
    async let today: Void = readToday(host)
    _ = await (state, today)
    await sync(host)
  }

  private func follow(_ host: HostModel) async {
    for await event in host.events() {
      // A closed page's stream still hands over what it holds; none of it is read.
      guard !Task.isCancelled else { return }
      switch event["type"]?.stringValue {
      case "usage.changed":
        read(host)
        await readToday(host)
      case "usage.status":
        statuses[host.id] = try? (event["status"] ?? .null).decode()
        keep(host)
        merge()
      default: break
      }
    }
  }

  /// Refresh: the plan limits read again and the agents' logs synced now.
  func refresh(_ hosts: [HostModel]) async {
    let live = hosts.filter { $0.state.isConnected }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.readLimits(live) }
      for host in live {
        group.addTask {
          await self.sync(host)
          await MainActor.run { self.read(host) }
          await self.readToday(host)
        }
      }
    }
  }

  private func readStatus(_ host: HostModel) async {
    guard let status = try? await host.client.usageStatus() else { return }
    statuses[host.id] = status
    keep(host)
    merge()
  }

  private func readLimits(opening hosts: [HostModel]) async {
    await readLimits(hosts)
    guard !Task.isCancelled else { return }
    for host in hosts { Self.limitsAsked[host.id] = .now }
  }

  /// Asks for the plan limits' current use; they arrive in the agents' status. An account is read
  /// once, through the first of its computers that manages to, an agent that runs before one only
  /// installed; what cannot be told to be one account is read on each computer.
  private func readLimits(_ hosts: [HostModel]) async {
    var own: [(key: String, client: HostClient, agentId: String)] = []
    var accounts: [(key: String, through: [(running: Bool, client: HostClient, agentId: String)])] = []
    for host in hosts {
      for agent in host.agents.listedAgents {
        if agent.providers != nil {
          own.append((PlanCard.readKey(host.id, agent.id), host.client, agent.id))
        } else if let account = agent.accountKey, agent.state == "ready" || agent.state == "available",
          !agent.limits.isEmpty || agent.capabilities?.reports == true
        {
          let key = PlanCard.accountPrefix + account
          let way = (running: agent.state == "ready", client: host.client, agentId: agent.id)
          if let index = accounts.firstIndex(where: { $0.key == key }) {
            accounts[index].through.append(way)
          } else {
            accounts.append((key, [way]))
          }
        } else if agent.state == "ready" && !agent.limits.isEmpty {
          own.append((PlanCard.readKey(host.id, agent.id), host.client, agent.id))
        }
      }
    }
    await withTaskGroup(of: (String, Bool).self) { group in
      for read in own {
        limitReads[read.key] = .reading
        group.addTask { (read.key, (try? await read.client.refreshLimits(read.agentId)) != nil) }
      }
      for account in accounts {
        limitReads[account.key] = .reading
        let ways = account.through.filter(\.running) + account.through.filter { !$0.running }
        group.addTask {
          for way in ways where !Task.isCancelled {
            if (try? await way.client.refreshLimits(way.agentId)) != nil { return (account.key, true) }
          }
          return (account.key, false)
        }
      }
      for await (key, ok) in group { limitReads[key] = ok || Task.isCancelled ? nil : .failed }
    }
  }

  /// Reads today's tokens of the hosts not read yet today, as the filters list them.
  func readToday(of hosts: [HostModel]) async {
    await withTaskGroup(of: Void.self) { group in
      for host in hosts where todayTotal(host.id) == nil {
        group.addTask { await self.readToday(host) }
      }
    }
  }

  private func readToday(_ host: HostModel) async {
    let calendar = UsageCalendar()
    let today = calendar.day(of: Date.now.timeIntervalSince1970 * 1000)
    guard let total = try? await host.client.usageTotal(from: today, to: calendar.add(days: 1, to: today)) else {
      return
    }
    Self.todayKept[host.id] = Today(day: today, total: total)
    self.today[host.id] = Today(day: today, total: total)
  }

  /// Reads the figures for the filters from the hosts online.
  func load(_ hosts: [HostModel]) {
    self.hosts = hosts
    caughtUp = [:]
    for host in hosts where host.state.isConnected { read(host) }
  }

  /// Reads a host's figures for the filters: at once when none is under way, otherwise once more
  /// after the one under way, with the filters of then.
  private func read(_ host: HostModel) {
    guard host.state.isConnected else { return }
    guard readers[host.id] == nil else {
      stale.insert(host.id)
      return
    }
    loading = true
    readers[host.id] = Task {
      repeat {
        stale.remove(host.id)
        await readOnce(host)
      } while stale.contains(host.id) && host.state.isConnected
      readers[host.id] = nil
      loading = !readers.isEmpty
      catchUp()
    }
  }

  /// All time starts at the first day with usage on any host, so a host read before another moved
  /// it reads again, once for each range it is behind. A host still being read is left to its read.
  private func catchUp() {
    let calendar = UsageCalendar()
    let wanted = calendar.range(
      range, today: calendar.day(of: Date.now.timeIntervalSince1970 * 1000), first: earliest)
    for host in hosts
    where host.state.isConnected && readers[host.id] == nil && failures[host.id] == nil
      && caughtUp[host.id] != wanted && pages[host.id].map({ $0.range != wanted }) == true
    {
      caughtUp[host.id] = wanted
      read(host)
    }
  }

  /// Reads one host's figures for the filters and shows them as soon as they are here. An answer
  /// to filters changed meanwhile is dropped and the host read again.
  private func readOnce(_ host: HostModel) async {
    let waiting = Task {
      try? await Task.sleep(for: Self.patience)
      if !Task.isCancelled { late.insert(host.id) }
    }
    defer {
      waiting.cancel()
      late.remove(host.id)
    }
    let calendar = UsageCalendar()
    let today = calendar.day(of: Date.now.timeIntervalSince1970 * 1000)
    let choice = range
    let scope = scope
    let client = host.client
    var first = earliest
    let current = { choice == self.range && scope == self.scope }
    do {
      for pass in 0..<2 {
        let range = calendar.range(choice, today: today, first: first)
        let heat = calendar.heatmapRange(today: today)
        // The heatmap always shows the last 53 weeks, whatever the range.
        let starts = calendar.dayStarts(DayRange(from: min(range.from, heat.from), to: max(range.to, heat.to)))
        let clock = calendar.clockRange(range)
        let summary = try await client.usageSummary(
          dayStarts: starts, from: range.from, to: range.to, scope: scope,
          clock: ClockRequest(
            from: clock.from, to: clock.to, zones: calendar.clockZones(from: clock.from, to: clock.to)))
        guard current() else {
          stale.insert(host.id)
          return
        }
        // This host's first day with usage is known only from its answer.
        let known = [first, summary.first].compactMap(\.self).min()
        if pass == 0, calendar.range(choice, today: today, first: known).from != range.from {
          first = known
          continue
        }
        var hours: (starts: [Double], summary: UsageSummary)?
        if calendar.isOneDay(range) {
          let hourStarts = calendar.hourStarts(range)
          let byHour = try? await client.usageSummary(
            dayStarts: hourStarts, from: range.from, to: range.to, scope: scope)
          guard current() else {
            stale.insert(host.id)
            return
          }
          hours = byHour.map { (hourStarts, $0) }
        }
        pages[host.id] = UsagePage(
          calendar: calendar, today: today, starts: starts, range: range, summary: summary, hours: hours,
          clock: clock)
        failures[host.id] = nil
        latest = host.id
        keep(host)
        show()
        return
      }
    } catch {
      guard current() else {
        stale.insert(host.id)
        return
      }
      failures[host.id] = error.localizedDescription
      show()
    }
  }

  private func sync(_ host: HostModel) async {
    guard host.state.isConnected, statuses[host.id]?.fromComputer == true, !syncs.contains(host.id) else { return }
    if syncs.isEmpty { syncError = nil }
    syncs.insert(host.id)
    syncing = true
    defer {
      syncs.remove(host.id)
      syncing = !syncs.isEmpty
    }
    do { try await host.client.syncUsage() } catch {
      if !Task.isCancelled { syncError = error.localizedDescription }
    }
    await readStatus(host)
  }

  private func keep(_ host: HostModel) {
    guard let page = pages[host.id] else { return }
    Self.saved[host.id] = Saved(page: page, status: statuses[host.id], readAt: .now)
  }

  private var earliest: Double? { pages.values.compactMap(\.summary.first).min() }

  /// The figures added up, and the failure when no host online could be read.
  private func show() {
    merge()
    let live = hosts.filter { $0.state.isConnected }
    error = live.allSatisfy { failures[$0.id] != nil } ? live.compactMap { failures[$0.id] }.first : nil
  }

  /// Adds up the hosts' pages that cover the same days: those just read, and an offline host's
  /// when it was last read for the same range.
  private func merge() {
    let found = hosts.compactMap { pages[$0.id] }
    let used = pages.mapValues(\.summary.agents)
    if used != self.used { self.used = used }
    let online = hosts.filter { $0.state.isConnected && pages[$0.id] != nil }
    let fresh = (online.first { $0.id == latest } ?? online.first).flatMap { pages[$0.id] }
    if var merged = fresh ?? found.first {
      let same = found.filter {
        $0.starts == merged.starts && $0.range == merged.range && $0.hours?.starts == merged.hours?.starts
      }
      merged.summary = Self.sum(same.map(\.summary))
      if let hours = merged.hours { merged.hours = (hours.starts, Self.sum(same.compactMap { $0.hours?.summary })) }
      page = merged
    } else {
      page = nil
    }
    let list = hosts.compactMap { statuses[$0.id] }
    status =
      list.count < 2
      ? list.first
      : UsageStatus(
        fromComputer: list.contains(where: \.fromComputer), scanning: list.compactMap(\.scanning).first,
        recordSince: list.compactMap(\.recordSince).min(), logs: list.flatMap(\.logs),
        unavailable: list.allSatisfy(\.unavailable))
  }

  /// Several hosts' rows as one summary; the page's sums add rows of the same day, agent, model
  /// or project together.
  private static func sum(_ list: [UsageSummary]) -> UsageSummary {
    var seen: Set<String> = []
    return UsageSummary(
      days: list.flatMap(\.days), clock: list.flatMap(\.clock), models: list.flatMap(\.models),
      projects: list.flatMap(\.projects),
      sources: list.reduce(into: [:]) { $0.merge($1.sources) { first, _ in first } },
      first: list.compactMap(\.first).min(), agents: list.flatMap(\.agents).filter { seen.insert($0).inserted },
      pricesAsOf: list.map(\.pricesAsOf).max() ?? "")
  }
}

/// A line above the figures: what went wrong, and how to try again.
struct UsageNotice: View {
  let text: Text
  var action: (LocalizedStringKey, () -> Void)?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
      text.font(.footnote).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      if let action {
        Button(action.0, action: action.1).buttonStyle(.secondary(.small, pill: true))
      }
    }
    .padding(14)
    .kitCard(padding: nil)
    .padding(.horizontal, 16)
    .padding(.top, 12)
  }
}

/// The first read of the agents' logs: how far it has come, and from when each agent's go back.
private struct UsageImporting: View {
  let progress: ScanProgress
  let logs: [UsageLogStatus]
  let names: UsageNames

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Reading the agents' logs: \(progress.doneFiles) of \(progress.files) files")
        .font(.footnote.weight(.semibold))
      ProgressView(value: Double(progress.doneBytes), total: Double(max(progress.bytes, 1)))
      Text(since).font(.caption).foregroundStyle(Palette.ink2)
    }
    .kitCard()
    .padding(.horizontal, 16)
    .padding(.top, 12)
  }

  private var since: String {
    let found = logs.compactMap { log in log.first.map { (names.agentName(log.agentId), $0) } }
    guard let earliest = found.map(\.1).min() else {
      return String(localized: "The page fills in as the logs are read.")
    }
    let agentNames = found.map(\.0).formatted(.list(type: .and))
    return String(localized: "\(agentNames), since \(UsageFormat.day(earliest)). The page fills in as the logs are read.")
  }
}

/// Nothing recorded yet on the host.
private struct UsageEmpty: View {
  let names: UsageNames
  let fromComputer: Bool

  var body: some View {
    KettuContentUnavailableView {
      Label("No usage yet", icon: .chart)
    } description: {
      if fromComputer {
        Text("Kettu counts the tokens of every turn it runs on \(names.place) from now on.")
      } else {
        Text(
          "Kettu counts the tokens of every turn it runs on \(names.place) from now on. To include what the agents used before, and in a terminal, turn on Usage on this computer in Kettu's settings on \(names.place)."
        )
      }
    }
    .padding(.vertical, 24)
  }
}

private struct UsageScrollPositionModifier: ViewModifier {
  @Binding var scrollToY: CGFloat?

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18.0, *) {
      content.modifier(IOS18UsageScrollPosition(scrollToY: $scrollToY))
    } else {
      content
    }
  }
}

@available(iOS 18.0, *)
private struct IOS18UsageScrollPosition: ViewModifier {
  @Binding var scrollToY: CGFloat?
  @State private var position = ScrollPosition(edge: .top)

  func body(content: Content) -> some View {
    content
      .scrollPosition($position)
      .kettuOnChange(of: scrollToY) { _, y in
        guard let y else { return }
        withAnimation { position.scrollTo(y: y) }
        scrollToY = nil
      }
  }
}

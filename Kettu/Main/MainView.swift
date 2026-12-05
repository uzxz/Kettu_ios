import KettuKit
import SwiftUI

/// The iPhone's tabs and the iPad sidebar's sections. You is pushed from the account's picture,
/// with the computers under it.
enum AppSection: Hashable, CaseIterable {
  case sessions, bots, artifacts, usage
}

/// A page any section's stack can push.
enum AppRoute: Hashable {
  case session(SessionRef)
  /// A session's side-panel page (files, changes, sub-sessions, board, etc.) pushed on the root stack.
  case sessionPanel(SessionRef, SessionPanel)
  /// A workflow task's page.
  case task(TaskRef)
  /// A Bot's main coordinator conversation.
  case bot(BotRef)
  /// All Bots across connected computers (pushed from `You → Bots` or a host page).
  case bots(hostId: String?)
  /// The document a task's round handed in, to read and review over the task's page.
  case taskDocument(TaskRef, roundId: String)
  case search
  /// Every task and session with something to say, on every computer.
  case overview
  /// A row of the Overview's Inbox in full.
  case overviewDetail(hostId: String, parentId: String)
  case newSession(NewSessionTarget)
  /// Reporting a problem from this iPhone; ticks its crash report when opened from the notice.
  case phoneReport(crash: Bool)
  /// New sub-session, under that session.
  case newSubSession(SessionRef)
  case hosts
  /// Adding a computer: the account's, by a code or a link, or over SSH.
  case addComputer
  case host(String)
  /// The computers kept for another account than the one signed in now.
  case otherAccountHosts
  /// Every project on a computer.
  case hostProjects(String)
  case hostSessions(String, filter: HostSessionFilter)
  case hostSettings(String)
  /// A host's archived sessions.
  case archivedSessions(String)
  /// A page under a host's Manage.
  case manage(String, HostPage)
  /// What a host notifies this device about.
  case hostNotifications(String)
  /// A host's load, live while the page shows.
  case hostLoad(String)
  /// A project on a host, with what the desktop's project menu does.
  case project(hostId: String, path: String)
  case routines(hostId: String?)
  /// A single routine's page pushed directly from a session entry.
  case routine(hostId: String, routineId: String)
  case usage(hostId: String?)
  /// One account's plan limits: an agent, or an OpenCode provider as `agentId:providerId`.
  case planLimits(hostId: String, card: String)
  /// A host's Marketplace, open on a tab.
  case marketplace(hostId: String, tab: MarketTab)
  /// A library MCP server's page in a host's Marketplace.
  case mcpServer(hostId: String, serverId: String)
  /// A workflow's page in a host's Marketplace.
  case workflow(hostId: String, workflowId: String)
  /// An artifact, opening one of its sheets when it says.
  case artifact(hostId: String, id: String, sheet: ViewerSheet?)
  /// You, from the account's picture.
  case settings
  /// A page under You.
  case you(YouPage)
  case language
}

/// The tabs on iPhone, each with its own stack; on iPad the sections and the session list in a
/// sidebar beside the page, with New session as a sheet.
struct MainView: View {
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  var body: some View {
    WithPerceptionTracking {
      @Perception.Bindable var app = app
      Group {
        if sizeClass == .regular {
          SplitMain().environment(\.inSplitLayout, true)
        } else {
          TabsMain()
        }
      }
      .overlay(alignment: .bottom) {
        if CrashReports.shared.notice && app.toast == nil
          && (app.paths[app.regular ? .sessions : app.section]?.isEmpty ?? true)
        {
          CrashNotice()
            .padding(.horizontal, 16)
            .padding(.bottom, sizeClass == .regular ? 24 : 64)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.kettuSnappy, value: CrashReports.shared.notice)
      .overlay(alignment: .bottom) {
        if let toast = app.toast {
          ToastView(toast: toast) { app.toast = nil }
            .padding(.bottom, 96)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
      }
      .animation(.kettuSnappy, value: app.toast?.id)
      .allowsHitTesting(!app.computerMenu.blocksBackground)
      .overlay { ComputerMenuLayer() }
      .kettuOnChange(of: computerMenuDismissKey) { app.computerMenu.close() }
      .sheet(item: $app.newSession) { target in
        NewSessionView(target: target)
      }
      .pairingRequestSheet(app.pairingRequests)
      .fullScreenCover(item: $app.pairing) { request in
        WithPerceptionTracking {
          PairingView(app: app, link: request.link) { app.pairing = nil }
        }
      }
      .onOpenURL { app.handle($0, regular: sizeClass == .regular) }
      .kettuOnChange(of: app.openedPairing?.id, initial: true) { showOpenedPairing() }
      .kettuOnChange(of: app.lock.locked) { showOpenedPairing() }
      .kettuOnChange(of: sizeClass, initial: true) {
        let isRegular = sizeClass == .regular
        if app.regular != isRegular { app.regular = isRegular }
      }
      .kettuOnChange(of: sharedKey, initial: true) { openShared() }
      .alert(
        "Something went wrong",
        isPresented: Binding(
          get: { app.hosts.contains { $0.actionError != nil } }, set: { _ in app.hosts.forEach { $0.actionError = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(app.hosts.compactMap(\.actionError).first ?? "")
      }
    }
  }
}

extension MainView {
  /// Tracks every root navigation or presentation change that must dismiss the computer switcher
  /// overlay so it can never remain stranded above a pushed screen, split detail, or modal cover.
  private struct ComputerMenuDismissKey: Equatable {
    let section: AppSection
    let selection: SessionRef?
    let paths: [AppSection: NavigationPath]
    let hasNewSession: Bool
    let hasPairing: Bool
    let regular: Bool
    let locked: Bool
  }

  private var computerMenuDismissKey: ComputerMenuDismissKey {
    ComputerMenuDismissKey(
      section: app.section,
      selection: app.selection,
      paths: app.paths,
      hasNewSession: app.newSession != nil,
      hasPairing: app.pairing != nil,
      regular: sizeClass == .regular,
      locked: app.lock.locked
    )
  }

  /// Changes with each share the inbox hands over.
  private var sharedKey: String? {
    switch app.shared {
    case .session(let ref): "session:\(ref.hostId)/\(ref.sessionId)"
    case .newSession(let share): "new:\(share.id)"
    case nil: nil
    }
  }

  /// Opens the pairing page for a link another app opened, in place of one already open, and
  /// not before Kettu is unlocked.
  private func showOpenedPairing() {
    guard let request = app.openedPairing, !app.lock.locked else { return }
    app.openedPairing = nil
    app.pairing = request
  }

  /// Opens where something shared from another app went: its session, or New session filled in.
  private func openShared() {
    guard let shared = app.shared else { return }
    app.shared = nil
    switch shared {
    case .session(let ref):
      app.section = .sessions
      app.paths[.sessions] = NavigationPath()
      app.open(ref, regular: sizeClass == .regular)
    case .newSession(let share):
      app.startNewSession(
        NewSessionTarget(
          hostId: share.hostId, projectPath: share.projectPath, agentId: share.agentId, draft: share.draft,
          files: share.files))
    }
  }
}

/// The note after Kettu quit unexpectedly, once: Report a problem, or close it.
private struct CrashNotice: View {
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 11) {
        Tile(icon: .alert, tone: .warn, size: .small)
        VStack(alignment: .leading, spacing: 1) {
          Text("Kettu quit unexpectedly last time")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Button("Report a problem") { app.open(.phoneReport(crash: true)) }
            .font(.system(size: 14.5, weight: .medium))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Button {
          CrashReports.shared.closeNotice()
        } label: {
          Image(icon: .close)
            .font(.system(size: 16))
            .foregroundStyle(Palette.ink3)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), fallback: .tray)
    }
  }
}

/// The iPhone's tabs: Sessions, Bots, Artifacts and Usage as line icons, each with its own
/// stack, and New session as the separate round button.
private struct TabsMain: View {
  private enum Choice: Hashable {
    case section(AppSection)
    case newSession
  }

  @Environment(\.appModel) private var app
  @State private var tab = Choice.section(.sessions)
  @State private var startingNewSession = false

  var body: some View {
    WithPerceptionTracking {
      Group {
        if #available(iOS 18.0, *) {
          ios18Tabs
        } else {
          legacyTabs
        }
      }
      // The chosen tab is ink on the selected gray, as in the frames; the pages keep the blue tint.
      .tint(Palette.ink)
      .kettuTabBarMinimizeOnScrollDown()
      .kettuOnChange(of: tab) { old, new in
        switch new {
        case .section(let section):
          app.section = section
          if startingNewSession {
            startingNewSession = false
            app.startNewSession()
          }
        case .newSession:
          // Switching back inside the change itself left the section's stack with the tab bar over
          // its pushed pages and without their top inset, so the tabs go back on the next turn and
          // New session is pushed once they are there.
          startingNewSession = true
          DispatchQueue.main.async { tab = old }
        }
      }
      .kettuOnChange(of: app.section, initial: true) { tab = .section(app.section) }
    }
  }

  @available(iOS 18.0, *)
  private var ios18Tabs: some View {
    TabView(selection: $tab) {
      Tab(value: Choice.section(.sessions)) {
        SectionStack(section: .sessions) { HomeView() }
      } label: {
        Self.icon(.sessions, "Sessions")
      }
      .badge(app.needsYouCount)
      Tab(value: Choice.section(.bots)) {
        SectionStack(section: .bots) { BotsListView(root: true) }
      } label: {
        Self.icon(.bot, "Bots")
      }
      .badge(app.botNeedsYouCount)
      Tab(value: Choice.section(.artifacts)) {
        SectionStack(section: .artifacts) { ArtifactsView() }
      } label: {
        Self.icon(.artifacts, "Artifacts")
      }
      Tab(value: Choice.section(.usage)) {
        SectionStack(section: .usage) { UsageView() }
      } label: {
        Self.icon(.usage, "Usage")
      }
      // New session is the separate round button and never stays chosen.
      Tab(value: Choice.newSession, role: Self.separate) {
        Color.clear
      } label: {
        Self.icon(.newSession, "New session")
      }
    }
  }

  private var legacyTabs: some View {
    TabView(selection: $tab) {
      SectionStack(section: .sessions) { HomeView() }
        .tabItem { Self.icon(.sessions, "Sessions") }
        .tag(Choice.section(.sessions))
        .badge(app.needsYouCount)
      SectionStack(section: .bots) { BotsListView(root: true) }
        .tabItem { Self.icon(.bot, "Bots") }
        .tag(Choice.section(.bots))
        .badge(app.botNeedsYouCount)
      SectionStack(section: .artifacts) { ArtifactsView() }
        .tabItem { Self.icon(.artifacts, "Artifacts") }
        .tag(Choice.section(.artifacts))
      SectionStack(section: .usage) { UsageView() }
        .tabItem { Self.icon(.usage, "Usage") }
        .tag(Choice.section(.usage))
      Color.clear
        .tabItem { Self.icon(.newSession, "New session") }
        .tag(Choice.newSession)
    }
  }

  /// iOS 27+ 用 `.prominent`、iOS 26 用 `.search` 将新建会话拆成独立悬浮圆钮；
  /// iOS 18 底栏不支持分离角色，返回 `nil` 作为常规第 5 个标签触发新建会话。
  @available(iOS 18.0, *)
  private static var separate: TabRole? {
    #if compiler(>=6.4)
      if #available(iOS 27.0, *) {
        return .prominent
      }
    #endif
    if #available(iOS 26.0, *) {
      return .search
    } else {
      return nil
    }
  }

  /// 缓存 5 个 Tab 的模板图标，避免根视图重建时重复构造 UIImage。
  private static var tabIcons: [ImageResource: UIImage] = [:]

  /// A kit icon at the tab bar's size, as a template image so the bar tints it.
  private static func icon(_ icon: ImageResource, _ label: LocalizedStringKey) -> some View {
    let image: UIImage
    if let cached = tabIcons[icon] {
      image = cached
    } else {
      let config = UIImage.SymbolConfiguration(pointSize: 21)
      let built = (UIImage(resource: icon).applyingSymbolConfiguration(config) ?? UIImage(resource: icon))
        .withRenderingMode(.alwaysTemplate)
      tabIcons[icon] = built
      image = built
    }
    return Image(uiImage: image).accessibilityLabel(label)
  }
}

/// A section's navigation stack, with the pages every section can push; a pushed page covers the
/// tab bar.
struct SectionStack<Root: View>: View {
  let section: AppSection
  @ViewBuilder let root: () -> Root
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      NavigationStack(path: Binding(get: { app.paths[section] ?? NavigationPath() }, set: { app.paths[section] = $0 })) {
        root().navigationDestination(for: AppRoute.self) { route in
          RouteView(route: route).kettuToolbarVisibility(.hidden, for: .tabBar)
        }
      }
      .tint(Palette.control)
    }
  }
}

/// The page a route names.
struct RouteView: View {
  let route: AppRoute
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      switch route {
      case .session(let ref):
        if let host = app.host(ref.hostId) { SessionScreen(model: host.session(ref.sessionId)) }
      case .sessionPanel(let ref, let panel):
        if let host = app.host(ref.hostId) { SessionPanelPage(panel: panel, session: host.session(ref.sessionId)) }
      case .task(let ref):
        if let host = app.host(ref.hostId) { TaskScreen(host: host, taskId: ref.taskId) }
      case .bot(let ref):
        if let host = app.host(ref.hostId) { BotChatView(host: host, botId: ref.botId) }
      case .bots(let hostId):
        BotsListView(hostId: hostId)
      case .taskDocument(let ref, let roundId):
        if let host = app.host(ref.hostId) { TaskDocumentScreen(host: host, taskId: ref.taskId, roundId: roundId) }
      case .search: SearchView()
      case .overview: OverviewPage()
      case .overviewDetail(let hostId, let parentId):
        if let host = app.host(hostId) { OverviewDetail(host: host, parentId: parentId) }
      case .newSession(let target): NewSessionView(target: target, pushed: true)
      case .phoneReport(let crash): PhoneReportPage(crash: crash)
      case .newSubSession(let parent):
        if let host = app.host(parent.hostId) { NewSubSessionPage(host: host, parentId: parent.sessionId) }
      case .hosts: HostsView()
      case .addComputer: AddComputerPage()
      case .host(let id):
        // A host of another account opens too, to say so.
        if let host = app.host(id) ?? app.otherAccountHosts.first(where: { $0.id == id }) { HostView(host: host) }
      case .otherAccountHosts: OtherAccountHostsPage()
      case .hostProjects(let id):
        if let host = app.host(id) { HostProjectsPage(host: host) }
      case .hostSessions(let id, let filter): SessionListView(hostId: id, filter: filter)
      case .hostSettings(let id):
        if let host = app.host(id) { HostSettingsPage(host: host) }
      case .archivedSessions(let id):
        if let host = app.host(id) { ArchivedSessionsView(host: host) }
      case .manage(let id, let page):
        if let host = app.host(id) { HostManagePage(host: host, page: page) }
      case .hostNotifications(let id):
        if let host = app.host(id) { HostNotificationsPage(host: host) }
      case .hostLoad(let id):
        if let host = app.host(id) { HostLoadPage(host: host) }
      case .project(let hostId, let path):
        if let host = app.host(hostId) { ProjectPage(host: host, path: path) }
      case .routines(let hostId): RoutinesView(hostId: hostId)
      case .routine(let hostId, let routineId):
        if let host = app.host(hostId) { RoutineRouteView(host: host, routineId: routineId) }
      case .usage(let hostId): UsageView(hostId: hostId, pushed: true)
      case .planLimits(let hostId, let card):
        if let host = app.host(hostId) { UsageAccountPage(host: host, cardId: card) }
      case .marketplace(let hostId, let tab): MarketplaceView(hostId: hostId, tab: tab)
      case .mcpServer(let hostId, let serverId):
        if let host = app.host(hostId) { McpServerRoute(host: host, serverId: serverId) }
      case .workflow(let hostId, let workflowId):
        if let host = app.host(hostId) { WorkflowPage(host: host, workflowId: workflowId) }
      case .artifact(let hostId, let id, let sheet):
        if let host = app.host(hostId) { ArtifactViewer(host: host, id: id, opening: sheet) }
      case .settings: YouView()
      case .you(let page): page.view
      case .language: LanguageView()
      }
    }
  }
}

/// What the iPad's sidebar selects: a section, or a session in its list.
enum SidebarItem: Hashable {
  case section(AppSection)
  case session(SessionRef)
}

/// The iPad: the sections and every session in the sidebar, the page or the session beside it.
private struct SplitMain: View {
  @Environment(\.appModel) private var app
  @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
  @State private var splitFrame: CGRect = .zero
  /// Whether the sidebar column view is currently mounted on screen.
  @State private var sidebarMounted = false
  /// Whether the sidebar's global frame intersects the split container's visible bounds.
  @State private var sidebarInBounds: Bool?

  /// True while the sidebar column is visible beside or over the detail column, so detail-column
  /// root views suppress their duplicate `AccountToolbarItem`.
  private var sidebarVisible: Bool {
    if columnVisibility == .detailOnly { return false }
    guard sidebarMounted else {
      return columnVisibility == .all || columnVisibility == .doubleColumn
    }
    return sidebarInBounds ?? true
  }

  private var selection: Binding<SidebarItem?> {
    Binding {
      app.selection.map(SidebarItem.session) ?? .section(app.section)
    } set: { item in
      let current = app.selection.map(SidebarItem.session) ?? .section(app.section)
      let hasPushedDetail = !(app.paths[.sessions]?.isEmpty ?? true)
      if item == current {
        if hasPushedDetail { app.paths[.sessions] = NavigationPath() }
        return
      }
      if hasPushedDetail { app.paths[.sessions] = NavigationPath() }
      switch item {
      case .session(let ref):
        if app.section != .sessions { app.section = .sessions }
        app.prefetch(ref)
        if app.selection != ref { app.selection = ref }
      case .section(let section):
        if app.section != section { app.section = section }
        if app.selection != nil { app.selection = nil }
      case nil:
        if app.selection != nil { app.selection = nil }
      }
    }
  }

  var body: some View {
    WithPerceptionTracking {
      let containerFrame = splitFrame
      NavigationSplitView(columnVisibility: $columnVisibility) {
        SessionListView(sidebar: selection)
          .onAppear { sidebarMounted = true }
          .onDisappear { sidebarMounted = false }
          .onGeometryChange(for: Bool?.self) { proxy in
            GeometrySafety.splitSidebarIsVisible(
              sidebarFrame: proxy.frame(in: .global),
              containerFrame: containerFrame
            )
          } action: { visible in
            guard let visible, sidebarInBounds != visible else { return }
            sidebarInBounds = visible
          }
      } detail: {
        SectionStack(section: .sessions) { detail }
          .id(app.selection.map { "\($0.hostId)/\($0.sessionId)" } ?? "\(app.section)")
      }
      .environment(\.splitSidebarVisible, sidebarVisible)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        if GeometrySafety.rectChangedMeaningfully(from: splitFrame, to: frame) {
          splitFrame = frame
        }
      }
    }
  }

  @ViewBuilder private var detail: some View {
    if let ref = app.selection, let host = app.host(ref.hostId) {
      SessionScreen(model: host.session(ref.sessionId))
    } else {
      switch app.section {
      case .sessions: HomeView()
      case .bots: BotsListView(root: true)
      case .artifacts: ArtifactsView()
      case .usage: UsageView()
      }
    }
  }
}

extension EnvironmentValues {
  /// True inside `SplitMain` (`NavigationSplitView`), even in columns whose local
  /// `horizontalSizeClass` is overridden to `.compact` (such as the sidebar column or narrow
  /// split detail panes on iPhone Duo's inner screen).
  @Entry var inSplitLayout = false

  /// True while `SplitMain`'s sidebar column is visible alongside or over the detail column.
  /// Detail-column root views hide their `AccountToolbarItem` when this is true so two settings
  /// avatars never appear side by side, and restore it when the sidebar collapses.
  @Entry var splitSidebarVisible = false
}

/// The account avatar shown in regular-width split layout (`SplitMain`), opening You/Settings.
/// On compact screens the tabs' own top bar draws it instead.
struct AccountToolbarItem: ToolbarContent {
  /// Which split column owns this toolbar entry.
  enum Column {
    /// Sidebar column in `SplitMain`: always shown in split layout.
    case sidebar
    /// Detail-column root view in `SplitMain`: shown only while the sidebar is hidden.
    case detail
  }

  var column: Column = .detail
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarVisible) private var splitSidebarVisible

  private var shown: Bool {
    guard inSplitLayout else { return false }
    switch column {
    case .sidebar: return true
    case .detail: return !splitSidebarVisible
    }
  }

  var body: some ToolbarContent {
    if shown {
      ToolbarItem(placement: .topBarLeading) { SettingsButton() }
        .kettuSharedBackgroundHidden()
    }
  }
}

struct SettingsButton: View {
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      Button {
        app.open(.settings)
      } label: {
        let profile = app.account.account?.profile
        AccountAvatar(name: profile?.name ?? profile?.email, url: profile?.avatarURL, size: 38)
          .padding(3)
          .kettuGlass(in: Circle(), interactive: true)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("You")
    }
  }
}

/// New session, for the pages that offer it in their bar.
struct NewSessionButton: View {
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      Button {
        app.startNewSession()
      } label: {
        Image(icon: .plus)
      }
      .accessibilityLabel("New session")
    }
  }
}

/// Search, top-right on the sessions' lists.
struct SearchButton: View {
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      Button {
        app.open(.search)
      } label: {
        Image(icon: .search)
      }
      .accessibilityLabel("Search")
    }
  }
}

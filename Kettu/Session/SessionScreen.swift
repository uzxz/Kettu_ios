import KettuKit
import SwiftUI
import UIKit

/// One session: the title, its plan and the panel in the bar, the conversation, and the composer
/// at the keyboard.
/// Scroll state nothing observes, read and written only in the gesture and end-of-thread callbacks,
/// so a change of scroll phase does not redraw the whole screen.
private final class ScrollTracking {
  var dragging = false
  var phase: KettuScrollPhase = .idle
}

struct SessionScreen: View {
  let model: SessionModel
  /// Optional Bot header configuration when presenting a Bot's main coordinator conversation.
  var botHeader: BotChatHeaderContext? = nil
  /// Optional thumb-zone approval dock for waiting `bot_work` requests of this Bot.
  var botApprovalDock: AnyView? = nil
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarVisible) private var splitSidebarVisible
  @Namespace private var mediaZoom
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The bar's menu that is open over the page: the session's, under the title, or the panel's.
  @State private var menu: BarMenu?
  /// The pull request a reference, the bar or the session menu opened.
  @State private var pullRequest: PullRequestTarget?
  @State private var pluginLink: PluginLinkTarget?
  /// A project file tapped from a link in a reply.
  @State private var openedFile: FileTarget?
  /// An audio file tapped from a link in a reply.
  @State private var openedAudio: AudioSource?
  /// The session menu shows its pull requests in place of its rows.
  @State private var menuPullRequests = false
  /// The session whose worktree Remove worktree asks about.
  @State private var removingWorktree: SessionSummary?
  /// What a copy or a removal just did, for a moment over the composer.
  @State private var toast: MarketToast?
  @State private var panelSummary = PanelSummary()
  /// The host's mobile devices, once the screen has asked what the host can run.
  @State private var devices: MobileDevicesModel?
  @State private var renaming = false
  @State private var deleting = false
  @State private var newTitle = ""
  @FocusState private var titleFocused: Bool
  /// The thread follows new output until the user drags it up, and again once back at the end.
  @State private var following = true
  @State private var followPace = FollowPace()
  @State private var listScroller = ThreadListScroller()
  /// The bottom area's height: the composer, the dock, the reply box or the queue.
  @State private var bottomHeight: CGFloat = 0
  /// Tracks docked keyboard overlap explicitly so dismissed keyboards never leave a stale bottom gap.
  @State private var keyboard = KeyboardInsetObserver()
  /// The latest entry is more than 120 pt below the screen, where the jump button shows. Kept as a
  /// flag so scrolling redraws the screen only when it flips.
  @State private var farFromEnd = false
  /// The scroll phase, in a box nothing observes, so touching, lifting and settling do not redraw the
  /// whole thread each time.
  @State private var scrollState = ScrollTracking()
  /// New content arrived below while the user read further up.
  @State private var newBelow = false
  /// The thread runs under the bar, which then takes a solid ground.
  @State private var underBar = false
  @State private var planOpen = false
  /// Whether the blocks first drawn have risen into place.
  @State private var entered = false
  /// Safe content width and surrounding horizontal safe-area insets for responsive outer-display layout.
  @State private var viewportMeasurement = SessionViewportMeasurement.unmeasured
  /// System vertical bar edge reported by iOS 27.1+ inside this navigation hierarchy.
  @State private var systemVerticalBarEdge: SessionVerticalBarEdge?
  /// This screen's own claim on the session, apart from any other screen showing it.
  @State private var screen = UUID()
  /// The session whose live thread this screen has drawn. The panel and the devices are read only
  /// then, so they do not hold up the thread.
  @State private var drawnLive: String?
  /// How many of the thread's first items are not drawn. A thread shows its latest few at first,
  /// so a long one shows at once, then more each time the top of what is drawn comes into view;
  /// nil until something is drawn above them or after them.
  @State private var hiddenAbove: Int?
  /// The thread `hiddenAbove` counts in, as the model numbers it.
  @State private var windowGeneration = 0
  /// Earlier items are asked for and wait for the scroll to settle, so a fling is not cut short.
  @State private var wantsEarlier = false
  /// The item to hold in place once earlier ones are drawn above it.
  @State private var keptTop: String?
  /// A workflow step's session: its task, read however the session was opened.
  @State private var step: StepSessionModel?
  @State private var outline = SessionOutline()
  @State private var finder = SessionFinder()
  @State private var replyRuns: ReplyRuns?
  @State private var outlineOpen = false
  /// Where the thread is and where the user's messages are in it, for the outline's bar.
  @State private var track = OutlineTrack()
  @State private var outlineHeld = false
  /// The height the outline's list opens at, level with the bar's thumb.
  @State private var outlineAnchor: CGFloat = 0
  /// Active outline/find jump task, cancelled whenever a newer selection arrives.
  @State private var revealTask: Task<Void, Never>?
  @Environment(\.taskBelow) private var taskBelow

  private var summary: SessionSummary? { model.summary }

  /// The session, while its thread on screen is the host's live one.
  private var liveSession: String? { model.thread != nil && model.cachedAt == nil ? model.id : nil }

  private var isStep: Bool { (summary?.origin ?? model.session?.origin) == .task }

  /// Back to a step's task: back down the stack when its page is right under this one.
  private func openTask(_ taskId: String) {
    if taskBelow == taskId { dismiss() } else { app.open(TaskRef(hostId: model.host.id, taskId: taskId)) }
  }

  /// Routes a tapped local file-path link to the media viewer, audio sheet, or project file preview.
  private func openFileLink(_ url: URL) -> Bool {
    guard let rawTarget = LocalFileLink.unwrap(url) else { return false }
    guard let folder = model.folder ?? model.projectPath else {
      toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
      return true
    }
    guard let action = LocalFileLink.classify(rawTarget, projectPath: folder) else { return false }
    switch action {
    case .media(let path, _):
      if let item = MediaItem(path: path, projectPath: folder, sessionId: model.id) {
        model.view(item)
      } else {
        toast = MarketToast(text: String(localized: "Can't open this file link."), ok: false)
      }
    case .audio(let path):
      openedAudio = AudioSource(path: path, projectPath: folder, sessionId: model.id)
    case .projectFile(let relativePath, let line):
      openedFile = FileTarget(path: relativePath, line: line)
    case .unreadable(_, let reason):
      let message: String =
        switch reason {
        case .outsideProject: String(localized: "This file is outside the project.")
        case .traversal, .invalid: String(localized: "Can't open this file link.")
        }
      toast = MarketToast(text: message, ok: false)
    }
    return true
  }

  private var ref: SessionRef { SessionRef(hostId: model.host.id, sessionId: model.id) }

  /// In split layout the selected session sits beside the sidebar, with nothing to go back to.
  private var hasBackButton: Bool { !inSplitLayout || app.selection != ref }

  private func goBack() {
    if inSplitLayout, app.selection == ref {
      app.selection = nil
    } else {
      if app.selection == ref { app.selection = nil }
      dismiss()
    }
  }

  /// How many other sessions wait for a permission, from the host's cached count, so the screen does
  /// not observe every summary and redraw with each.
  private var waitingElsewhere: Int {
    let selfWaiting =
      (model.summary?.attention == .permission && model.summary?.archivedAt == nil) ? 1 : 0
    return max(0, app.hosts.reduce(0) { $0 + $1.cachedPermissionCount } - selfWaiting)
  }

  /// The latest plan while it has steps to go or its turn runs; no plan, no chip.
  private var plan: PlanEntry? {
    guard let plan = model.latestPlan, let session = model.session else { return nil }
    let open = plan.items.contains { $0.status != .completed }
    return !plan.items.isEmpty && (open || session.status.isRunning) ? plan : nil
  }

  /// The other clients that have the session open, while the computer is connected.
  private var viewers: [SessionViewer]? {
    guard model.host.state.isConnected, let list = model.host.viewers[model.id], !list.isEmpty else { return nil }
    return list
  }

  private var phase: PlanPhase { PlanPhase(model.session?.status ?? .ready) }

  var body: some View {
    WithPerceptionTracking {
      screenWithLifecycle
    }
  }

  private var baseContent: some View {
    Group {
      if let thread = model.thread {
        conversation(thread)
      } else if let failure = model.failure {
        KettuContentUnavailableView {
          Label("Can't open this session", icon: .alert)
        } description: {
          Text(failure)
        } actions: {
          Button("Try again") { Task { await model.load() } }
            .buttonStyle(.primary)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(Palette.app)
    .onGeometryChange(for: SessionViewportMeasurement.self) { proxy in
      SessionViewportMeasurement(
        width: Double(proxy.size.width),
        leadingSafeArea: Double(proxy.safeAreaInsets.leading),
        trailingSafeArea: Double(proxy.safeAreaInsets.trailing)
      )
    } action: { next in
      if viewportMeasurement.differsMeaningfully(from: next) {
        viewportMeasurement = next
        keyboard.scheduleReconcile(delayMilliseconds: 60)
      }
    }
    .kettuOnVerticalBarEdgeChange { edge in
      if systemVerticalBarEdge != edge {
        systemVerticalBarEdge = edge
        keyboard.scheduleReconcile(delayMilliseconds: 60)
      }
    }
    .kettuToolbarVisibility(.hidden, for: .tabBar)
    .toolbar {
      // The system back button can't carry a badge, and replacing it loses the swipe back, so the
      // count sits right after the arrow.
      if hasBackButton && waitingElsewhere > 0 {
        ToolbarItem(placement: .topBarLeading) {
          Button(action: goBack) {
            BackCount(count: waitingElsewhere)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("\(waitingElsewhere) waiting for you"))
        }
        .kettuSharedBackgroundHidden()
      } else if !hasBackButton && !splitSidebarVisible {
        // Show the settings avatar in the detail bar only when the split sidebar is collapsed.
        AccountToolbarItem()
      }
      ToolbarItem(placement: .principal) {
        if let botHeader {
          BotNavTitleView(host: model.host, bot: botHeader.bot, waitingCount: botHeader.waitingCount) {
            botHeader.onOpenInfo()
          }
          .frame(maxWidth: titleWidth)
        } else {
          titleItem
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        if let botHeader {
          BotNavTrailingActions(
            bot: botHeader.bot,
            host: model.host,
            activeBadgeCount: botHeader.activeBadgeCount,
            onOpenInfo: botHeader.onOpenInfo,
            onQuickDispatch: botHeader.onQuickDispatch,
            onOpenProjects: botHeader.onOpenProjects,
            onEditBot: botHeader.onEditBot,
            onTogglePause: botHeader.onTogglePause,
            onArchiveDone: botHeader.onArchiveDone
          )
        } else {
          panelButton
        }
      }
    }
    .navigationBarTitleDisplayMode(.inline)
    .provideMenuSafeTop()
    .allowsHitTesting(menu == nil)
  }

  private var screenWithOverlays: some View {
    baseContent
      .overlay {
        // A tap or drag outside an open menu closes it and does not reach what is under it.
        if menu != nil {
          Color.black.opacity(0.001).ignoresSafeArea()
            .onTapGesture(perform: closeMenu)
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeMenu() })
            .accessibilityHidden(true)
        }
      }
      .overlay(alignment: .top) {
        if menu == .session, let summary {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 2
            )
            let prWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 260,
                containerWidth: Double(geometry.size.width)
              )
            )
            let menuWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 286,
                containerWidth: Double(geometry.size.width)
              )
            )
            Group {
              if menuPullRequests {
                PullRequestsMenu(prs: summary.menuPullRequests, maxHeight: maxHeight) {
                  withAnimation(.easeOut(duration: 0.15)) { menuPullRequests = false }
                } open: { pr in
                  menu = nil
                  pullRequest = PullRequestTarget(url: pr.url)
                }
                .frame(width: prWidth)
              } else {
                sessionMenu(summary, maxHeight: maxHeight, width: menuWidth)
              }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .top)
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
        }
      }
      .overlay(alignment: .top) {
        if let flashed = model.flashed {
          HStack(spacing: 7) {
            Image(icon: .check).font(Typography.icon(13)).foregroundStyle(Palette.ok)
            Text(verbatim: flashed.text).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.ink)
          }
          .padding(.horizontal, 14)
          .frame(height: 38)
          .kettuGlass(in: Capsule())
          .padding(.top, 8)
          .id(flashed.id)
          .transition(.move(edge: .top).combined(with: .opacity))
          .accessibilityAddTraits(.isStaticText)
          .onAppear { kettuAnnounce(flashed.text) }
        }
      }
      .animation(reduceMotion ? nil : .kettuSnappy(duration: 0.3), value: model.flashed)
      .overlay(alignment: .top) {
        if menu == .viewers, let viewers {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 2
            )
            let viewersWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 276,
                containerWidth: Double(geometry.size.width)
              )
            )
            ViewersMenu(
              host: model.host, viewers: viewers,
              worktree: summary.flatMap { s in
                s.worktree.flatMap { _ in s.branch }.map { ($0, panelSummary.changedFiles) }
              },
              maxHeight: maxHeight,
              width: viewersWidth
            ) {
              menu = nil
              open(.changes)
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .top)
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
        }
      }
      .overlay(alignment: .topTrailing) {
        if menu == .panel {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 2
            )
            let panelMaxWidth = CGFloat(
              SessionViewportLayout.floatingCardWidth(
                preferred: 320,
                containerWidth: Double(geometry.size.width)
              )
            )
            panelMenu(maxHeight: maxHeight)
              .frame(maxWidth: panelMaxWidth)
              .padding(.horizontal, 16)
              .padding(.top, 2)
              .frame(maxWidth: .infinity, alignment: .topTrailing)
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
        }
      }
      .kettuOnChange(of: model.id) {
        menu = nil
        hiddenAbove = nil
        keptTop = nil
        following = true
        followPace.cancel()
        listScroller.cancel()
        revealTask?.cancel()
        track.reset()
        outlineOpen = false
        outlineHeld = false
        keyboard.reconcileNow()
      }
      .kettuOnChange(of: menu) { if menu == nil { menuPullRequests = false } }
      .overlay(alignment: .bottom) {
        if let toast {
          MarketToastView(toast: toast) { self.toast = nil }
            .modifier(KeyboardBottomPadding(observer: keyboard, base: bottomHeight + 8))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.easeOut(duration: 0.2), value: toast)
      // Over the composer or the dock, where the request that failed was made.
      .overlay(alignment: .bottom) {
        if let failure = model.actionFailure {
          FailurePop(failure: failure) { model.actionFailure = nil }
            .modifier(KeyboardBottomPadding(observer: keyboard, base: bottomHeight + 8))
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
      }
      .animation(.easeOut(duration: 0.2), value: model.actionFailure)
      .ignoresSafeArea(.keyboard, edges: .bottom)
      .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
  }

  private var screenWithSheets: some View {
    screenWithOverlays
      .sheet(item: $removingWorktree) { summary in
        WithPerceptionTracking {
          RemoveWorktreeSheet(host: model.host, summary: summary) { toast = MarketToast(text: $0, ok: true) }
        }
      }
      .sheet(item: $pullRequest) { target in
        WithPerceptionTracking { PullRequestSheet(host: model.host, target: target) }
      }
      .sheet(item: $pluginLink) { target in
        WithPerceptionTracking { PluginLinkSheet(host: model.host, target: target) }
      }
      .sheet(item: $openedFile) { target in
        WithPerceptionTracking {
          if let folder = model.folder ?? model.projectPath {
            NavigationStack {
              FilePreview(host: model.host, projectPath: folder, target: target, change: nil)
                .toolbar {
                  ToolbarItem(placement: .cancellationAction) {
                    Button("Close", icon: .close) { openedFile = nil }
                  }
                }
            }
          }
        }
      }
      .sheet(item: $openedAudio) { source in
        WithPerceptionTracking {
          NavigationStack {
            AudioClipView(source: source, host: model.host)
              .padding(20)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
              .background(Palette.app)
              .navigationTitle(Text(verbatim: source.name))
              .navigationBarTitleDisplayMode(.inline)
              .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                  Button("Close", icon: .close) { openedAudio = nil }
                }
              }
          }
          .presentationDetents([.height(220)])
          .presentationDragIndicator(.visible)
        }
      }
      .sheet(isPresented: Binding(get: { model.infoOpen }, set: { model.infoOpen = $0 })) {
        ContextSheet(session: model)
      }
      .sheet(isPresented: Binding(get: { model.sideChatOpen }, set: { model.sideChatOpen = $0 })) {
        SideChatSheet(model: model)
      }
      .sheet(item: Binding(get: { model.reportDraft }, set: { model.reportDraft = $0 })) { draft in
        WithPerceptionTracking {
          NavigationStack {
            ReportPage(host: model.host, draft: draft)
              .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                  Button("Close", icon: .close) { model.reportDraft = nil }
                }
              }
          }
        }
      }
      .sheet(item: Binding(get: { model.pendingEditFacts }, set: { model.pendingEditFacts = $0 })) { facts in
        EditFromHereSheet(model: model, facts: facts)
      }
      .environment(
        \.openPullRequest,
        OpenPullRequestAction { url in
          guard let found = GitHubReference(link: url) else { return false }
          pullRequest = PullRequestTarget(url: found.url, issue: found.kind == .issue)
          return true
        }
      )
      .environment(
        \.openPluginLink,
        OpenPluginLinkAction { url in
          guard let found = HostPlugins.of(model.host).link(for: url) else { return false }
          pluginLink = PluginLinkTarget(url: url.absoluteString, plugin: found.plugin, link: found.link)
          return true
        }
      )
      .environment(
        \.openFileLink,
        OpenFileLinkAction { url in openFileLink(url) }
      )
      .environment(\.githubReferences, model.host.references)
  }

  private var screenWithLifecycle: some View {
    screenWithSheets
      .kettuOnChange(of: liveSession, initial: true) { _, live in
        guard let live else { return }
        drawnLive = live
        // Once the frame that draws it is laid out.
        DispatchQueue.main.async { model.drewLive() }
      }
      .task(id: drawnLive) {
        guard drawnLive != nil else { return }
        devices = MobileDevicesModel.of(model.host)
        if replyRuns == nil {
          let runs = ReplyRuns(model: model)
          // Not the screen itself, whose state holds the runs: that would keep the screen for good.
          let (model, app) = (model, app)
          let ref = SessionRef(hostId: model.host.id, sessionId: model.id)
          runs.openTerminal = { id in
            TerminalsModel.of(model.host)?.show(id, in: model.id)
            app.open(.sessionPanel(ref, .surfaces))
          }
          replyRuns = runs
        }
        await model.host.ensureBrowserTabs(for: model.id)
      }
      .task(id: isStep ? model.id : nil) {
        guard isStep else {
          step = nil
          return
        }
        let found = StepSessionModel(session: model)
        step = found
        await found.start()
      }
      .task(id: drawnLive == model.id && model.callsWorkflow) {
        // Only a thread with a workflow tool's call has cards to read.
        guard drawnLive == model.id, model.callsWorkflow else { return }
        await suggestions.follow()
      }
      .task(id: drawnLive == model.id ? model.folder : nil) {
        guard drawnLive == model.id, let folder = model.folder, let projectPath else { return }
        await panelSummary.follow(model.host, folder: folder, projectPath: projectPath, sessionId: model.id)
      }
      .task(id: model.thread == nil) {
        guard model.thread != nil, !entered else { return }
        // One frame for the thread to settle at its end before the blocks rise.
        if !reduceMotion { try? await Task.sleep(for: .milliseconds(40)) }
        entered = true
      }
      .kettuOnChange(of: plan == nil) { _, gone in
        if gone { planOpen = false }
      }
      .fullScreenCover(item: Binding(get: { model.viewing }, set: { model.viewing = $0 })) { target in
        WithPerceptionTracking {
          MediaViewer(host: model.host, items: target.items, start: target.index)
            .mediaZoomTransition(target, in: mediaZoom)
        }
      }
      .environment(\.mediaZoom, mediaZoom)
      // Route forked sessions through the single root NavigationStack path instead of registering
      // recursive navigationDestination modifiers inside pushed SessionScreen instances.
      .kettuOnChange(of: model.forked) { _, forkedId in
        guard let forkedId else { return }
        model.forked = nil
        app.open(.session(SessionRef(hostId: model.host.id, sessionId: forkedId)))
      }
      .background {
        WindowPresence(app: app, screen: screen, model: model) { inWindow in
          if inWindow {
            app.sessionFocused(screen, ref: ref)
            keyboard.scheduleReconcile()
            Task { await model.appear(screen) }
          } else {
            menu = nil
            planOpen = false
            followPace.cancel()
            listScroller.cancel()
            revealTask?.cancel()
            app.sessionUnfocused(screen)
            model.disappear(screen)
            // A sound stops when its session leaves the screen, as on the desktop.
            AudioPlayback.shared.stop()
          }
        }
      }
      .kettuOnChange(of: ref) { _, next in
        app.sessionRefChanged(screen, ref: next)
      }
      .modifier(DeleteFromTitle(isPresented: $deleting, host: model.host, summary: summary) { goBack() })
  }

  private func conversation(_ thread: ThreadState) -> some View {
    let offline = !model.host.state.isConnected && model.cachedAt != nil && !reconnecting
    return conversationList(thread)
      .overlay(alignment: .bottom) { jumpOverlay(thread) }
      .overlay(alignment: .top) { loadingOlderOverlay }
      .overlay { outlineFadeOverlay }
      .overlay { outlineScrubberOverlay }
      .overlay {
        outlineList
          .animation(
            reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.86),
            value: outlineOpen
          )
      }
      .task(id: "\(model.id):\(model.userMessages):\(drawnLive ?? "")") {
        await outline.refresh(model)
        track.setRows(outline.rows)
      }
      .overlay(alignment: .top) { connectionOverlay(offline: offline) }
      .safeAreaInset(edge: .top, spacing: 0) { threadTopInset }
      .task(id: model.finding ? finder.query : nil) {
        guard model.finding else { return }
        await finder.search(model)
      }
      .animation(.easeOut(duration: 0.2), value: plan == nil)
      .overlay(alignment: .top) { planList }
      .safeAreaInset(edge: .bottom, spacing: 0) { threadBottomInset(thread) }
  }

  private func conversationList(_ thread: ThreadState) -> some View {
    let items = model.items
    let start = drawnStart(items)
    // The first message is held until the worktree is ready.
    let waiting = WorktreeStateCard.waits(summary?.worktree)
    // Only the blocks that can be on screen at the end rise, top to bottom, 20 ms apart.
    let firstRising = max(0, items.count - 14)
    let shown = entered || reduceMotion
    // A List, whose cells size themselves: a LazyVStack in a ScrollView livelocked its layout at
    // full CPU when scrolled, its estimates for rows taller than the screen never settling.
    // Scrolling is driven through `ThreadListScroller` rather than `ScrollViewReader` so every
    // UIKit `scrollToItem` call runs outside SwiftUI's update cycle with live bounds checks.
    let baseList = List {
      Group {
        if start > 0 || model.older != nil {
          // A hair high, so the item held in place moves no more than that.
          Color.clear.frame(height: 1)
            .background {
              ThreadListProbe(scroller: listScroller)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .listRowInsets(EdgeInsets())
            .onAppear { askEarlier() }
        }
        if let step, hasStepSentBack {
          StepSentBackNote(step: step).listRowInsets(Self.rowInsets)
        }
        ForEach(Array(items.enumerated().dropFirst(start)), id: \.element.id) { index, item in
          ConversationItemView(
            item: item, model: model, latest: index == items.count - 1 && thread.session.status.isRunning
          )
          // Only a row whose item changed is drawn again, not every row each time the screen is.
          .equatable()
          .environment(\.threadMarks, marks(item))
          .opacity(waiting && item.isUser ? 0.5 : 1)
          .modifier(EntranceRise(entered: shown, delay: 0.02 * Double(max(0, index - firstRising))))
          .modifier(ReadingMark(item: item, track: track))
          .listRowInsets(Self.insets(item))
        }
        Group {
          if waiting, items.last?.isUser == true { WorktreeWaitNote() }
          if let worktree = summary?.worktree {
            WorktreeStateCard(model: model, worktree: worktree)
          }
          if thread.session.status == .authRequired {
            SignedOutLine(model: model, agentId: thread.session.agentId)
          }
        }
        .listRowInsets(Self.rowInsets)
        Group {
          if thread.session.status.isRunning {
            RunStatusLine(session: thread.session, run: model.runActivity, host: model.host)
            // The phone has no live view of the computer, so it says where there is one.
            if thread.session.computer?.app != nil {
              QuietLine(icon: .computer, text: Text("Watch live and take over in Kettu on \(model.host.displayName)"))
                .padding(.top, -4)
            }
          } else if let limit = LimitReachedNotice.limit(model, thread.session) {
            LimitReachedNotice(model: model, session: thread.session, limit: limit)
          }
        }
        .modifier(EntranceRise(entered: shown, delay: 0.02 * Double(max(0, items.count - firstRising))))
        .listRowInsets(Self.rowInsets)
        Color.clear.frame(height: 0)
          .background {
            ThreadListProbe(scroller: listScroller)
              .frame(width: 1, height: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
          .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
      }
      .listRowSeparator(.hidden)
      .listRowBackground(Color.clear)
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    // The outline is the thread's scroll bar, drawn in its place.
    .scrollIndicators(.hidden)
    .environment(\.defaultMinListRowHeight, 0)
    .environment(\.replyRuns, replyRuns)
    .environment(
      \.sideChatPassage,
      thread.session.sideChat == nil
        ? nil
        : SideChatPassage(sessionId: model.id) { passage in
          model.sideQuote = passage
          model.sideChatOpen = true
        }
    )
    .environment(\.answersInDock, docks(thread.session))
    .environment(\.sessionUserBubbleLeadingInset, userBubbleLeadingInset)
    .buttonStyle(.borderless)
    // Room for the capsule that floats over the top of the thread; the task's crumb takes its own.
    .kettuContentMargins(
      .top, !model.host.state.isConnected && model.host.signal == .failed && step?.summary == nil ? 44 : 8,
      for: .scrollContent
    )
    .kettuDefaultScrollAnchor(.bottom)
    .scrollDismissesKeyboard(.interactively)

    return baseList
    // One rounded reading for both the distance to the end and the outline: to 2 pt within 160 pt of
    // the end, to 12 pt further up, so most scrolling changes nothing.
    .kettuOnScrollGeometryChange(for: ThreadOutlineScroll.self) { geometry in
      ThreadOutlineScroll.quantized(
        contentOffsetY: Double(geometry.contentOffset.y),
        contentHeight: Double(geometry.contentSize.height),
        containerHeight: Double(geometry.containerSize.height),
        topInset: Double(geometry.contentInsets.top),
        bottomInset: Double(geometry.contentInsets.bottom)
      )
    } action: { old, scroll in
      let new = CGFloat(scroll.toEnd)
      let oldToEnd = CGFloat(old.toEnd)
      if (new > 120) != farFromEnd { farFromEnd = new > 120 }
      // Following stops on the user's own drag up, never on new output.
      if scrollState.dragging && new > oldToEnd + 2 && following {
        following = false
      } else if following && !scrollState.dragging && scrollState.phase == .idle && new > oldToEnd + 2 {
        // A row that grew once drawn, as a card that reads its state, keeps the end in view.
        scrollToEnd(animated: false, requireIdle: true)
      }
      if new < 40 && (!following || newBelow) {
        following = true
        newBelow = false
      }
      track.setFollowing(following)
      track.apply(scroll)
    }
    .kettuOnChange(of: following, initial: true) { _, now in
      track.setFollowing(now)
    }
    .kettuOnScrollGeometryChange(for: Bool.self) {
      $0.contentOffset.y + $0.contentInsets.top > 4
    } action: { _, now in
      underBar = now
    }
    .overlay(alignment: .top) { TopBarGround(shown: underBar) }
    .kettuOnScrollPhaseChange { _, phase in
      scrollState.dragging = phase == .interacting
      track.setScrolling(phase == .interacting || phase == .decelerating)
      if phase == .interacting {
        followPace.cancel()
        listScroller.cancel()
        if planOpen { closePlan() }
      }
      scrollState.phase = phase
      if phase == .idle {
        keyboard.reconcileIfNeeded()
        if wantsEarlier { drawEarlier() }
      }
    }
    #if DEBUG
      // The scroll bench moves the list as a finger would, so following lets go of the end.
      .kettuOnChange(of: SessionBench.shared.driving) { _, driving in
        scrollState.dragging = driving
        track.setScrolling(driving)
      }
    #endif
    .kettuOnChange(of: items.dropFirst(start).first?.id) {
      // Drawn above the item that was on top, which stays where it was, or below the end
      // while the thread follows it.
      track.invalidateOffscreen()
      guard let top = keptTop else { return }
      keptTop = nil
      if following {
        scrollToEnd(animated: false)
      } else {
        scrollToEntry(top, animated: false)
      }
    }
    .onAppear {
      if following { scrollToEnd(animated: false) }
    }
    .kettuOnChange(of: finder.current) { _, target in
      guard model.finding, let target else { return }
      following = false
      reveal(target, at: finder.position(of: target))
    }
    .task(id: drawnLive == model.id ? model.revealOnOpen?.entryId : nil) {
      // A search hit opened the session on one of its messages, once its live thread is drawn.
      guard drawnLive == model.id, let target = model.revealOnOpen else { return }
      model.revealOnOpen = nil
      following = false
      try? await Task.sleep(for: .milliseconds(120))
      reveal(target.entryId, at: target.pos)
    }
    .kettuOnChange(of: model.mark) { old, new in
      keepWindow(old, new)
      if following || Self.sentByUser(old, new) {
        following = true
        follow()
      } else if new.count >= old.count && !newBelow && !Self.olderOnly(old, new) {
        newBelow = true
      }
    }
    .kettuOnChange(of: thread.session.status) {
      if following { follow() }
    }
    // The dock, the reply box or the queue can take the composer's place after the thread first
    // lands at its end, and the end has to stay above whatever is there.
    .kettuOnChange(of: bottomHeight) {
      guard following else { return }
      // On the next turn, once the list has the new inset.
      scrollToEnd(animated: false)
    }
    .background {
      KeyboardShowFollow(observer: keyboard) {
        guard following, !scrollState.dragging else { return }
        scrollToEnd(animated: false)
      }
    }
  }

  @ViewBuilder
  private func jumpOverlay(_ thread: ThreadState) -> some View {
    Group {
      if farFromEnd {
        Group {
          if docks(thread.session), model.dockRequest != nil, !model.replyingInstead {
            WaitingBelowChip(agentName: model.agentName) { jump() }
          } else {
            JumpButton(state: jumpState(thread)) { jump() }
          }
        }
        .padding(.bottom, 12)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
      }
    }
    // The animation covers the floating button alone, not the whole thread's list.
    .animation(.easeOut(duration: 0.18), value: farFromEnd)
  }

  @ViewBuilder
  private var loadingOlderOverlay: some View {
    Group {
      if model.loadingOlder {
        ProgressView().padding(.top, 12).transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.15), value: model.loadingOlder)
  }

  @ViewBuilder
  private var outlineFadeOverlay: some View {
    // The thread fades behind the outline's card, so the card never mixes with its text.
    Palette.app.opacity(0.66)
      .opacity(outlineHeld || outlineOpen ? 1 : 0)
      .animation(.easeOut(duration: 0.25), value: outlineHeld || outlineOpen)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  @ViewBuilder
  private var outlineScrubberOverlay: some View {
    if outline.rows.count > 1 {
      OutlineScrubber(
        rows: outline.rows, track: track,
        hits: model.finding ? Set(finder.matches) : [], pinned: model.finding || outlineOpen,
        trailingClearance: outlineTrailingClearance,
        time: messageTime, held: $outlineHeld,
        pass: { scrub(to: $0) },
        land: { reveal($0, at: outline.pos(of: $0)) },
        openList: { y in
          outlineAnchor = y
          outlineOpen = true
        }
      )
    }
  }

  @ViewBuilder
  private func connectionOverlay(offline: Bool) -> some View {
    Group {
      if !model.host.state.isConnected, model.host.signal == .failed || (isStep && model.host.signal != .offline) {
        ConnectionCapsule(host: model.host).transition(.opacity)
      } else if backOnline, isStep {
        ConnectionCapsule(host: model.host, back: true).transition(.opacity)
      }
    }
    .padding(.top, 6)
    .animation(.easeOut(duration: 0.2), value: plan == nil)
    .animation(.easeOut(duration: 0.2), value: offline)
    .animation(.easeOut(duration: 0.2), value: model.host.signal)
    .animation(.easeOut(duration: 0.2), value: backOnline)
    .kettuOnChange(of: model.host.state.isConnected) { was, now in
      guard now, !was else { return }
      backOnline = true
      Task {
        // Once the session is live again, what was written meanwhile goes in order.
        try? await Task.sleep(for: .seconds(1))
        model.sendHeld()
      }
      Task {
        try? await Task.sleep(for: .seconds(2.5))
        backOnline = false
      }
    }
  }

  @ViewBuilder
  private var threadTopInset: some View {
    if model.finding {
      FindBar(finder: finder, move: {}) {
        withAnimation(.easeOut(duration: 0.18)) { model.finding = false }
        finder.query = ""
      }
      .background(Palette.app.ignoresSafeArea(edges: .top))
      .transition(.opacity)
    } else {
      VStack(spacing: 0) {
        taskCrumb
        if let plan {
          PlanStrip(plan: plan, phase: phase, open: $planOpen)
            .transition(.opacity)
        }
      }
    }
  }

  @ViewBuilder
  private func threadBottomInset(_ thread: ThreadState) -> some View {
    VStack(spacing: 0) {
      Group {
        // A sub-agent takes no messages; its requests are answered on their cards.
        if thread.session.origin == .subagent {
          SubagentBar(model: model, session: thread.session)
        } else if model.host.isArchived(model.id) {
          ArchivedBar(model: model)
        } else if let summary, summary.worktree?.state == "gone" {
          WorktreeGoneBar(model: model, summary: summary)
        } else if thread.session.status == .authRequired {
          SignInNeededCard(model: model, agentId: thread.session.agentId)
        } else if !model.host.state.isConnected && model.host.signal == .offline {
          AwayBar(host: model.host, since: model.host.cachedAt ?? model.cachedAt)
        } else if thread.session.heldOutside == true {
          HeldOutsideBar()
        } else if let request = model.dockRequest, !model.replyingInstead {
          dock(request)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let botApprovalDock {
          botApprovalDock
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
          ComposerArea(model: model, session: thread.session, botContext: botHeader)
        }
      }
      .animation(.easeOut(duration: 0.22), value: model.dockRequest?.id)
      .animation(.easeOut(duration: 0.22), value: model.replyingInstead)
      .kettuOnChange(of: model.dockRequests.map(\.id)) { old, new in
        // A new request brings the dock back over a reply being written.
        if new.contains(where: { !old.contains($0) }) { model.replyingInstead = false }
      }
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: {
        if GeometrySafety.valueChangedMeaningfully(from: bottomHeight, to: $0) { bottomHeight = $0 }
      }
      // The thread fades out behind the composer, so nothing shows beside or below it.
      .background {
        LinearGradient(
          stops: [
            .init(color: Palette.app.opacity(0), location: 0),
            .init(color: Palette.app, location: 0.3),
          ], startPoint: .top, endPoint: .bottom
        )
        .padding(.top, -24)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
      }
      KeyboardInsetSpacer(observer: keyboard)
    }
    .frame(maxWidth: .infinity)
  }

  /// Whether the session's requests are answered in the dock: not for a sub-agent, whose requests
  /// are answered on their cards, nor where the bottom holds no composer.
  private func docks(_ session: SessionView) -> Bool {
    session.origin != .subagent && !model.host.isArchived(model.id)
      && summary?.worktree?.state != "gone" && session.status != .authRequired
  }

  private func dock(_ request: OpenRequest) -> some View {
    let open = model.dockRequests
    let index = open.firstIndex { $0.id == request.id } ?? 0
    return RequestDock(
      request: request, answerer: model.answerer, agentName: model.agentName,
      computer: model.host.displayName, folder: model.folder, drafts: model.requestDrafts,
      page: (index, open.count),
      turnPage: { by in withAnimation(.easeOut(duration: 0.2)) { model.turnDock(by) } },
      replyInstead: replyAnswers(request)
        ? { withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true } } : nil,
      connected: model.host.state.isConnected,
      own: { ownDock($0) }
    )
    .id(request.id)
    .padding(.bottom, 4)
  }

  /// The docks of the requests whose cards hold fields of their own.
  private func ownDock(_ request: OpenRequest) -> AnyView? {
    switch request {
    case .mcpAsk(let tool):
      switch tool.permission?.elicitation {
      case .form(let server, let message, let fields):
        AnyView(
          ElicitationFormCard(tool: tool, server: server, message: message, fields: fields, model: model, dock: true))
      case .url(let server, let message, let url):
        AnyView(ElicitationLinkCard(tool: tool, server: server, message: message, url: url, model: model, dock: true))
      default: nil
      }
    case .publish(let entry): AnyView(PublishCard(entry: entry, model: model, dock: true))
    case .report(let entry): AnyView(ProblemReportCard(entry: entry, model: model, dock: true))
    case .suggestion(let card):
      AnyView(
        SuggestionDock(card: card, model: model, cards: suggestions) {
          withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true }
        })
    default: nil
    }
  }

  /// The crumb under the title to the task: a step's own, or the one this session's card started,
  /// with how far it got or how it ended. It keeps its room while the connection capsule covers it.
  @ViewBuilder private var taskCrumb: some View {
    let covered =
      (!model.host.state.isConnected
        && (model.host.signal == .failed || (isStep && model.host.signal != .offline))) || (backOnline && isStep)
    Group {
      if let step, let task = step.summary {
        StepTaskCapsule(
          task: task,
          step: .init(
            agentId: step.round?.by?.agentId ?? model.session?.agentId, name: step.stepName ?? displayTitle,
            round: step.round?.n)
        ) { openTask(task.id) }
      } else if let task = suggestions.startedTask {
        StepTaskCapsule(task: task) { openTask(task.id) }
      }
    }
    .opacity(covered ? 0 : 1)
    .transition(.opacity)
  }

  /// The workflow cards this session's agent left, which the thread and the dock draw.
  private var suggestions: SuggestionCards { SuggestionCards.of(model.host, session: model.id) }

  /// A plain permission can be answered with words instead, which deny it and tell the agent what
  /// to do; the other kinds can still be put aside to write a message.
  private func replyAnswers(_ request: OpenRequest) -> Bool {
    switch request {
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui: false
    default: true
    }
  }

  /// 12 pt between entries and 16 pt at the sides.
  private static let rowInsets = EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)

  /// What an item's text marks: the find's words while finding, and the passages commented on
  /// in the agent's replies.
  private func marks(_ item: ConversationItem) -> ThreadMarks {
    let words =
      model.finding ? finder.query.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 2 } : []
    let reply =
      switch item {
      case .agent, .replyPart: true
      default: false
      }
    return ThreadMarks(
      words: words, current: finder.current == item.entryId, comments: reply ? model.comments.map(\.passage) : [])
  }

  private static func insets(_ item: ConversationItem) -> EdgeInsets {
    switch item {
    case .work: return EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16)
    // The parts of a reply read as one: the space between them is the text's own.
    case .replyPart(let part):
      return EdgeInsets(
        top: part.isFirst ? rowInsets.top : 0, leading: 16, bottom: part.reply != nil ? rowInsets.bottom : 0,
        trailing: 16)
    default: return rowInsets
    }
  }

  private var hasStepSentBack: Bool {
    step?.view != nil && step?.sentBack != nil
  }

  private func bottomScrollTarget() -> ThreadListScrollPlan.Target? {
    guard model.thread != nil else { return nil }
    let items = model.items
    let start = drawnStart(items)
    return .bottom(
      expectedMinimumRows: ThreadListScrollPlan.expectedMinimumRows(
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: start > 0 || model.older != nil,
        hasStepSentBack: hasStepSentBack
      )
    )
  }

  private func entryScrollTarget(_ entryId: String) -> ThreadListScrollPlan.Target? {
    guard model.thread != nil else { return nil }
    let items = model.items
    let start = drawnStart(items)
    let hasEarlier = start > 0 || model.older != nil
    guard let index = items.firstIndex(where: { $0.id == entryId }),
      let rowIndex = ThreadListScrollPlan.rowIndex(
        itemIndex: index,
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: hasEarlier,
        hasStepSentBack: hasStepSentBack
      )
    else {
      return nil
    }
    return .item(
      rowIndex: rowIndex,
      expectedMinimumRows: ThreadListScrollPlan.expectedMinimumRows(
        itemCount: items.count,
        drawnStart: start,
        hasEarlierSentinel: hasEarlier,
        hasStepSentBack: hasStepSentBack
      )
    )
  }

  private func scrollToEnd(animated: Bool, requireIdle: Bool = false) {
    listScroller.scrollToBottom(
      animated: animated,
      stopIfUserDragging: true,
      onlyIf: {
        following && !scrollState.dragging && (!requireIdle || scrollState.phase == .idle)
      },
      resolveTarget: { bottomScrollTarget() }
    )
  }

  private func scrollToEntry(_ entryId: String, animated: Bool) {
    listScroller.scrollToRow(
      position: .top,
      animated: animated,
      stopIfUserDragging: false,
      resolveTarget: { entryScrollTarget(entryId) }
    )
  }

  /// Keeps the end in view, paced so streaming updates do not restart the scroll on every chunk.
  private func follow() {
    if reduceMotion {
      scrollToEnd(animated: false)
      return
    }
    followPace.run {
      guard following, !scrollState.dragging else { return }
      scrollToEnd(animated: true)
    }
  }

  private func jump() {
    following = true
    newBelow = false
    followPace.cancel()
    listScroller.scrollToBottom(
      animated: !reduceMotion,
      stopIfUserDragging: false,
      onlyIf: { following },
      resolveTarget: { bottomScrollTarget() }
    )
  }

  private func jumpState(_ thread: ThreadState) -> JumpState {
    let status = thread.session.status
    if status == .failed || Self.endsInError(model.entries) { return .failed }
    if status == .awaitingPermission { return .waiting }
    if status.isRunning { return .running }
    return newBelow ? .newBelow : .idle
  }

  private static func endsInError(_ entries: [ThreadEntry]) -> Bool {
    guard case .notice(let notice) = entries.last else { return false }
    return notice.severity == .error
  }

  @ViewBuilder private var planList: some View {
    ZStack(alignment: .top) {
      if planOpen {
        // A tap or a drag outside closes the list and does not reach what is under it.
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture { closePlan() }
          .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closePlan() })
      }
      if planOpen, let plan {
        GeometryReader { geometry in
          let maxHeight = FloatingMenuLayout.maxHeightBelow(
            containerHeight: geometry.size.height,
            topOffset: 0
          )
          PlanListCard(plan: plan, phase: phase, maxHeight: maxHeight, close: closePlan)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
      }
    }
  }

  private func closePlan() {
    withAnimation(.easeOut(duration: 0.15)) { planOpen = false }
  }

  /// The connection just came back, which the capsule says for a moment.
  @State private var backOnline = false

  private var reconnecting: Bool { model.host.state == .reconnecting || model.host.state == .connecting }

  /// Only earlier entries came, put before the ones there.
  private static func olderOnly(_ old: EntriesMark, _ new: EntriesMark) -> Bool {
    new.count > old.count && new.edits == old.edits
  }

  static let firstDrawn = 20
  static let moreDrawn = 30

  private func drawnStart(_ items: [ConversationItem]) -> Int {
    let latest = max(0, items.count - Self.firstDrawn)
    guard windowGeneration == model.threadGeneration, let hiddenAbove else { return latest }
    return min(hiddenAbove, items.count)
  }

  /// A thread that changed keeps the items drawn, plus those after them; one replaced or started
  /// over shows its latest few again.
  private func keepWindow(_ old: EntriesMark, _ new: EntriesMark) {
    if windowGeneration != model.threadGeneration || new.count < old.count {
      windowGeneration = model.threadGeneration
      hiddenAbove = nil
      keptTop = nil
    } else if hiddenAbove == nil {
      hiddenAbove = max(0, old.rows - Self.firstDrawn)
    }
  }

  /// The outline's list, grown out of the bar's thumb with the row being read level with it.
  private var outlineList: some View {
    OutlineListLayer(
      rows: outline.rows, track: track, anchorY: outlineAnchor,
      trailingClearance: outlineTrailingClearance, open: $outlineOpen, time: messageTime,
      pick: { id in
        outlineOpen = false
        reveal(id, at: outline.pos(of: id))
      })
  }

  /// When a message of the user's was sent, once it has been read.
  private func messageTime(_ entryId: String) -> Double? {
    if case .user(let user) = model.thread?.byId[entryId] { user.at } else { nil }
  }

  /// Shows a message the outline's thumb passes, at once and only from what has been read; the one
  /// it is let go on is revealed in full.
  private func scrub(to entryId: String) {
    followPace.cancel()
    revealTask?.cancel()
    model.makeWaitingRows()
    let items = model.items
    guard let index = items.firstIndex(where: { $0.id == entryId }) else { return }
    following = false
    track.setFollowing(false)
    track.anchor(on: entryId)
    if index < drawnStart(items) {
      windowGeneration = model.threadGeneration
      hiddenAbove = index
    }
    scrollToEntry(entryId, animated: false)
  }

  /// Reveals a message, reading back to its turn in one page first when its position is known.
  private func reveal(_ entryId: String, at pos: Int? = nil) {
    followPace.cancel()
    revealTask?.cancel()
    // Stop following before loading earlier pages so prepended items never snap the list back to the end.
    following = false
    track.setFollowing(false)
    track.anchor(on: entryId)
    revealTask = Task {
      // Wait briefly if a top-of-list earlier-page load is already in flight so loadThrough/loadOlder can run.
      var waited = 0
      while model.loadingOlder, waited < 20 {
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
        waited += 1
      }
      if let pos, model.thread?.byId[entryId] == nil { _ = await model.loadThrough(pos) }
      while model.thread?.byId[entryId] == nil, model.older != nil {
        guard !Task.isCancelled else { return }
        guard await model.loadOlder() else { break }
      }
      guard !Task.isCancelled, model.thread != nil else { return }
      model.makeWaitingRows()
      let items = model.items
      guard let index = items.firstIndex(where: { $0.id == entryId }) else { return }
      windowGeneration = model.threadGeneration
      if index < drawnStart(items) { hiddenAbove = index }
      following = false
      track.setFollowing(false)
      track.anchor(on: entryId)
      try? await Task.sleep(for: .milliseconds(60))
      guard !Task.isCancelled else { return }
      scrollToEntry(entryId, animated: !reduceMotion)
      // The rows above it size themselves as they come in, which can move it; once more after.
      try? await Task.sleep(for: .milliseconds(350))
      guard !Task.isCancelled else { return }
      scrollToEntry(entryId, animated: false)
      track.anchor(on: entryId)
    }
  }

  private func askEarlier() {
    wantsEarlier = true
    if scrollState.phase == .idle { drawEarlier() }
  }

  /// Draws earlier items above those drawn, after reading the host's earlier page once none is
  /// left here, and keeps the item that was on top where it was.
  private func drawEarlier() {
    wantsEarlier = false
    guard model.thread != nil, keptTop == nil, !model.loadingOlder else { return }
    model.makeWaitingRows()
    let items = model.items
    let start = drawnStart(items)
    windowGeneration = model.threadGeneration
    if start > 0 {
      if items.indices.contains(start) {
        keptTop = items[start].id
      }
      hiddenAbove = max(0, min(start, items.count) - Self.moreDrawn)
      return
    }
    guard model.older != nil else { return }
    // The first item may take in the page's last steps and change its id; the next one keeps it.
    keptTop = items.first { if case .work = $0 { false } else { true } }?.id
    let generation = model.threadGeneration
    Task {
      guard await model.loadOlder(), model.threadGeneration == generation, model.thread != nil else {
        keptTop = nil
        return
      }
      let added = model.items.count - items.count
      hiddenAbove = max(0, added - Self.moreDrawn)
      if added <= 0 { keptTop = nil }
    }
  }

  /// Whether the user's own message just arrived at the end of the thread.
  private static func sentByUser(_ old: EntriesMark, _ new: EntriesMark) -> Bool {
    new.count > old.count && new.lastIsUser
  }

  private var projectPath: String? { summary?.projectPath ?? model.session?.projectPath }

  // MARK: The panel

  private func toggle(_ next: BarMenu) {
    planOpen = false
    // The keyboard would cover the menu's lower rows.
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.82)) {
      menu = menu == next ? nil : next
    }
  }

  private func closeMenu() {
    withAnimation(.easeOut(duration: 0.15)) { menu = nil }
  }

  /// The panel button; a long press opens the part last used.
  private var panelButton: some View {
    Button {
      toggle(.panel)
    } label: {
      PanelButtonLabel(dot: panelSummary.hasNew)
    }
    .simultaneousGesture(
      LongPressGesture(minimumDuration: 0.5).onEnded { _ in openLastPart() }
    )
    .accessibilityLabel("Side panel")
    .accessibilityAction(named: Text("Open the last part used")) { openLastPart() }
  }

  /// The panel's parts, each with what it holds now at the end of its row, then the session's own
  /// views. Terminals and devices only where the owner allows terminals on devices or the host runs
  /// devices. A row pushes its page.
  private func panelMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      ForEach(panels) { item in
        if item == .board || (item == .subSessions && !panels.contains(.board)) { MenuRule() }
        MenuButton(title: Text(item.title)) {
          menu = nil
          open(item)
        } lead: {
          Image(icon: item.icon).font(Typography.icon(19))
        } trail: {
          panelValue(item)
        }
        .accessibilityValue(Text(verbatim: panelDetail(item) ?? ""))
      }
      MenuRule()
      if model.session?.sideChat != nil {
        sessionView(Text("Side chat"), .sideChat) { model.sideChatOpen = true }
      }
      sessionView(Text("Find in session"), .search) { model.finding = true }
      sessionView(Text("Session info"), .info) { model.infoOpen = true }
    }
    .task {
      // The surfaces row names what runs, so terminals and browser tabs are read before opening.
      if let terminals = TerminalsModel.of(model.host), !terminals.loaded { await terminals.reload() }
      _ = await model.host.refreshBrowserTabs(for: model.id)
    }
  }

  private func sessionView(_ title: Text, _ icon: ImageResource, action: @escaping () -> Void) -> some View {
    MenuButton(title: title) {
      menu = nil
      action()
    } lead: {
      Image(icon: icon).font(Typography.icon(19))
    }
  }

  private func openLastPart() {
    guard let last = SessionPanel.lastUsed(on: model.host.id), panels.contains(last) else { return }
    open(last)
  }

  private func open(_ item: SessionPanel) {
    item.remember(on: model.host.id)
    panelSummary.opened(item)
    app.open(.sessionPanel(ref, item))
  }

  private var panels: [SessionPanel] {
    SessionPanel.allCases.filter { item in
      switch item {
      case .surfaces:
        model.host.terminalAllowed
          || devices?.shows(for: model.id) == true
          || !model.host.browserTabs.tabs(for: model.id).isEmpty
      case .subSessions: model.session?.origin != .subagent
      default: true
      }
    }
  }

  /// What a part holds, at the end of its row.
  @ViewBuilder private func panelValue(_ item: SessionPanel) -> some View {
    if item == .subSessions {
      SubSessionsPanelValue(host: model.host, sessionId: model.id)
    } else if item == .changes, panelSummary.insertions + panelSummary.deletions > 0 {
      HStack(spacing: 6) {
        Text(verbatim: "+\(panelSummary.insertions)").foregroundStyle(Palette.ok)
        Text(verbatim: "\u{2212}\(panelSummary.deletions)").foregroundStyle(Palette.dangerStrong)
      }
      .font(Typography.scaled(13, relativeTo: .footnote).monospacedDigit())
    } else if let detail = panelDetail(item) {
      Text(verbatim: detail).font(Typography.scaled(13.5, relativeTo: .footnote)).lineLimit(1)
    }
  }

  /// The session's terminals by what they run, the busy one first, its devices, and its active browser tab.
  private var surfaceNames: [String] {
    let terminals = TerminalsModel.of(model.host)?.terminals(of: model.id) ?? []
    let running = terminals.filter(\.busy) + terminals.filter { !$0.busy }
    var names = running.prefix(1).map { TerminalsModel.of(model.host)?.name($0) ?? $0.name }
    names += devices?.devices(of: model.id).prefix(1).map(\.name) ?? []
    let tabs = model.host.browserTabs.tabs(for: model.id)
    if let tab = tabs.first(where: \.active) ?? tabs.first {
      names.append(tab.displayName)
    }
    return names
  }

  private func panelDetail(_ item: SessionPanel) -> String? {
    switch item {
    case .files, .requests:
      return nil
    case .changes:
      guard let count = panelSummary.changedFiles else { return nil }
      if count == 0 { return String(localized: "No changes") }
      // Git counts no lines for an untracked file, so those show as the number of files.
      if panelSummary.insertions + panelSummary.deletions == 0 { return count.formatted() }
      return "+\(panelSummary.insertions) \u{2212}\(panelSummary.deletions)"
    case .artifacts:
      let count = [panelSummary.sessionArtifacts, panelSummary.artifacts].compactMap(\.self).first { $0 > 0 }
      return count?.formatted()
    case .surfaces:
      let names = surfaceNames
      return names.isEmpty ? nil : names.joined(separator: " \u{00B7} ")
    case .board:
      let running = BoardPage.running(model.host, session: model)
      return running > 0 ? String(localized: "\(running) running") : nil
    case .subSessions:
      return SubSessionsPanelValue.detail(model.host, sessionId: model.id)
    }
  }

  // MARK: The title and the session menu

  /// Active side vertical bar edge on compact outer displays, resolved from iOS 27.1+ environment
  /// traits when available or strongly asymmetric horizontal safe-area insets otherwise.
  private var verticalBarEdge: SessionVerticalBarEdge? {
    SessionViewportLayout.resolveVerticalBarEdge(
      systemEdge: systemVerticalBarEdge,
      leadingSafeArea: viewportMeasurement.leadingSafeArea,
      trailingSafeArea: viewportMeasurement.trailingSafeArea,
      inSplitLayout: inSplitLayout
    )
  }

  /// Extra trailing clearance keeping the outline scrubber clear of a right-edge vertical bar.
  private var outlineTrailingClearance: CGFloat {
    CGFloat(SessionViewportLayout.outlineTrailingInset(verticalBarEdge: verticalBarEdge))
  }

  /// Leading inset for right-aligned user bubbles, preserving 59 pt on standard screens and
  /// scaling smoothly on narrower outer displays.
  private var userBubbleLeadingInset: CGFloat {
    CGFloat(SessionViewportLayout.userBubbleLeadingInset(containerWidth: viewportMeasurement.width))
  }

  /// The title's room: bounded to the measured safe width and adapted for horizontal vs vertical bars.
  private var titleWidth: CGFloat {
    CGFloat(
      SessionViewportLayout.titleWidth(
        containerWidth: viewportMeasurement.width,
        hasBackButton: hasBackButton,
        hasWaitingBadge: waitingElsewhere > 0,
        verticalBarEdge: verticalBarEdge
      )
    )
  }

  /// The session a sub-session is under; a sub-agent's page names its own.
  private var parent: SessionSummary? {
    (summary?.parentId ?? model.session?.parentId).flatMap { model.host.summary($0) }
  }

  private var displayTitle: String {
    sessionTitle(summary: summary, session: model.session) ?? String(localized: "New session")
  }

  @ViewBuilder private var titleItem: some View {
    if renaming {
      TextField("Title", text: $newTitle)
        .font(.headline)
        .multilineTextAlignment(.center)
        .foregroundStyle(Palette.ink)
        .focused($titleFocused)
        .submitLabel(.done)
        .onSubmit(finishRename)
        .kettuOnChange(of: titleFocused) { _, focused in
          if !focused { finishRename() }
        }
        .frame(maxWidth: titleWidth)
        .task {
          // Focus waits for the menu to finish closing, or the keyboard does not come up.
          try? await Task.sleep(for: .milliseconds(400))
          titleFocused = true
        }
    } else if isStep {
      Button {
        toggle(.session)
      } label: {
        StepTitleLabel(title: step?.stepName ?? displayTitle, branch: step?.summary?.branch ?? summary?.branch)
          .frame(maxWidth: titleWidth)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the session menu")
    } else if model.session?.origin == .subagent {
      SessionTitleLabel(
        title: displayTitle, branch: nil, pr: nil,
        subagentOf: model.session?.parentId.flatMap { model.host.summary($0)?.title }
          ?? String(localized: "its session")
      )
      .frame(maxWidth: titleWidth)
    } else {
      Button {
        toggle(.session)
      } label: {
        SessionTitleLabel(
          title: displayTitle, branch: summary?.branch, pr: summary?.pr, subSessionOf: parent?.shownTitle,
          connecting: model.host.signal.isBusy || backOnline ? model.host : nil, back: backOnline,
          openOn: (viewers?.count ?? 0) + 1, showViewers: { toggle(.viewers) }
        )
        .frame(maxWidth: titleWidth)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the session menu")
    }
  }

  private func startRename() {
    newTitle = summary?.title ?? model.session?.title ?? ""
    renaming = true
  }

  /// Saves the title typed in the bar; an empty one goes back to the agent's own.
  private func finishRename() {
    guard renaming else { return }
    renaming = false
    titleFocused = false
    let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed != (summary?.title ?? "") { model.rename(trimmed) }
  }

  /// What a turn needs now: Retry once it failed.
  private var canRetry: Bool {
    guard let session = model.session, !session.status.isRunning, model.host.state.isConnected else { return false }
    return session.status == .failed || session.error != nil || Self.endsInError(model.entries)
  }

  /// The session's menu, right under its title: what is needed now in its own group, Delete last
  /// in red.
  private func sessionMenu(_ summary: SessionSummary, maxHeight: CGFloat?, width: CGFloat = 286) -> some View {
    let muted = NotificationsModel.shared.states[model.host.id]?.choices.muted.contains(summary.id)
    func row(_ title: Text, _ icon: ImageResource, tint: Color? = nil, action: @escaping () -> Void) -> some View {
      MenuButton(title: title, tint: tint) {
        menu = nil
        action()
      } lead: {
        Image(icon: icon).font(Typography.icon(18))
          .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
      }
    }
    // A step's session goes with its task: no pin, archive or delete of its own.
    let task = step?.summary
    return MenuCard(maxHeight: maxHeight) {
      if let session = model.session {
        menuHeader(session)
        MenuRule()
      }
      if let task {
        row(Text("Open \(task.title)"), .flowchart) { openTask(task.id) }
        MenuRule()
      } else if summary.isBotWork {
        if let botId = summary.bot?.botId, model.host.bot(botId) != nil {
          row(Text("Open Bot chat"), .bot) {
            app.open(BotRef(hostId: model.host.id, botId: botId))
          }
        }
        row(Text("Move to regular session"), .unlink) {
          Task {
            let ok = await model.host.detachBotSession(summary.id)
            if ok {
              toast = MarketToast(text: String(localized: "Moved to regular sessions"), ok: true)
            }
          }
        }
        MenuRule()
      } else if let parent {
        row(Text("Back to \(parent.shownTitle)"), .back) {
          app.open(.session(SessionRef(hostId: model.host.id, sessionId: parent.id)))
        }
        MenuRule()
      }
      row(Text("Find in session"), .search) { model.finding = true }
      if model.session?.sideChat != nil {
        row(Text("Side chat"), .sideChat) { model.sideChatOpen = true }
      }
      row(Text("Session info"), .info) { model.infoOpen = true }
      MenuRule()
      row(Text("Rename…"), .edit, action: startRename)
      // The computer pins and archives only top-level sessions; a sub-session goes with its parent.
      if !isStep, summary.parentId == nil {
        row(summary.pinnedAt == nil ? Text("Pin") : Text("Unpin"), summary.pinnedAt == nil ? .pin : .unpin) {
          model.host.pin(summary.id, summary.pinnedAt == nil)
        }
      }
      if canFork(summary) {
        row(Text("Fork"), .gitFork) {
          Task {
            if let id = await model.host.fork(summary.id) { model.forked = id }
          }
        }
      }
      row(Text("New sub-session"), .subsession) { app.open(.newSubSession(ref)) }
      row(summary.attention == .unread ? Text("Mark as read") : Text("Mark as unread"), .circle) {
        model.host.markUnread(summary.id, summary.attention != .unread)
      }
      if let muted {
        row(muted ? Text("Unmute") : Text("Mute"), muted ? .bell : .bellOff) {
          Task { try? await NotificationsModel.shared.setMuted(!muted, session: summary.id, on: model.host) }
        }
      }
      let prs = summary.menuPullRequests
      if prs.count > 1 {
        MenuButton(title: Text("Pull requests")) {
          withAnimation(.easeOut(duration: 0.15)) { menuPullRequests = true }
        } lead: {
          MenuIcon(.pr)
        } trail: {
          Text(prs.count, format: .number)
          Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(.tertiary)
        }
      } else if let pr = prs.first {
        row(Text("Open pull request #\(pr.number)"), .pr) {
          pullRequest = PullRequestTarget(url: pr.url)
        }
      }
      if model.session?.status.isRunning == true {
        row(Text("Stop"), .stop, action: model.stop)
      }
      if canRetry {
        row(Text("Retry"), .refresh, action: model.retry)
      }
      MenuRule()
      if let resume = ResumeCommand.of(summary) {
        row(Text("Copy resume command"), .copy) {
          UIPasteboard.general.string = resume
          toast = MarketToast(text: String(localized: "Copied the resume command"), ok: true)
        }
      }
      row(Text("Copy session ID"), .copy) {
        UIPasteboard.general.string = summary.id
        toast = MarketToast(text: String(localized: "Copied the session ID"), ok: true)
      }
      if !isStep {
        if summary.parentId == nil, summary.worktree?.canRemove == true {
          row(Text("Remove worktree…"), .folderRemove) { removingWorktree = summary }
        }
        if summary.parentId == nil {
          row(Text("Archive"), .archive) {
            app.archive(model.host, summary)
            goBack()
          }
        }
        row(Text("Delete…"), .trash, tint: Palette.dangerStrong) { deleting = true }
      }
    }
    .frame(width: width)
  }

  /// The session's agent, its model and how much of the context it holds, over the menu.
  private func menuHeader(_ session: SessionView) -> some View {
    let model = session.config.first { $0.category == .model }?.valueName
    let used = session.usage.map { UsageText.tokens($0.used) }
    return HStack(spacing: 11) {
      AgentMark(session.agentId, size: 18)
        .frame(width: 28, height: 28)
        .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous)) }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: self.model.host.agentName(session.agentId))
          .font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
        let line = [model, used.map { String(localized: "\($0) tokens") }].compactMap(\.self)
        if !line.isEmpty {
          Text(verbatim: line.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Palette.ink3)
        }
      }
      .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.top, 6)
    .padding(.bottom, 8)
    .accessibilityElement(children: .combine)
  }

  /// Whether the agent forks a whole session; a host that does not say keeps Fork, as before.
  private func canFork(_ summary: SessionSummary) -> Bool {
    model.host.agents.first { $0.id == summary.agentId }?.capabilities?.forkSession != false
  }
}

/// A menu that opens from the session's bar.
private enum BarMenu {
  case session, panel, viewers
}

/// Runs one eased scroll to the end at a time: output that comes while one runs is caught up when
/// it ends, so a reply being written does not restart the ease with every update.
private final class FollowPace {
  static let ease = 0.16
  private var until = ContinuousClock.now
  private var waiting = false
  private var pendingStep: (() -> Void)?
  private var task: Task<Void, Never>?

  isolated deinit {
    task?.cancel()
    task = nil
  }

  func run(_ step: @escaping () -> Void) {
    let now = ContinuousClock.now
    guard now >= until else {
      pendingStep = step
      guard !waiting else { return }
      waiting = true
      let at = until
      task?.cancel()
      task = Task { @MainActor [weak self] in
        try? await Task.sleep(until: at, clock: .continuous)
        guard let self, !Task.isCancelled else { return }
        self.waiting = false
        self.task = nil
        guard let next = self.pendingStep else { return }
        self.pendingStep = nil
        self.run(next)
      }
      return
    }
    until = now + .seconds(Self.ease)
    step()
  }

  func cancel() {
    waiting = false
    pendingStep = nil
    task?.cancel()
    task = nil
  }
}

/// The count of other sessions waiting, in the fox orange, beside the back arrow.
private struct BackCount: View {
  let count: Int

  var body: some View {
    CountBadge(count: count)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
  }
}

/// The session menu's Delete, which asks first and closes the session once it is gone.
private struct DeleteFromTitle: ViewModifier {
  @Binding var isPresented: Bool
  let host: HostModel
  let summary: SessionSummary?
  let deleted: () -> Void

  func body(content: Content) -> some View {
    WithPerceptionTracking {
      if let summary {
        content.deleteSessionAlert(isPresented: $isPresented, host: host, summary: summary, deleted: deleted)
      } else {
        content
      }
    }
  }
}

/// Whether the view is in a window, which on iPhone is whether it is on screen. SwiftUI's
/// `onDisappear` is not that: from the second session pushed from the list on, it runs for the new
/// screen right after its `onAppear`, while the screen stays in front. While the view lives, in
/// front or under a screen pushed over it, it holds the session's thread, so going back finds the
/// thread where it was left.
private struct WindowPresence: UIViewRepresentable {
  let app: AppModel
  let screen: UUID
  let model: SessionModel
  let changed: (Bool) -> Void

  func makeUIView(context: Context) -> PresenceView {
    let view = PresenceView()
    view.isUserInteractionEnabled = false
    view.app = app
    view.screen = screen
    view.changed = changed
    view.hold(model)
    return view
  }

  func updateUIView(_ view: PresenceView, context: Context) {
    view.app = app
    view.screen = screen
    view.changed = changed
    view.hold(model)
  }

  final class PresenceView: UIView {
    weak var app: AppModel?
    var screen: UUID?
    var changed: ((Bool) -> Void)?
    private var inWindow = false
    private var reportedInWindow = false
    private var pendingVisibility: Task<Void, Never>?
    private var held: SessionModel?

    func hold(_ model: SessionModel) {
      guard held !== model else { return }
      let previous = held
      held = model
      model.screenMade()
      if let previous {
        Task { @MainActor in previous.screenGone() }
      }
    }

    isolated deinit {
      pendingVisibility?.cancel()
      pendingVisibility = nil
      // Perform teardown asynchronously with Sendable references so deallocation never touches
      // SwiftUI `@State` or triggers re-entrant AttributeGraph updates.
      if reportedInWindow {
        reportedInWindow = false
        let app = app
        let screen = screen
        let model = held
        Task { @MainActor in
          if let screen {
            app?.sessionUnfocused(screen)
            model?.disappear(screen)
          }
          AudioPlayback.shared.stop()
        }
      }
      if let previous = held {
        held = nil
        Task { @MainActor in previous.screenGone() }
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      let next = window != nil
      guard next != inWindow else { return }
      inWindow = next
      pendingVisibility?.cancel()
      // Defer state mutations out of UIKit's window-transition and SwiftUI's UpdateCycle pass
      // to avoid re-entrant AttributeGraph updates during rapid session switches.
      pendingVisibility = Task { @MainActor [weak self] in
        guard let self, !Task.isCancelled else { return }
        guard self.inWindow == next, self.reportedInWindow != next else { return }
        self.reportedInWindow = next
        self.changed?(next)
      }
    }
  }
}

/// The outline's list over the thread. A view of its own, so the message being read, which changes
/// as the thread scrolls, redraws the list only while it is open and never the session screen.
private struct OutlineListLayer: View {
  let rows: [OutlineRow]
  let track: OutlineTrack
  /// The height the list opens at, level with the bar's thumb.
  let anchorY: CGFloat
  /// Extra trailing clearance when a vertical bar occupies the trailing display edge.
  var trailingClearance: CGFloat = 0
  @Binding var open: Bool
  let time: (String) -> Double?
  let pick: (String) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    WithPerceptionTracking {
      GeometryReader { geometry in
        let containerWidth = GeometrySafety.nonNegativeFinite(geometry.size.width)
        let containerHeight = GeometrySafety.nonNegativeFinite(geometry.size.height)
        let safeAnchorY = GeometrySafety.finite(anchorY)
        ZStack(alignment: .topTrailing) {
          if open {
            // A session opens at its latest message, until scrolling says otherwise.
            let current = track.position()?.entryId ?? rows.last?.entryId
            let index = rows.firstIndex { $0.entryId == current } ?? max(0, rows.count - 1)
            let maxHeight = min(
              OutlineList.tallest,
              max(OutlineList.rowHeight + OutlineList.inset * 2, containerHeight - 16)
            )
            let listTrailing = 22 + GeometrySafety.nonNegativeFinite(trailingClearance)
            let listWidth = CGFloat(
              SessionViewportLayout.outlineListWidth(
                containerWidth: Double(containerWidth),
                trailingInset: Double(listTrailing)
              )
            )
            let height = OutlineList.height(rows.count, maxHeight: maxHeight)
            // A list that scrolls puts its current row in the middle.
            let row =
              height >= maxHeight
              ? height / 2 : OutlineList.inset + (CGFloat(index) + 0.5) * OutlineList.rowHeight
            let top = GeometrySafety.clamped(safeAnchorY - row, min: 8, max: max(8, containerHeight - height - 8))
            let anchor = UnitPoint(x: 1, y: GeometrySafety.clamped((safeAnchorY - top) / max(1, height), min: 0, max: 1))
            Color.clear.contentShape(Rectangle()).onTapGesture { open = false }
              .accessibilityHidden(true)
            OutlineList(rows: rows, reading: current, time: time, pick: pick, maxHeight: maxHeight, width: listWidth)
              .padding(.trailing, listTrailing)
              .padding(.top, top)
              .transition(reduceMotion ? .opacity : .scale(scale: 0.12, anchor: anchor).combined(with: .opacity))
          }
        }
        .frame(width: containerWidth, height: containerHeight, alignment: .topTrailing)
      }
    }
  }
}

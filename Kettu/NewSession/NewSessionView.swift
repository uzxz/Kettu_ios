import KettuKit
import SwiftUI

/// Where New session opens: anywhere, or in one host's project.
struct NewSessionTarget: Identifiable, Hashable {
  let id = UUID()
  var hostId: String?
  var projectPath: String?
  /// The agent picked where the session was asked for, as in a share.
  var agentId: String?
  /// What was shared to Kettu for this session: the first message, and pictures and files that go
  /// with it once its host is connected.
  var draft = ""
  var files: [SharedFile] = []

  static func == (a: NewSessionTarget, b: NewSessionTarget) -> Bool { a.id == b.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// New session, a pushed page on iPhone and a sheet on iPad: the fox and the desktop's greeting,
/// the sessions to pick up, then the session page's composer, part for part, riding the keyboard:
/// attach, mode, model and send in the box, and on its tray where it runs, the computer, the
/// project and Local or Worktree. All of it is filled in from the last session. With a workflow
/// chosen from the + menu the message starts a task instead: the workflow takes the mode's place,
/// who does each step takes the greeting's, and the tray names the task's new worktree.
struct NewSessionView: View {
  let target: NewSessionTarget
  /// Pushed on a stack, which gives it its bar and the way back; else it brings its own.
  var pushed = false
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var prompt = ""
  @State private var hostId: String?
  @State private var projectPath: String?
  /// No project: the session runs in a scratch folder of its own, as on a host with no projects yet.
  @State private var noProject = false
  @State private var agentId = "claude-code"
  /// The role the session starts as, and the model and effort it suggested that are still to set.
  @State private var role: KettuRole?
  @State private var roleModel: String?
  @State private var roleEffort: String?
  @State private var values: [String: ConfigValue] = [:]
  /// What the host's prepared session was opened for; its options show while that is still shown.
  @State private var preparedFor: String?
  /// The picks on their way to the prepared session, which the first message waits for.
  @State private var setting: [Task<Void, Never>] = []
  @State private var starting = false
  @State private var failure: String?
  @State private var focused = false
  /// The mode, model or project menu open right at its button.
  @State private var card: Card?
  /// The project's tray item, where its menu opens.
  @State private var projectFrame: CGRect = .zero
  @State private var computerFrame: CGRect = .zero
  @State private var projectMenuWidth: CGFloat = 0
  @State private var choosingWorkflow = false
  @State private var area: CGRect = .zero
  @State private var controlTop: CGFloat = 0
  @State private var safeTop: CGFloat?
  @State private var keyboard = KeyboardInsetObserver()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  /// The pictures and files for the first message, added on the host they were picked for.
  @State private var drafts: DraftAttachments?
  /// Whether the box is kept on this iPhone as New session's draft: from the start on a page
  /// opened empty, once the user changes what a page opened with, and no longer once it went.
  @State private var keeping = Keeping.notYet
  @State private var sharedAdded = false
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false
  /// The workflow chosen for each project, as the desktop remembers it.
  @State private var workflowChoice = WorkflowChoice()
  @State private var pace = Pace.balanced
  /// Who does steps of the task being written, for this task only, by step id.
  @State private var taskPins: [String: StepPick] = [:]
  /// Where the project's checkout is: its branch, or a detached commit; nil outside Git.
  @State private var gitBase: String?
  /// The project's repository as last read, which the worktree choice cuts from.
  @State private var gitStatus: GitStatus?
  @State private var choosingWorktree = false
  @State private var openingFolder = false
  @State private var picking: StepChoice?
  private enum Card { case model, mode, project, computer }
  private enum Keeping { case notYet, on, sent }
  /// A page opened from the page's menus, over it.
  @State private var route: AppRoute?

  private var hosts: [HostModel] { app.hosts.filter { $0.state.isConnected } }
  /// The hosts this device is paired with; one that removed this device is no longer.
  private var paired: [HostModel] { app.hosts.filter { !$0.wasRemoved } }
  private var host: HostModel? { hosts.first { $0.id == hostId } ?? hosts.first }
  /// The project picked, or the host's first while none is, as when a host connects meanwhile.
  private var project: String? { noProject ? nil : projectPath ?? host?.projects.first?.path }
  private var agents: [AgentStatus] { host?.agents.menuAgents ?? [] }
  /// The agent picked, or the menu's first when the host cannot start that one.
  private var agent: String? { agents.contains { $0.id == agentId } ? agentId : agents.first?.id }
  /// The draft's attachments while their host is the one the session starts on; they wait while it
  /// is offline and another stands in.
  private var attachments: DraftAttachments? { drafts?.host === host ? drafts : nil }
  /// The computer, agent and folder the session would start with.
  private var startKey: String { "\(host?.id ?? "")\n\(agent ?? "")\n\(project ?? "")" }
  /// The host's prepared session, once it answered for what the page shows.
  private var preparedSession: SessionSummary? {
    guard preparedFor == startKey, let held = host?.prepared, held.agentId == agent else { return nil }
    return held
  }
  /// The agent's options at the values picked here: the prepared session's, which follow the
  /// model picked, and until it answers the ones the host last saw of the agent.
  private var options: [ConfigOption] {
    let known = host?.agentOptions.first { $0.agentId == agent }
    if let config = preparedSession?.prepared?.config {
      return config.showing(picks: values, levels: known?.levels ?? [:])
    }
    return known?.startConfig(picks: values) ?? []
  }
  private var mode: ConfigOption? { options.first { $0.category == .mode } }
  private var library: WorkflowLibrary? { host.map(WorkflowLibrary.of) }
  /// The workflow the message starts a task through: one chosen for the project that can start
  /// tasks; a task needs a project.
  private var workflow: (entry: WorkflowEntry, workflow: Workflow)? {
    guard let host, let project, let id = workflowChoice.chosen(host: host.id, project: project),
      let entry = library?.entry(id), entry.block == nil, let workflow = entry.workflow
    else { return nil }
    return (entry, workflow)
  }
  /// The project's checkout while it can have a worktree: a repository with a commit, for a
  /// session rather than a task, which always gets its own.
  private var worktreePlace: WorktreePlace? {
    guard workflow == nil, let host, let project, let gitStatus, gitStatus.projectPath == project,
      gitStatus.repo != nil, gitStatus.head.oid != nil
    else { return nil }
    return WorktreePlace(host: host.id, project: project, status: gitStatus)
  }

  /// The project's next session starts in a new worktree.
  private var inWorktree: Bool {
    guard let host, let project, workflow == nil else { return false }
    return WorktreeChoice.shared.inWorktree(host: host.id, project: project)
  }

  /// The first step goes to the agent the page shows, which must be one that works on steps.
  private var firstOff: Bool {
    guard let workflow, workflow.workflow.steps.first?.by == .agent else { return false }
    return !(agent.map(StepAgents.canDoSteps) ?? false)
  }

  var body: some View {
    WithPerceptionTracking {
      contentWithSheets
    }
  }

  private var rootContent: some View {
    Group {
      if pushed {
        page
      } else {
        NavigationStack {
          page.toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Close", icon: .close) { dismiss() }
            }
          }
        }
      }
    }
    .alert(
      workflow == nil ? "Couldn't start the session" : "Couldn't start the task",
      isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
    .attachmentPickers(attachments, photos: $choosingPhotos, camera: $takingPhoto, files: $choosingFiles)
    .onAppear(perform: handleAppear)
  }

  private var contentWithTasks: some View {
    rootContent
      .kettuOnChange(of: hostId) {
        if let host, !host.projects.contains(where: { $0.path == projectPath }) {
          projectPath = host.projects.first?.path
        }
        // The model and options picked belong to the computer left: an agent of the same name on
        // another is its own, with its own account and models.
        values = [:]
      }
      .kettuOnChange(of: host?.id, initial: true) { followHost() }
      .task(id: "\(host?.id ?? "")/\(project ?? "")") { await readBranch() }
      .task(id: startKey) { await followPrepared() }
      .task(id: host?.id) { await library?.follow() }
      .task(id: host?.id) {
        guard let host else { return }
        await HostPlugins.of(host).follow()
      }
      .kettuOnChange(of: options) { applyRoleSuggests() }
      .kettuOnChange(of: hostId) { role = nil }
      .kettuOnChange(of: workflow?.entry.id, initial: true) { firstToStepAgent() }
      .kettuOnChange(of: agents.map(\.id)) { firstToStepAgent() }
  }

  private var contentWithSheets: some View {
    contentWithTasks
      .sheet(item: $picking) { choice in
        WithPerceptionTracking {
          if let host { stepSheet(choice, host: host) }
        }
      }
      .sheet(isPresented: $choosingWorktree) {
        WithPerceptionTracking {
          if let host, let worktreePlace { WorktreeSheet(host: host, place: worktreePlace) }
        }
      }
      .sheet(isPresented: $choosingWorkflow) {
        WithPerceptionTracking {
          if let host, let library {
            WorkflowSheet(
              library: library, chosen: workflow?.entry.id, pace: $pace, choose: chooseWorkflow,
              open: { route = .workflow(hostId: host.id, workflowId: $0) },
              findMore: { route = .marketplace(hostId: host.id, tab: .workflows) })
          }
        }
      }
      .sheet(isPresented: $openingFolder) {
        WithPerceptionTracking {
          if let host {
            HostFolderBrowser(
              host: host,
              note: Text(
                "The project stays on \(host.displayName) and is not copied to this \(UIDevice.current.model); the agent reads and writes it there."
              )
            ) { path in
              let added = try await host.client.addProject(path)
              projectPath = added.path
              noProject = false
            }
          }
        }
      }
      .task(id: "\(host?.id ?? "")/\(project ?? "")/\(inWorktree)") {
        // A branch named for the send needs the project's template even while the sheet is closed.
        guard inWorktree, let host, let project, WorktreeChoice.shared.template(host: host.id, project: project) == nil
        else { return }
        await WorktreeChoice.shared.readTemplate(host.client, host: host.id, project: project)
      }
  }

  private func handleAppear() {
    if keeping == .notYet, target.draft.isEmpty, target.files.isEmpty {
      restoreDraft()
      keeping = .on
    }
    if prompt.isEmpty { prompt = target.draft }
    let last = app.lastSessionPlace
    if hostId == nil {
      let lastHostId: String? = last.flatMap { place in
        hosts.contains(where: { $0.id == place.host.id }) ? place.host.id : nil
      }
      hostId = target.hostId ?? lastHostId ?? hosts.first?.id
    }
    if projectPath == nil {
      let lastProject: String? = last?.host.id == hostId ? last?.projectPath : nil
      projectPath = target.projectPath ?? lastProject ?? host?.projects.first?.path
    }
    if let picked = target.agentId {
      agentId = picked
    } else if let last, last.host.id == hostId {
      agentId = last.agentId
    }
    // The sheet opens for typing; the pushed page shows its projects first.
    if !pushed { focused = true }
  }

  private var page: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if let workflow, let host {
          // With a workflow chosen, who does each step takes the greeting's place.
          TaskSteps(
            entry: workflow.entry, workflow: workflow.workflow, host: host, base: gitBase, pace: $pace,
            taskPins: taskPins, first: firstPick, notes: taskNotes, choose: { picking = $0 },
            pinEvery: { route = .workflow(hostId: host.id, workflowId: workflow.entry.id) })
        } else {
          NewSessionHero()
          if let host, let sharedBy = host.info.sharedBy {
            Text("Runs on \(sharedBy)'s host, signed in with \(sharedBy)'s agent account.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
              .frame(maxWidth: .infinity)
              .padding(.horizontal, 28)
              .padding(.top, 10)
          }
          if hosts.isEmpty {
            noHost.padding(.top, 22)
          } else if !noAgent && prompt.isEmpty {
            // Once a message is being written, the sessions to pick up give way to it.
            PickUpList().padding(.top, 22).transition(.opacity)
          }
        }
      }
      .padding(.bottom, 24)
    }
    .kettuDefaultScrollAnchor(workflow == nil ? .top : .bottom)
    .scrollDismissesKeyboard(.interactively)
    .kettuOnScrollPhaseChange { _, phase in
      if phase == .idle { keyboard.reconcileIfNeeded() }
    }
    .listGround()
    .allowsHitTesting(card == nil)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 0) {
        VStack(spacing: 10) {
          if let host, noAgent {
            AgentGuide(host: host) { route = $0 }
          } else if app.star.shown(app) && prompt.isEmpty && (attachments?.isEmpty ?? true) {
            StarLine()
              .padding(.horizontal, 20)
              .transition(.opacity.combined(with: .offset(y: 4)))
          }
          composer
        }
        .background {
          let ground = Palette.app
          LinearGradient(
            stops: [.init(color: ground.opacity(0), location: 0), .init(color: ground, location: 0.3)],
            startPoint: .top, endPoint: .bottom
          )
          .padding(.top, -24)
          .ignoresSafeArea(edges: .bottom)
        }
        KeyboardInsetSpacer(observer: keyboard)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
    .navigationTitle("New session")
    .navigationBarTitleDisplayMode(.inline)
    .measureMenuSafeTop($safeTop)
    .kettuNavigationDestination(item: $route) { RouteView(route: $0) }
    .kettuOnChange(of: route) { _, next in if next != nil { card = nil } }
    .kettuOnChange(of: openingFolder) { _, open in if open { card = nil } }
    .kettuOnChange(of: choosingWorktree) { _, open in if open { card = nil } }
    .kettuOnChange(of: choosingWorkflow) { _, open in if open { card = nil } }
    .onDisappear { card = nil }
    .animation(.easeOut(duration: 0.2), value: prompt.isEmpty)
    .task { if app.star.shown(app) { await app.star.refresh(app) } }
    .kettuOnChange(of: prompt) { keepDraft() }
    .kettuOnChange(of: drafts?.saved.items) { keepDraft() }
    .task(id: attachments.map(ObjectIdentifier.init)) { await attachments?.confirmRestored() }
  }

  /// The chosen computer has no agent to start with, so the install guide shows.
  private var noAgent: Bool { host != nil && agents.isEmpty && workflow == nil }

  /// Starts on another computer; what was attached on the one before can't go with it.
  private func choose(_ picked: HostModel) {
    if picked.id != host?.id {
      drafts?.removeAll()
      drafts = nil
    }
    hostId = picked.id
  }

  // MARK: The composer

  private var composer: some View {
    ComposerTray {
      VStack(alignment: .leading, spacing: 10) {
        if let attachments, !attachments.isEmpty {
          AttachmentTray(attachments: attachments).padding(.horizontal, 8)
        }
        PlainTextEditor(
          placeholder: "Describe a task…", text: $prompt, lines: 2...6, isFocused: $focused, style: .callout,
          returnToSend: returnToSend, canSubmit: canStart, onSubmit: start
        )
        .padding(.horizontal, 8)
        controls
          .onGeometryChange(for: CGFloat?.self) {
            let frame = $0.frame(in: .named(ComposerCard.space))
            return GeometrySafety.isValidRect(frame) ? frame.minY : nil
          } action: { top in
            guard let top, GeometrySafety.valueChangedMeaningfully(from: controlTop, to: top) else { return }
            controlTop = top
          }
      }
    } row: {
      HStack(spacing: 14) {
        computerItem
        projectItem.layoutPriority(-1)
        placeItem.layoutPriority(-2)
      }
      Spacer(minLength: 0)
    } note: {
      if inWorktree, let worktreePlace, !prompt.isEmpty {
        WorktreeTrayNote(place: worktreePlace)
      }
    }
    .coordinateSpace(name: ComposerCard.space)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: area, to: frame) {
        area = frame
      }
    }
    .overlay(alignment: .bottom) { cardLayer }
    .keyboardAway(while: card == .model, focused: $focused)
  }

  /// Attach and the mode on the left, the model and send on the right, as in a session.
  private var controls: some View {
    HStack(spacing: 6) {
      // A task takes text only, so nothing can be attached while a workflow is chosen.
      AttachMenu(
        attachments: workflow == nil ? attachments : nil, commands: [], addCommand: { _ in },
        choosePhotos: { choosingPhotos = true }, takePhoto: { takingPhoto = true },
        chooseFiles: { choosingFiles = true }, workflow: workflowAction)
      if let workflow {
        Button {
          choosingWorkflow = true
        } label: {
          WorkflowChipLabel(name: workflow.entry.shownName)
        }
        .buttonStyle(ComposerChipStyle(filled: true, open: choosingWorkflow))
        .layoutPriority(1)
        .accessibilityLabel(Text("Workflow, \(workflow.entry.shownName)"))
      } else if let mode {
        Button {
          toggle(.mode)
        } label: {
          // The mode gives way to its icon before the model's name is cut.
          ViewThatFits(in: .horizontal) {
            ModeChipLabel(mode: mode)
            ModeChipLabel(mode: mode, compact: true)
          }
        }
        .buttonStyle(ComposerChipStyle(filled: true, open: card == .mode))
        .layoutPriority(1)
        .accessibilityLabel(Text("Mode, \(mode.valueName)"))
      } else if noAgent {
        // Where the mode will be once an agent is installed.
        HStack(spacing: 6) {
          Image(icon: .shield).font(Typography.icon(16))
          Text("Ask")
        }
        .font(.system(size: 14))
        .foregroundStyle(Palette.threadText)
        .padding(.horizontal, 8)
        .frame(height: 34)
        .opacity(0.45)
        .accessibilityHidden(true)
      }
      Spacer(minLength: 0)
      // Every step runs in its own agent's start mode, so the first step's agent sits in its row.
      if workflow == nil, let agent, let host {
        Button {
          toggle(.model)
        } label: {
          ModelChipLabel(agentId: agent, options: options, fallback: host.agentName(agent), role: role?.title)
        }
        .buttonStyle(ComposerChipStyle(open: card == .model, inset: 10))
        .layoutPriority(2)
        .accessibilityLabel(ComposerOptions.modelLabel(options, fallback: host.agentName(agent)))
      } else if noAgent {
        Text("No agent").font(.system(size: 14)).foregroundStyle(Palette.faint).padding(.horizontal, 8)
      }
      Button(action: start) {
        if starting {
          ProgressView().frame(width: 34, height: 34)
        } else {
          SendFace(face: canStart ? .send : .idle)
        }
      }
      .buttonStyle(.plain)
      .disabled(!canStart)
      .accessibilityLabel(workflow == nil ? "Start session" : "Start task")
    }
    .disabled(host == nil)
    .opacity(host == nil ? 0.38 : 1)
  }

  // MARK: Menus

  private func toggle(_ next: Card) {
    withAnimation(cardAnimation(opening: card != next)) { card = card == next ? nil : next }
  }

  private func closeCard() {
    withAnimation(cardAnimation(opening: false)) { card = nil }
  }

  private func cardAnimation(opening: Bool) -> Animation {
    if reduceMotion { return .easeOut(duration: 0.15) }
    return opening ? .spring(response: 0.3, dampingFraction: 0.82) : .easeOut(duration: 0.15)
  }

  /// The open menu over the page, right above its button, and under it a layer that closes the
  /// menu on a tap without passing the tap on.
  private var cardLayer: some View {
    let bounds = GeometrySafety.overlayVerticalBounds(area: area, controlTop: controlTop)
    let safeArea = GeometrySafety.isValidRect(area) ? area : .zero
    let safeComputerFrame = GeometrySafety.isValidRect(computerFrame) ? computerFrame : .zero
    let safeProjectFrame = GeometrySafety.isValidRect(projectFrame) ? projectFrame : .zero
    let above = bounds.above
    let bottom = bounds.bottom
    let controlRoom = FloatingMenuLayout.maxHeightAbove(
      anchorY: bounds.anchorY,
      containerTop: safeTop
    )
    let computerBounds = GeometrySafety.overlayVerticalBounds(
      area: safeArea, controlTop: safeComputerFrame.minY, extraBottom: 4
    )
    let computerBottom = computerBounds.bottom
    let computerRoom = FloatingMenuLayout.maxHeightAbove(
      anchorY: computerBounds.anchorY,
      containerTop: safeTop
    )
    let projectBounds = GeometrySafety.overlayVerticalBounds(
      area: safeArea, controlTop: safeProjectFrame.minY, extraBottom: 4
    )
    let projectBottom = projectBounds.bottom
    let projectRoom = FloatingMenuLayout.maxHeightAbove(
      anchorY: projectBounds.anchorY,
      containerTop: safeTop
    )
    return ZStack(alignment: card == .model ? .bottomTrailing : .bottomLeading) {
      if card == .model {
        ModelMenuScrim()
          .frame(height: above)
          .frame(maxHeight: .infinity, alignment: .top)
          .transition(.opacity)
      }
      if card != nil {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture(perform: closeCard)
          .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeCard() })
          .accessibilityHidden(true)
      }
      if card == .model, let agent, let host {
        ModelMenu(
          agentId: agent, host: host, options: options, running: false, set: pick,
          switchTo: { picked in
            agentId = picked
            values = [:]
            role = nil
            closeCard()
          }, agentTitle: "Agent", agentNote: nil, roles: HostPlugins.of(host).roles, activeRole: role?.ref,
          pickRole: chooseRole, close: closeCard, maxHeight: controlRoom
        )
        .frame(maxWidth: ModelMenuScrim.cardWidth)
        .padding(.horizontal, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomTrailing))
      } else if card == .mode, let mode {
        ModeMenu(option: mode, maxHeight: controlRoom) { value in
          pick(mode.id, .string(value))
          closeCard()
        }
        .padding(.leading, 44)
        .padding(.trailing, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomLeading))
      } else if card == .computer {
        // As wide as the screen allows, since each row ends with its computer's load.
        let width = FloatingMenuLayout.clampedWidth(
          naturalWidth: 420, minWidth: 232, maxWidth: 420, containerWidth: safeArea.width
        )
        let leading = FloatingMenuLayout.leadingOffset(
          anchorMinX: safeComputerFrame.minX, anchorLeadInset: 12, menuWidth: width, containerWidth: safeArea.width
        )
        computerMenu(maxHeight: computerRoom)
          .frame(width: width)
          .padding(.leading, leading)
          .padding(.bottom, computerBottom)
          .transition(cardTransition(anchor: .bottomLeading))
      } else if card == .project, let host {
        // Under the item, moved left as far as its longest row needs, within the screen.
        let width = FloatingMenuLayout.clampedWidth(
          naturalWidth: projectMenuWidth, minWidth: 232, maxWidth: max(232, safeArea.width - 24),
          containerWidth: safeArea.width
        )
        let leading = FloatingMenuLayout.leadingOffset(
          anchorMinX: safeProjectFrame.minX, anchorLeadInset: 50, menuWidth: width, containerWidth: safeArea.width
        )
        projectMenu(host, maxHeight: projectRoom)
          .frame(width: width)
          .padding(.leading, leading)
          .padding(.bottom, projectBottom)
          .transition(cardTransition(anchor: .bottomLeading))
      }
    }
    .frame(height: bounds.totalHeight, alignment: .bottom)
    .frame(maxWidth: .infinity)
    .background(alignment: .bottomLeading) {
      // The project menu's own width, which places it.
      if card == .project, let host {
        projectMenu(host, maxHeight: nil)
          .fixedSize()
          .onGeometryChange(for: CGFloat.self) {
            GeometrySafety.nonNegativeFinite($0.size.width)
          } action: { width in
            if GeometrySafety.valueChangedMeaningfully(from: projectMenuWidth, to: width) {
              projectMenuWidth = width
            }
          }
          .hidden()
          .accessibilityHidden(true)
      }
    }
  }

  /// Grows from its button.
  private func cardTransition(anchor: UnitPoint) -> AnyTransition {
    reduceMotion ? .opacity : .scale(scale: 0.9, anchor: anchor).combined(with: .opacity)
  }

  // MARK: Where it runs

  /// The computer the session starts on, which opens the computers right above it.
  private var computerItem: some View {
    Button {
      toggle(.computer)
    } label: {
      TrayItem(title: host?.displayName ?? String(localized: "No computer"), picks: true) {
        if let host { HostIcon(host.info, size: 13, relativeTo: .footnote) }
      }
    }
    .buttonStyle(.plain)
    .disabled(hosts.isEmpty)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .named(ComposerCard.space))
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: computerFrame, to: frame) {
        computerFrame = frame
      }
    }
    .accessibilityLabel(Text("Computer, \(host?.displayName ?? "")"))
  }

  /// Every paired computer, with the CPU and memory of those online; offline ones are listed but
  /// can't be picked.
  private func computerMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight, scrollToID: host?.id) {
      ForEach(paired) { item in
        HostMenuItem(host: item, selected: item.id == host?.id, disabled: !item.state.isConnected) {
          choose(item)
          closeCard()
        }
        .id(item.id)
      }
    }
  }

  /// The project, which opens that computer's projects right above it.
  private var projectItem: some View {
    let name = project.map { host?.projectName($0) ?? $0 } ?? String(localized: "No project")
    let icon = project.flatMap { host?.projectIcon($0) }
    return Button {
      toggle(.project)
    } label: {
      TrayItem(title: name, picks: true) {
        ProjectIconMark(
          icon: icon,
          size: 15,
          fallback: .folder(),
          defaultIconTint: Palette.iconInk,
          dynamicType: false
        )
      }
    }
    .buttonStyle(.plain)
    .disabled(host == nil)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .named(ComposerCard.space))
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: projectFrame, to: frame) {
        projectFrame = frame
      }
    }
    .accessibilityLabel(Text("Project, \(name)"))
  }

  /// No project first, the computer's projects, then opening another folder on it.
  private func projectMenu(_ host: HostModel, maxHeight: CGFloat?) -> some View {
    let projects = host.projects
    let selectedID = project ?? ""
    return MenuCard(maxHeight: maxHeight, scrollToID: selectedID) {
      MenuButton(title: Text("No project"), on: project == nil) {
        choose(project: nil)
      } lead: {
        DashedFolder()
      }
      .id("")
      ForEach(projects) { item in
        // A name two projects share gets its folder beside it.
        let shared = projects.contains { $0.path != item.path && $0.name == item.name }
        MenuButton(title: Text(verbatim: item.name), on: project == item.path) {
          choose(project: item.path)
        } lead: {
          ProjectIconMark(
            icon: item.icon,
            size: 18,
            fallback: .line(Palette.control),
            defaultIconTint: Palette.iconInk
          )
        } trail: {
          if shared { Text(verbatim: Self.shortPath(item.path)).lineLimit(1).truncationMode(.head) }
        }
        .id(item.path)
      }
    } footer: {
      MenuRule()
      MenuButton(title: Text("Open a folder on \(host.displayName)…")) {
        closeCard()
        openingFolder = true
      } lead: {
        MenuIcon(.folderOpen)
      }
    }
  }

  private func choose(project path: String?) {
    projectPath = path
    noProject = path == nil
    closeCard()
  }

  /// Where the session works: Local or Worktree in a Git project, which opens its sheet; Local
  /// while the project's repository is not known, as the session would start; nothing without a
  /// project.
  @ViewBuilder private var placeItem: some View {
    if workflow != nil && gitBase != nil {
      // A task always works in a worktree of its own, so the choice is made for it.
      TrayItem(title: String(localized: "New worktree")) { Image(icon: .branch).font(Typography.icon(13)) }
        .accessibilityElement(children: .combine)
    } else if let worktreePlace {
      Button {
        choosingWorktree = true
      } label: {
        WorktreeTrayLabel(place: worktreePlace)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Where the session works"))
    } else if project != nil {
      TrayItem(title: String(localized: "Local")) { Image(icon: .branch).font(Typography.icon(13)) }
        .opacity(gitStatus == nil ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }
  }

  /// "~/code/habit-tracker" for a path in the home folder.
  static func shortPath(_ path: String) -> String {
    for prefix in ["/Users/", "/home/"] where path.hasPrefix(prefix) {
      let rest = path.dropFirst(prefix.count)
      guard let slash = rest.firstIndex(of: "/") else { return "~" }
      return "~" + rest[slash...]
    }
    return path
  }

  // MARK: The prepared session

  /// Keeps a prepared session open on the host for what the page shows, again after each
  /// reconnection, since the host drops it with the connection. It is let go when the page leaves
  /// or shows another start, not while a picker covers the page.
  private func followPrepared() async {
    guard let host, let agent else { return }
    let key = startKey
    let project = project
    setting = []
    host.claimPrepared(key)
    defer { host.releasePrepared(key) }
    let updates = host.updates()
    await openPrepared(on: host, agent: agent, project: project, key: key)
    for await update in updates {
      if case .connected = update { await openPrepared(on: host, agent: agent, project: project, key: key) }
    }
  }

  private func openPrepared(on host: HostModel, agent: String, project: String?, key: String) async {
    let sent = values
    // Not cancelled with the page, so a session the host opens meanwhile is still removed below.
    let opening = Task { try? await host.client.prepareSession(agentId: agent, projectPath: project, options: sent) }
    guard let summary = await opening.value else { return }
    guard key == startKey, !Task.isCancelled else {
      // Another page asking for the same start was given this same session.
      if !host.preparedClaimedByOthers(key) { try? await host.client.discardSession(summary.id) }
      return
    }
    host.hold(prepared: summary, for: key)
    preparedFor = key
    // It holds what was sent; what was picked while it opened goes to it now.
    for (id, value) in values {
      if sent[id] == value { values[id] = nil } else { set(id, value, on: summary.id, host: host) }
    }
  }

  /// Starts as a role: its suggested agent, then its model and effort once that agent's options are
  /// here. Each is a hint the person may change afterwards.
  private func chooseRole(_ picked: KettuRole) {
    role = picked
    roleModel = picked.suggests.model
    roleEffort = picked.suggests.effort
    if let wanted = picked.suggests.agent,
      let found = agents.first(where: { $0.id == wanted })
        ?? agents.first(where: { AgentMark.harness($0.id) == wanted })
    {
      if found.id != agent {
        agentId = found.id
        values = [:]
      }
    }
    applyRoleSuggests()
  }

  /// Sets the model a role suggested, then in the next pass its effort, which depends on the model.
  private func applyRoleSuggests() {
    guard role != nil, !options.isEmpty else { return }
    if let wanted = roleModel {
      roleModel = nil
      if let model = options.first(where: { $0.category == .model }),
        let value = RoleSuggests.choice(wanted, in: model)
      {
        pick(model.id, .string(value))
        return
      }
    }
    if let wanted = roleEffort {
      roleEffort = nil
      if let effort = options.first(where: { $0.category == .thoughtLevel && !$0.isBoolean }),
        let value = RoleSuggests.choice(wanted, in: effort)
      {
        pick(effort.id, .string(value))
      }
    }
  }

  private func pick(_ id: String, _ value: ConfigValue) {
    values[id] = value
    if let host, let session = preparedSession { set(id, value, on: session.id, host: host) }
  }

  private func set(_ id: String, _ value: ConfigValue, on sessionId: String, host: HostModel) {
    setting.append(
      Task {
        try? await host.client.setConfigOption(sessionId, optionId: id, value: value)
        // The session's own value shows from here on: this one, or the one it kept instead.
        if values[id] == value, preparedSession?.id == sessionId { values[id] = nil }
      })
  }

  // MARK: Start

  /// The project's repository, kept current while the page shows: the host's first answer can be
  /// its stale record from before it read the repository.
  private func readBranch() async {
    gitStatus = nil
    gitBase = nil
    guard let host, let project else { return }
    let watch = GitWatch(client: host.client, projectPath: project)
    let updates = host.updates()
    defer { Task { try? await watch.stop() } }
    if let status = try? await watch.status() { show(status) }
    for await update in updates {
      if let status = try? await watch.status(after: update) { show(status) }
    }
  }

  private func show(_ status: GitStatus) {
    gitStatus = status
    // A worktree needs a commit to cut from.
    gitBase = status.repo != nil && status.head.oid != nil ? status.head.branch ?? status.head.oid : nil
  }

  private var canStart: Bool {
    let hasText = !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let attached = attachments.map { !$0.isEmpty } ?? false
    if workflow != nil { return !starting && agent != nil && hasText && !attached && !firstOff }
    return !starting && host != nil && agent != nil && (hasText || attached) && (attachments?.isReady ?? true)
      && worktreeHold == nil
  }

  /// What holds the send back in the branch named for the new worktree.
  private var worktreeHold: WorktreeChoice.Hold? {
    guard inWorktree, let host, let project else { return nil }
    return WorktreeChoice.shared.hold(host: host.id, project: project)
  }

  /// Puts back what New session held when it was last left; its attachments come with the
  /// computer they were added on, unless the page opened on another.
  private func restoreDraft() {
    guard let saved = app.draftStore.newSessionDraft() else { return }
    prompt = saved.draft.text
    guard !saved.draft.items.isEmpty, let owner = saved.hostId.flatMap(app.host) else { return }
    let restored = DraftAttachments(host: owner, kept: true)
    restored.restore(saved.draft)
    if let other = target.hostId, other != owner.id {
      // They can't go with a session on another computer, as when another one is picked.
      restored.removeAll()
      return
    }
    drafts = restored
    hostId = owner.id
  }

  /// Keeps the box as New session's draft, so it outlives the page and the app.
  private func keepDraft() {
    switch keeping {
    case .sent: return
    case .notYet:
      guard prompt != target.draft || !(drafts?.isEmpty ?? true) else { return }
      keeping = .on
    case .on: break
    }
    let items = drafts?.saved.items ?? []
    app.draftStore.saveNewSession(
      SessionDraft(text: prompt, items: items), on: items.isEmpty ? nil : drafts?.host?.id)
  }

  /// Makes the attachments for the host the session starts on, unless the ones made already wait
  /// for theirs to be back; the first for the shared host take what was shared.
  private func followHost() {
    guard let host, drafts?.host !== host, drafts?.isEmpty ?? true || drafts?.host == nil else { return }
    let made = DraftAttachments(host: host, kept: true)
    drafts = made
    if !sharedAdded && host.id == target.hostId && !target.files.isEmpty {
      sharedAdded = true
      made.addShared(target.files)
    }
  }

  /// In place of the projects while no computer is connected: where each paired one stands, or,
  /// with none paired, the way to add one.
  @ViewBuilder private var noHost: some View {
    SectionTitle("No computer is connected")
    if paired.isEmpty {
      Button {
        app.pairing = PairingStart()
      } label: {
        HStack(spacing: 12) {
          Bubble { Image(icon: .plus).font(Typography.icon(14.5)).foregroundStyle(.secondary) }
          Text("Add a computer").foregroundStyle(Palette.control)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    ForEach(paired) { host in
      Row(title: Text(verbatim: host.displayName), note: Text(verbatim: host.statusLabel)) {
        ComputerMark(info: host.info, online: false)
      }
      .accessibilityElement(children: .combine)
    }
  }

  private func start() {
    if let workflow {
      startTask(workflow.entry)
      return
    }
    guard let host, let agent else { return }
    let projectPath = project
    starting = true
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = attachments
    let content: [UserContent] = (text.isEmpty ? [] : [.text(text)]) + (attachments?.content ?? [])
    let config = options
    let waiting = setting
    // A worktree chosen before the project's status is read is still a worktree.
    let worktree = projectPath.flatMap { path in
      gitStatus == nil || worktreePlace != nil
        ? WorktreeChoice.shared.request(host: host.id, project: path, current: worktreePlace?.current) : nil
    }
    Task {
      defer { starting = false }
      for task in waiting { await task.value }
      do {
        // The prepared session becomes the session. Every value the page shows goes along, so
        // one the host starts anew starts with exactly those.
        let summary = try await host.client.createSession(
          agentId: agent, projectPath: projectPath, options: options.startValues(picks: values), prompt: content,
          preparedId: preparedSession?.id, worktree: worktree, role: role?.ref)
        if worktree != nil { WorktreeChoice.shared.slug = nil }
        keeping = .sent
        app.draftStore.saveNewSession(SessionDraft(text: ""), on: nil)
        attachments?.sent()
        // The message shows at once, while the session's thread is read.
        host.session(summary.id).started(summary, config: config, prompt: content)
        app.openStarted(SessionRef(hostId: host.id, sessionId: summary.id))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  // MARK: A task

  /// Opens the Workflow sheet, for a project of a connected computer.
  private var workflowAction: (() -> Void)? {
    guard host != nil, library != nil, project != nil else { return nil }
    return { choosingWorkflow = true }
  }

  private func chooseWorkflow(_ id: String?) {
    guard let host, let project else { return }
    if id != workflow?.entry.id { taskPins = [:] }
    workflowChoice.choose(id, host: host.id, project: project)
  }

  /// Who does the first step: the agent the page shows, with its model and effort.
  private var firstPick: StepPick? { agent.map { StepPicks.of(agentId: $0, options: options) } }

  /// What keeps the task from starting.
  private var taskNotes: [String] {
    var notes: [String] = []
    if firstOff {
      notes.append(String(localized: "Only Claude Code and Codex agents work on workflow steps: choose one of them."))
    }
    if attachments.map({ !$0.isEmpty }) ?? false {
      notes.append(String(localized: "A task takes text only: remove the attachments to send it."))
    }
    return notes
  }

  /// With a workflow chosen, an agent that cannot work on steps gives way to one that can.
  private func firstToStepAgent() {
    guard firstOff, let capable = agents.first(where: { StepAgents.canDoSteps($0.id) }) else { return }
    agentId = capable.id
    values = [:]
  }

  /// Who does a step, for this task only: the first step's pick becomes the page's agent and its
  /// model and effort; another's is pinned for the task, or goes back to the workflow's.
  private func chose(_ pick: StepPick?, for choice: StepChoice, host: HostModel) {
    guard choice.index > 0 else {
      guard let pick else { return }
      if pick.agentId != agent {
        agentId = pick.agentId
        values = StepPicks.values(pick, on: host)
      } else {
        for (id, value) in StepPicks.values(pick, on: host) { self.pick(id, value) }
      }
      return
    }
    taskPins[choice.step.id] = pick
  }

  /// Who does a step, for this task only. The first step has no Auto, since it starts with the
  /// task; nor has a step the workflow's page pins, since only a pick can stand in for a pin.
  private func stepSheet(_ choice: StepChoice, host: HostModel) -> some View {
    let workflow = workflow?.workflow
    let pinned = self.workflow?.entry.pins[choice.step.id]
    let current = choice.index == 0 ? firstPick : taskPins[choice.step.id] ?? pinned
    return StepPickSheet(
      host: host, step: workflow?.shownName(choice.step.id) ?? choice.step.name, current: current,
      allowsAuto: choice.index > 0 && pinned == nil,
      autoNote: String(localized: "Picked by the agent that hands off to it, when it starts"),
      reviews: choice.step.reviewOf.map { workflow?.shownName($0) ?? $0 }
    ) { pick in
      chose(pick, for: choice, host: host)
    }
  }

  /// Starts the task: its first step on the page's agent and options but the mode, since every
  /// step works in the mode Kettu gives steps; in a Git project its worktree is cut from the
  /// branch checked out.
  private func startTask(_ entry: WorkflowEntry) {
    guard let host, let agent, let project else { return }
    starting = true
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let start = TaskStart(
      projectPath: project, workflowId: entry.id, text: text, pace: pace, agentId: agent,
      options: options.filter { $0.category != .mode }.startValues(picks: values),
      pins: taskPins.isEmpty ? nil : taskPins, worktree: gitBase.map { TaskStart.Worktree(base: $0, branch: nil) })
    let waiting = setting
    Task {
      defer { starting = false }
      for task in waiting { await task.value }
      do {
        let view = try await host.client.startTask(start)
        prompt = ""
        pace = .balanced
        taskPins = [:]
        app.openStarted(TaskRef(hostId: host.id, taskId: view.id))
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

extension AppModel {
  /// Where the latest session the user started runs: its computer, project and agent, which New
  /// session starts from.
  var lastSessionPlace: (host: HostModel, projectPath: String?, agentId: String)? {
    let latest = hosts.flatMap { host in host.visibleSessions.filter { $0.origin == .user }.map { (host, $0) } }
      .max { $0.1.createdAt < $1.1.createdAt }
    guard let (host, summary) = latest else { return nil }
    return (host, summary.scratch ? nil : summary.projectPath, summary.agentId)
  }
}

/// A computer in New session's menu: its system icon, its name with its CPU and memory at the end
/// while it is online, over a note such as Offline, and a check for the one chosen.
struct HostMenuItem: View {
  let host: HostModel
  let selected: Bool
  var disabled = false
  let action: () -> Void

  var body: some View {
    WithPerceptionTracking {
      Button(action: action) {
        HStack(spacing: 11) {
          HostIcon(host.info, size: 18, relativeTo: .body).foregroundStyle(Palette.iconInk).frame(width: 20)
          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
              Text(verbatim: host.displayName)
                .font(Typography.body.weight(selected ? .medium : .regular))
                .foregroundStyle(Palette.ink)
                .layoutPriority(1)
              Spacer(minLength: 0)
              if let live = host.load.shownLive { LoadFigures(load: live.load) }
            }
            if let note {
              Text(verbatim: note).font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            }
          }
          .lineLimit(1)
          Image(icon: .check)
            .font(Typography.icon(16, .semibold))
            .foregroundStyle(Palette.control)
            .opacity(selected ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(selected ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
      }
      .buttonStyle(MenuCardRowStyle())
      .disabled(disabled)
      .followsLoad(host)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }
  }

  private var note: String? {
    if host.info.sharedBy != nil { return String(localized: "Shared") }
    if !host.state.isConnected && host.state != .connecting { return String(localized: "Offline") }
    return host.reachLabel
  }
}

/// The folder icon's outline drawn dashed, for No project in the project menu.
struct DashedFolder: View {
  private static let outline = SVGPath.parse(
    "M8 7H16.75C18.8567 7 19.91 7 20.6667 7.50559C20.9943 7.72447 21.2755 8.00572 21.4944 8.33329C22 9.08996 22 10.1433 22 12.25C22 15.7612 22 17.5167 21.1573 18.7779C20.7926 19.3238 20.3238 19.7926 19.7779 20.1573C18.5167 21 16.7612 21 13.25 21H12C7.28595 21 4.92893 21 3.46447 19.5355C2 18.0711 2 15.714 2 11V7.94427C2 6.1278 2 5.21956 2.38032 4.53806C2.65142 4.05227 3.05227 3.65142 3.53806 3.38032C4.21956 3 5.1278 3 6.94427 3C8.10802 3 8.6899 3 9.19926 3.19101C10.3622 3.62712 10.8418 4.68358 11.3666 5.73313L12 7"
  )

  var body: some View {
    VectorShape(path: Self.outline, viewBox: CGRect(x: 0, y: 0, width: 24, height: 24))
      .stroke(Palette.iconInk, style: StrokeStyle(lineWidth: 1.15, lineCap: .round, dash: [2, 2]))
      .frame(width: 18, height: 18)
      .accessibilityHidden(true)
  }
}

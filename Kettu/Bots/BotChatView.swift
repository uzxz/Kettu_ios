import KettuKit
import SwiftUI

/// 指向指定 Home Host 上某个 Bot 的导航标识符。
struct BotRef: Hashable, Codable {
  var hostId: String
  var botId: String
}

/// Bot coordinator main chat screen:
/// - Navigation bar: 32pt origami avatar, name, subtitle, and workbench/actions menu.
/// - First-message empty state: 64pt origami avatar, description, starter suggestions, and the
///   standard `ComposerTray` with full Harness/Model/Effort picker and managed-projects tray item.
/// - Active state: reuses `SessionScreen` with forwarded Bot header context and standard `ComposerArea`.
/// - Approval dock: floating Liquid Glass dock whenever any of the Bot's work sessions waits for approval.
struct BotChatView: View {
  private struct PendingBotModel: Equatable {
    var agentId: String
    var model: String?
    var effort: String?
  }

  let host: HostModel
  let botId: String

  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false

  @State private var workbenchTab: BotWorkbenchSheet.Tab?
  @State private var quickDispatchOpen = false
  @State private var projectsOpen = false
  @State private var editorOpen = false
  @State private var asks = PendingAsks()
  @State private var selectedWaitingId: String?
  @State private var messageInstead = false
  @State private var firstDraft = ""
  @State private var sendingFirst = false
  @State private var sendError: String?
  @State private var activeSessionId: String?
  @State private var firstFocused = false
  @State private var firstModelMenuOpen = false
  @State private var firstComposerArea: CGRect = .zero
  @State private var firstControlTop: CGFloat = 0
  @State private var firstSafeTop: CGFloat?
  @State private var firstKeyboard = KeyboardInsetObserver()
  @State private var pendingModel: PendingBotModel?
  @State private var modelSaveGeneration = 0
  @State private var modelSaveTask: Task<Void, Never>?

  private var bot: BotView? { host.bot(botId) }

  private var resolvedMainSessionId: String? {
    bot?.mainSessionId ?? activeSessionId
  }

  /// 当前 Bot 正在执行中的首选 `bot_work` 请求，用于输入框上方 1 行轻浮实时状态条（帧 06）。
  private var activeWorkRequest: BotRequest? {
    guard let bot else { return nil }
    return host.requests(forBot: bot.id)
      .filter { $0.archivedAt == nil && ($0.status == .running || $0.status == .queued || $0.status == .received) }
      .sorted { $0.updatedAt > $1.updatedAt }
      .first
  }

  /// 收集当前 Bot 下全部待审批工作项（合并 `waiting_user` 台账与本地/跨机实时 `bot_work` 会话）。
  private var waitingWorkItems: [WaitingBotWork] {
    guard let bot else { return [] }
    var seen: Set<String> = []
    var out: [WaitingBotWork] = []

    let botRequests = host.requests(forBot: bot.id).filter { $0.archivedAt == nil }
    for req in botRequests where req.status == .waitingUser {
      let targetHost = req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? host : nil)
      let key = req.sessionId ?? "req/\(req.id)"
      guard seen.insert(key).inserted else { continue }
      let summary = req.sessionId.flatMap { targetHost?.summary($0) }
      out.append(
        WaitingBotWork(
          id: key,
          botName: bot.name,
          request: req,
          targetHost: targetHost,
          sessionId: req.sessionId,
          summary: summary,
          title: req.title.isEmpty ? (summary?.shownTitle ?? bot.name) : req.title,
          projectName: req.projectName.isEmpty
            ? (summary.map { targetHost?.projectName($0.projectPath) ?? "" } ?? "")
            : req.projectName,
          hostName: req.targetHostName.isEmpty ? (targetHost?.displayName ?? host.displayName) : req.targetHostName,
          sourceKind: req.source.kind,
          sourceLabel: req.source.badgeLabel,
          updatedAt: max(req.updatedAt, summary?.updatedAt ?? 0)
        )
      )
    }

    for candidateHost in app.hosts {
      for summary in candidateHost.summaries.values
      where summary.archivedAt == nil && summary.origin == .botWork && summary.bot?.botId == bot.id && summary.waits {
        guard seen.insert(summary.id).inserted else { continue }
        let matchedReq = botRequests.first { $0.sessionId == summary.id || $0.id == summary.bot?.requestId }
        out.append(
          WaitingBotWork(
            id: summary.id,
            botName: bot.name,
            request: matchedReq,
            targetHost: candidateHost,
            sessionId: summary.id,
            summary: summary,
            title: matchedReq?.title.isEmpty == false ? (matchedReq?.title ?? summary.shownTitle) : summary.shownTitle,
            projectName: candidateHost.projectName(summary.projectPath),
            hostName: candidateHost.displayName,
            sourceKind: matchedReq?.source.kind ?? summary.bot?.sourceKind ?? .main,
            sourceLabel: matchedReq?.source.badgeLabel ?? candidateHost.botSourceLabel(for: summary),
            updatedAt: summary.updatedAt
          )
        )
      }
    }

    return out.sorted { $0.updatedAt > $1.updatedAt }
  }

  private var askSources: [AskSource] {
    waitingWorkItems.compactMap { item in
      guard let targetHost = item.targetHost, let sessionId = item.sessionId else { return nil }
      return AskSource(host: targetHost, sessionId: sessionId, changedAt: item.updatedAt)
    }
  }

  private var shouldShowApprovalDock: Bool {
    !waitingWorkItems.isEmpty && !messageInstead
  }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let bot {
          if let sessionId = resolvedMainSessionId {
            SessionScreen(
              model: host.session(sessionId),
              botHeader: BotChatHeaderContext(
                bot: bot,
                host: host,
                channels: BotDisplay.activeChannels(for: bot, allChannels: host.botChannels),
                activeBadgeCount: max(bot.activeCount, waitingWorkItems.count),
                waitingCount: waitingWorkItems.count,
                activeWorkRequest: activeWorkRequest,
                onOpenInfo: { workbenchTab = .work },
                onQuickDispatch: { quickDispatchOpen = true },
                onOpenProjects: { projectsOpen = true },
                onOpenActiveWork: { openActiveWork() },
                onTogglePause: { host.setBotPaused(bot.id, paused: !bot.paused) },
                onArchiveDone: { Task { await host.archiveDoneBotRequests(bot.id) } },
                onEditBot: { editorOpen = true }
              ),
              botApprovalDock: shouldShowApprovalDock ? AnyView(approvalDock) : nil
            )
          } else {
            emptyMainChat(bot)
          }
        } else {
          KettuContentUnavailableView(
            "Bot not found",
            image: .bot,
            description: Text("This Bot was removed or its computer is not available.")
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Palette.app)
        }
      }
      .sheet(item: $workbenchTab) { initialTab in
        WithPerceptionTracking {
          if let bot {
            BotWorkbenchSheet(
              host: host,
              bot: bot,
              initialTab: initialTab,
              onDeleted: { dismiss() },
              onResetMain: { updated in activeSessionId = updated.mainSessionId }
            )
          }
        }
      }
      .sheet(isPresented: $quickDispatchOpen) {
        WithPerceptionTracking {
          if let bot {
            BotQuickDispatchSheet(host: host, bot: bot) { request in
              let place = request.projectName.isEmpty ? request.targetHostName : request.projectName
              let message =
                request.status == .queued
                ? String(localized: "Queued for \(place)")
                : String(localized: "Dispatched to \(place)")
              app.toast = Toast(message: message) {}
            }
          }
        }
      }
      .sheet(isPresented: $projectsOpen) {
        WithPerceptionTracking {
          if let bot {
            BotProjectsSheet(host: host, bot: bot) { projectName in
              insertProjectMention(projectName)
            }
          }
        }
      }
      .sheet(isPresented: $editorOpen) {
        WithPerceptionTracking {
          if let bot {
            BotEditorSheet(host: host, editingBot: bot)
          }
        }
      }
      .task(id: asks.key(askSources)) {
        await asks.refresh(askSources)
      }
      .kettuOnChange(of: waitingWorkItems.map(\.id)) { old, new in
        if new.contains(where: { !old.contains($0) }) || new.isEmpty {
          messageInstead = false
        }
      }
      .kettuOnChange(of: host.state.isConnected) { _, isConnected in
        if !isConnected { firstModelMenuOpen = false }
      }
      .kettuOnChange(of: shouldShowApprovalDock) { _, shown in
        if shown { firstModelMenuOpen = false }
      }
      .kettuOnChange(of: resolvedMainSessionId) { _, sessionId in
        if sessionId != nil { firstModelMenuOpen = false }
      }
      .kettuOnChange(of: botId) {
        pendingModel = nil
        firstModelMenuOpen = false
      }
    }
  }

  @ViewBuilder private var approvalDock: some View {
    BotWorkApprovalDock(
      items: waitingWorkItems,
      selectedId: $selectedWaitingId,
      asks: asks,
      onOpenSession: { targetHost, sessionId in
        app.open(SessionRef(hostId: targetHost.id, sessionId: sessionId), regular: sizeClass == .regular)
      },
      onReplyInstead: {
        withAnimation(.easeOut(duration: 0.2)) { messageInstead = true }
      }
    )
    .padding(.horizontal, 8)
    .padding(.bottom, 6)
  }

  // MARK: - 首次对话空态（帧 05）

  private func emptyMainChat(_ bot: BotView) -> some View {
    let channels = BotDisplay.activeChannels(for: bot, allChannels: host.botChannels)
    let suggestions = BotDisplay.starterSuggestions(for: bot, host: host, channels: channels)

    return ScrollView {
      VStack(spacing: 0) {
        Spacer(minLength: 42)
        BotAvatarView(
          avatar: bot.avatar,
          size: 64,
          status: nil,
          host: host,
          botId: bot.id,
          fallbackName: bot.name,
          ground: Palette.app
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)

        Text(verbatim: bot.name)
          .font(Typography.scaled(21, .semibold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .padding(.top, 14)

        if !bot.description.isEmpty {
          Text(verbatim: bot.description)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .frame(maxWidth: 305)
            .padding(.top, 6)
        }

        if bot.paused {
          HStack(spacing: 6) {
            Image(icon: .pause).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text("Paused · Resume from menu to dispatch work")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .background(Palette.subtle, in: Capsule())
          .padding(.top, 12)
        }

        // 3 条可点击起手建议行
        VStack(spacing: 7) {
          ForEach(Array(suggestions.enumerated()), id: \.offset) { _, item in
            Button {
              sendFirstMessage(bot: bot, text: item.text)
            } label: {
              HStack(spacing: 9) {
                Image(icon: item.icon)
                  .font(Typography.icon(15))
                  .foregroundStyle(Palette.ink3)
                Text(verbatim: item.text)
                  .font(Typography.scaled(13.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 13)
              .padding(.vertical, 11)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
              .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(sendingFirst || !host.state.isConnected)
          }
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)

        Spacer(minLength: 24)
      }
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively)
    .kettuOnScrollPhaseChange { _, phase in
      if phase == .idle { firstKeyboard.reconcileIfNeeded() }
    }
    .background(Palette.app)
    .navigationBarTitleDisplayMode(.inline)
    .measureMenuSafeTop($firstSafeTop)
    .kettuToolbarVisibility(.hidden, for: .tabBar)
    .toolbar {
      ToolbarItem(placement: .principal) {
        BotNavTitleView(host: host, bot: bot, waitingCount: waitingWorkItems.count) {
          workbenchTab = .work
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        BotNavTrailingActions(
          bot: bot,
          host: host,
          activeBadgeCount: max(bot.activeCount, waitingWorkItems.count),
          onOpenInfo: { workbenchTab = .work },
          onQuickDispatch: { quickDispatchOpen = true },
          onOpenProjects: { projectsOpen = true },
          onEditBot: { editorOpen = true },
          onTogglePause: { host.setBotPaused(bot.id, paused: !bot.paused) },
          onArchiveDone: { Task { await host.archiveDoneBotRequests(bot.id) } }
        )
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 0) {
        Group {
          if shouldShowApprovalDock {
            approvalDock
              .transition(.move(edge: .bottom).combined(with: .opacity))
          } else {
            firstComposerStack(bot)
          }
        }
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
        KeyboardInsetSpacer(observer: firstKeyboard)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .background { KeyboardInsetAnchor(observer: firstKeyboard).ignoresSafeArea() }
  }

  /// First-message empty-state composer stack aligned with `ComposerArea` so sending the first
  /// message transitions into `SessionScreen` without layout jump.
  private func firstComposerStack(_ bot: BotView) -> some View {
    VStack(spacing: 0) {
      if let sendError {
        Text(verbatim: sendError)
          .font(Typography.facts)
          .foregroundStyle(Palette.danger)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 18)
          .padding(.bottom, 6)
      }
      if let activeReq = activeWorkRequest {
        BotLiveWorkStrip(request: activeReq) { openActiveWork() }
          .padding(.horizontal, 12)
          .padding(.bottom, 7)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
      firstMessageComposer(bot)
        .zIndex(1)
    }
    .animation(.easeOut(duration: 0.22), value: activeWorkRequest?.id)
    .coordinateSpace(name: ComposerCard.space)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: firstComposerArea, to: frame) {
        firstComposerArea = frame
      }
    }
    .overlay(alignment: .bottom) { firstCardLayer(bot) }
    .keyboardAway(while: firstModelMenuOpen, focused: $firstFocused)
  }

  private func firstMessageComposer(_ bot: BotView) -> some View {
    let connected = host.state.isConnected
    let reconnecting = host.state == .reconnecting || host.state == .connecting
    let trimmed = firstDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    let canSend = !trimmed.isEmpty && !sendingFirst && connected
    let placeholderText: LocalizedStringResource =
      bot.handle.isEmpty
      ? "Message \(bot.name)…"
      : "Message \(bot.name) (@\(bot.handle))…"
    let agentId = firstAgentId(for: bot)
    let options = firstOptions(for: bot)

    return ComposerTray(dimmed: !connected, folded: firstFocused) {
      VStack(alignment: .leading, spacing: 10) {
        Group {
          if connected {
            PlainTextEditor(
              placeholder: placeholderText,
              text: $firstDraft,
              lines: 2...6,
              isFocused: $firstFocused,
              style: .callout,
              returnToSend: returnToSend,
              canSubmit: canSend,
              onSubmit: { sendFirstMessage(bot: bot, text: trimmed) }
            )
          } else {
            Text("You can send when \(host.displayName) is back")
              .font(.callout)
              .foregroundStyle(Palette.faint)
              .lineLimit(2, reservesSpace: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.horizontal, 8)

        HStack(spacing: 6) {
          Menu {
            Button {
              quickDispatchOpen = true
            } label: {
              Label {
                Text("Quick dispatch")
              } icon: {
                Image(icon: .bolt)
              }
            }
            Button {
              projectsOpen = true
            } label: {
              Label {
                Text("Managed projects")
              } icon: {
                Image(icon: .folder)
              }
            }
            Button {
              workbenchTab = .files
            } label: {
              Label {
                Text("Bot workspace")
              } icon: {
                Image(icon: .file)
              }
            }
            Button {
              editorOpen = true
            } label: {
              Label {
                Text("Edit Bot")
              } icon: {
                Image(icon: .edit)
              }
            }
          } label: {
            PlusLabel()
          }
          .menuOrder(.fixed)
          .tint(Palette.ink)
          .buttonStyle(.plain)
          .disabled(!connected)
          .opacity(connected ? 1 : 0.38)
          .accessibilityLabel("More actions")

          Button {
            quickDispatchOpen = true
          } label: {
            BotQuickDispatchChip()
          }
          .buttonStyle(ComposerChipStyle(filled: true))
          .layoutPriority(1)
          .disabled(!connected)
          .opacity(connected ? 1 : 0.38)
          .accessibilityLabel(Text("Quick dispatch"))

          Spacer(minLength: 0)

          Button {
            toggleFirstModelMenu(for: bot)
          } label: {
            ModelChipLabel(
              agentId: agentId,
              options: options,
              fallback: host.agentName(agentId),
              online: connected
            )
          }
          .buttonStyle(ComposerChipStyle(open: firstModelMenuOpen, inset: 10))
          .layoutPriority(2)
          .disabled(!connected)
          .opacity(connected ? 1 : 0.38)
          .accessibilityLabel(ComposerOptions.modelLabel(options, fallback: host.agentName(agentId)))

          Button {
            sendFirstMessage(bot: bot, text: trimmed)
          } label: {
            if sendingFirst {
              ProgressView()
                .frame(width: 34, height: 34)
            } else {
              SendFace(face: canSend ? .send : .idle)
            }
          }
          .buttonStyle(.plain)
          .disabled(!canSend)
          .opacity(connected ? 1 : 0.38)
          .accessibilityLabel("Send")
        }
        .onGeometryChange(for: CGFloat?.self) {
          let frame = $0.frame(in: .named(ComposerCard.space))
          return GeometrySafety.isValidRect(frame) ? frame.minY : nil
        } action: { top in
          guard let top, GeometrySafety.valueChangedMeaningfully(from: firstControlTop, to: top) else { return }
          firstControlTop = top
        }
      }
    } row: {
      HostIcon(host.info, size: 14, relativeTo: .footnote)
        .overlay(alignment: .topTrailing) { ConnectionMark(signal: host.signal, size: 5).offset(x: 5, y: -3) }
        .padding(.trailing, 3)
        .fixedSize()
        .layoutPriority(ComposerTrayPlaceLayout.iconPriority)
      Text(verbatim: host.displayName)
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(ComposerTrayPlaceLayout.hostNamePriority)
      let projectsLabel = BotDisplay.projectsChipText(for: bot)
      Button {
        projectsOpen = true
      } label: {
        TrayItem(title: projectsLabel, picks: true) {
          ProjectFolderMark(size: 15).opacity(connected || reconnecting ? 1 : 0.5)
        }
        .frame(minHeight: 34)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!connected)
      .padding(.leading, 8)
      .layoutPriority(ComposerTrayPlaceLayout.botProjectsPriority)
      .accessibilityLabel(Text("Managed projects, \(projectsLabel)"))
      Spacer(minLength: 6)
        .layoutPriority(ComposerTrayPlaceLayout.spacerPriority)
      if !connected {
        TrayConnectionBadge(signal: host.signal)
          .layoutPriority(ComposerTrayPlaceLayout.connectionBadgePriority)
      }
    }
  }

  /// Model and agent picker card presented directly above the empty-state composer button.
  private func firstCardLayer(_ bot: BotView) -> some View {
    let bounds = GeometrySafety.overlayVerticalBounds(area: firstComposerArea, controlTop: firstControlTop)
    let above = bounds.above
    let bottom = bounds.bottom
    let room = FloatingMenuLayout.maxHeightAbove(
      anchorY: bounds.anchorY,
      containerTop: firstSafeTop
    )
    let agentId = firstAgentId(for: bot)
    let options = firstOptions(for: bot)
    return ZStack(alignment: .bottomTrailing) {
      if firstModelMenuOpen {
        ModelMenuScrim()
          .frame(height: above)
          .frame(maxHeight: .infinity, alignment: .top)
          .transition(.opacity)
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture(perform: closeFirstModelMenu)
          .accessibilityHidden(true)
        ModelMenu(
          agentId: agentId,
          host: host,
          options: options,
          running: false,
          set: { optionId, value in
            setFirstModelOption(optionId, value: value, for: bot)
          },
          switchTo: { picked in
            switchFirstAgent(picked, for: bot)
          },
          agentTitle: "Agent",
          agentNote: nil,
          close: closeFirstModelMenu,
          maxHeight: room
        )
        .frame(maxWidth: ModelMenuScrim.cardWidth)
        .padding(.horizontal, 12)
        .padding(.bottom, bottom)
        .transition(firstCardTransition)
      }
    }
    .frame(height: bounds.totalHeight, alignment: .bottom)
    .frame(maxWidth: .infinity)
  }

  private var firstCardTransition: AnyTransition {
    reduceMotion ? .opacity : .scale(scale: 0.96, anchor: .bottomTrailing).combined(with: .opacity)
  }

  private func firstCardAnimation(opening: Bool) -> Animation {
    if reduceMotion { return .easeOut(duration: 0.15) }
    return opening ? .spring(response: 0.3, dampingFraction: 0.82) : .easeOut(duration: 0.15)
  }

  private func toggleFirstModelMenu(for bot: BotView) {
    let opening = !firstModelMenuOpen
    if opening {
      let agentId = firstAgentId(for: bot)
      if host.agentOptions.first(where: { $0.agentId == agentId }) == nil {
        Task { await host.refreshAgentOptions() }
      }
    }
    withAnimation(firstCardAnimation(opening: opening)) {
      firstModelMenuOpen = opening
    }
  }

  private func closeFirstModelMenu() {
    withAnimation(firstCardAnimation(opening: false)) {
      firstModelMenuOpen = false
    }
  }

  private func activeBotModel(for bot: BotView) -> PendingBotModel {
    pendingModel ?? PendingBotModel(agentId: bot.agentId, model: bot.model, effort: bot.effort)
  }

  private func firstAgentId(for bot: BotView) -> String {
    activeBotModel(for: bot).agentId
  }

  private func firstOptions(for bot: BotView) -> [ConfigOption] {
    let active = activeBotModel(for: bot)
    guard let entry = host.agentOptions.first(where: { $0.agentId == active.agentId }) else { return [] }
    var picks: [String: ConfigValue] = [:]
    let modelOption = entry.config.first { $0.category == .model && !$0.isBoolean }
    if let model = active.model, !model.isEmpty, let modelOption {
      picks[modelOption.id] = .string(model)
    }
    let selectedModel =
      active.model.flatMap { $0.isEmpty ? nil : $0 }
      ?? modelOption?.stringValue
    let effortOption =
      selectedModel.flatMap { entry.levels?[$0] }
      ?? entry.config.first { $0.category == .thoughtLevel && !$0.isBoolean }
    if let effort = active.effort, !effort.isEmpty {
      if let effortOption {
        picks[effortOption.id] = .string(effort)
      }
      if let baseEffort = entry.config.first(where: { $0.category == .thoughtLevel && !$0.isBoolean }) {
        picks[baseEffort.id] = .string(effort)
      }
    }
    return entry.startConfig(picks: picks).filter { option in
      option.category == .model || (option.category == .thoughtLevel && !option.isBoolean)
    }
  }

  private func setFirstModelOption(_ optionId: String, value: ConfigValue, for bot: BotView) {
    guard case .string(let stringValue) = value else { return }
    let options = firstOptions(for: bot)
    guard let option = options.first(where: { $0.id == optionId }) else { return }
    let active = activeBotModel(for: bot)

    switch option.category {
    case .model:
      guard active.model != stringValue else { return }
      let entry = host.agentOptions.first { $0.agentId == active.agentId }
      let nextEffortOption =
        entry?.levels?[stringValue]
        ?? entry?.config.first { $0.category == .thoughtLevel && !$0.isBoolean }
      let keepEffort: Bool
      if let effort = active.effort, !effort.isEmpty {
        keepEffort = nextEffortOption?.takes(.string(effort)) ?? true
      } else {
        keepEffort = true
      }
      let nextEffort = keepEffort ? active.effort : nil
      let clearEffort = !keepEffort && (active.effort != nil || bot.effort != nil)
      applyBotModelChange(
        for: bot,
        next: PendingBotModel(agentId: active.agentId, model: stringValue, effort: nextEffort),
        changes: BotChanges(model: stringValue, clearEffort: clearEffort)
      )
    case .thoughtLevel:
      guard active.effort != stringValue else { return }
      applyBotModelChange(
        for: bot,
        next: PendingBotModel(agentId: active.agentId, model: active.model, effort: stringValue),
        changes: BotChanges(effort: stringValue)
      )
    default:
      break
    }
  }

  private func switchFirstAgent(_ picked: String, for bot: BotView) {
    let active = activeBotModel(for: bot)
    guard active.agentId != picked else { return }
    if host.agentOptions.first(where: { $0.agentId == picked }) == nil {
      Task { await host.refreshAgentOptions() }
    }
    applyBotModelChange(
      for: bot,
      next: PendingBotModel(agentId: picked, model: nil, effort: nil),
      changes: BotChanges(agentId: picked, clearModel: true, clearEffort: true)
    )
  }

  private func applyBotModelChange(for bot: BotView, next: PendingBotModel, changes: BotChanges) {
    pendingModel = next
    sendError = nil
    modelSaveGeneration += 1
    let generation = modelSaveGeneration
    let previousTask = modelSaveTask
    modelSaveTask = Task {
      await previousTask?.value
      do {
        _ = try await host.updateBot(bot.id, changes: changes)
        if modelSaveGeneration == generation {
          pendingModel = nil
        }
      } catch {
        if modelSaveGeneration == generation {
          pendingModel = nil
          sendError = host.words(for: error)
        }
      }
    }
  }

  private func openActiveWork() {
    if let req = activeWorkRequest, let sid = req.sessionId {
      let targetHost = req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? host : nil)
      if let targetHost {
        app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
        return
      }
    }
    workbenchTab = .work
  }

  private func insertProjectMention(_ projectName: String) {
    let token = "@\(projectName) "
    if let sessionId = resolvedMainSessionId {
      let model = host.session(sessionId)
      if model.draft.isEmpty || model.draft.hasSuffix(" ") || model.draft.hasSuffix("\n") {
        model.draft += token
      } else {
        model.draft += " " + token
      }
      model.focusComposer = true
    } else {
      if firstDraft.isEmpty || firstDraft.hasSuffix(" ") || firstDraft.hasSuffix("\n") {
        firstDraft += token
      } else {
        firstDraft += " " + token
      }
      firstFocused = true
    }
  }

  private func sendFirstMessage(bot: BotView, text: String) {
    guard !text.isEmpty else { return }
    sendingFirst = true
    sendError = nil
    firstDraft = ""
    let pendingSave = modelSaveTask
    Task {
      await pendingSave?.value
      do {
        let result = try await host.sendBotMain(botId: bot.id, text: text)
        activeSessionId = result.sessionId
      } catch {
        firstDraft = text
        sendError = host.words(for: error)
      }
      sendingFirst = false
    }
  }
}

// MARK: - Shared Bot chat context and composer accessories

/// Coordinator context forwarded to `SessionScreen` and `ComposerArea` for Bot main chats.
struct BotChatHeaderContext {
  let bot: BotView
  let host: HostModel
  let channels: [BotChannelView]
  let activeBadgeCount: Int
  let waitingCount: Int
  let activeWorkRequest: BotRequest?
  let onOpenInfo: () -> Void
  let onQuickDispatch: () -> Void
  let onOpenProjects: () -> Void
  let onOpenActiveWork: () -> Void
  let onTogglePause: () -> Void
  let onArchiveDone: () -> Void
  let onEditBot: () -> Void
}

/// Adaptive composer chip label for opening the Bot quick-dispatch sheet without crowding narrow widths.
struct BotQuickDispatchChip: View {
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 5) {
        Image(icon: .bolt)
          .font(Typography.icon(15, .medium))
        Text("Quick dispatch")
          .fontWeight(.medium)
          .fixedSize()
      }
      HStack(spacing: 4) {
        Image(icon: .bolt)
          .font(Typography.icon(15, .medium))
        Text("Dispatch")
          .fontWeight(.medium)
          .fixedSize()
      }
      Image(icon: .bolt)
        .font(Typography.icon(16, .medium))
    }
    .foregroundStyle(Palette.ink)
  }
}

/// Single-line live status strip floating above the composer while a Bot work session is active.
struct BotLiveWorkStrip: View {
  let request: BotRequest
  let action: () -> Void

  var body: some View {
    let label: String = {
      if !request.projectName.isEmpty && !request.title.isEmpty {
        return "\(request.projectName) · \(request.title)"
      }
      return request.title.isEmpty ? request.projectName : request.title
    }()

    Button(action: action) {
      HStack(spacing: 7) {
        Circle()
          .fill(Palette.attDot)
          .frame(width: 6.5, height: 6.5)
        Text(verbatim: label)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 2) {
          Text("View")
          Image(icon: .chevronRight).font(Typography.icon(10.5, .semibold))
        }
        .fontWeight(.semibold)
        .fixedSize()
      }
      .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
      .foregroundStyle(Palette.att)
      .padding(.horizontal, 12)
      .padding(.vertical, 7.5)
      .background(Palette.attTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.attRing, lineWidth: 0.5))
      .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
    .buttonStyle(.plain)
  }
}

/// 对话页顶栏主标题：32pt 折纸头像 + 名称 + 副标题（宿主机 · 受管项目数 / 活跃 / 待审批）。
struct BotNavTitleView: View {
  let host: HostModel
  let bot: BotView
  var waitingCount: Int = 0
  let onTap: () -> Void

  var body: some View {
    WithPerceptionTracking {
      let sub = BotDisplay.headerSubtitle(for: bot, host: host, waitingCount: waitingCount)
      Button(action: onTap) {
        HStack(spacing: 9) {
          BotAvatarView(
            avatar: bot.avatar,
            size: 32,
            status: nil,
            host: host,
            botId: bot.id,
            fallbackName: bot.name,
            ground: Palette.app
          )
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: bot.name)
              .font(Typography.scaled(15, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text(verbatim: sub.text)
              .font(Typography.scaled(11.5, sub.attention ? .medium : .regular, relativeTo: .caption2))
              .foregroundStyle(sub.attention ? Palette.att : Palette.ink3)
              .lineLimit(1)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }
}

/// 对话页顶栏右侧操作区：四分段工作台面板按钮（带计数徽标）与更多选项菜单。
struct BotNavTrailingActions: View {
  let bot: BotView
  let host: HostModel
  let activeBadgeCount: Int
  let onOpenInfo: () -> Void
  var onQuickDispatch: (() -> Void)? = nil
  var onOpenProjects: (() -> Void)? = nil
  var onEditBot: (() -> Void)? = nil
  let onTogglePause: () -> Void
  let onArchiveDone: () -> Void

  var body: some View {
    WithPerceptionTracking {
      HStack(spacing: 12) {
        Button(action: onOpenInfo) {
          Image(icon: .panel)
            .font(Typography.icon(18))
            .overlay(alignment: .topTrailing) {
              if activeBadgeCount > 0 {
                Text(activeBadgeCount, format: .number)
                  .font(.system(size: 9.5, weight: .bold))
                  .monospacedDigit()
                  .foregroundStyle(.white)
                  .padding(.horizontal, 4)
                  .frame(minWidth: 16, minHeight: 16)
                  .background(bot.needsYouCount > 0 ? Palette.dangerStrong : Palette.fox, in: Capsule())
                  .offset(x: 7, y: -7)
              }
            }
        }
        .accessibilityLabel(Text("Bot workbench"))

        Menu {
          if let onQuickDispatch {
            Button(action: onQuickDispatch) {
              Label("Quick dispatch", icon: .bolt)
            }
            .disabled(!host.state.isConnected)
          }
          Button(action: onOpenInfo) {
            Label("Workbench", icon: .panel)
          }
          if let onOpenProjects {
            Button(action: onOpenProjects) {
              Label("Managed projects", icon: .folder)
            }
          }
          if let onEditBot {
            Button(action: onEditBot) {
              Label("Edit Bot", icon: .edit)
            }
            .disabled(!host.state.isConnected)
          }
          Divider()
          Button(action: onTogglePause) {
            Label(bot.paused ? "Resume Bot" : "Pause Bot", icon: bot.paused ? .play : .pause)
          }
          .disabled(!host.state.isConnected)
          Button(action: onArchiveDone) {
            Label("Archive completed work", icon: .archive)
          }
          .disabled(!host.state.isConnected)
        } label: {
          Image(icon: .more)
        }
        .accessibilityLabel(Text("Bot options"))
      }
    }
  }
}

// MARK: - 拇指区液态玻璃审批停靠栏（帧 07）

/// 待审批的 `bot_work` 工作项模型，供 Bots 列表卡片与对话页审批停靠栏共用。
struct WaitingBotWork: Identifiable {
  let id: String
  var botName: String = ""
  let request: BotRequest?
  let targetHost: HostModel?
  let sessionId: String?
  let summary: SessionSummary?
  let title: String
  let projectName: String
  let hostName: String
  let sourceKind: BotRequestSourceKind
  let sourceLabel: String?
  let updatedAt: Double
}

/// 浮动在对话底部的 Liquid Glass 拇指区审批停靠栏（对齐高保真设计稿帧 07）：
/// - 28pt 圆角液态玻璃 + 1pt 狐狸橙环；
/// - 48pt 饱满主审批键 + 下方 `Decline` / `Open session` 并排；
/// - 底栏明确标注 `Approvals stay inside Kettu` 与切换回 `Message Bot`。
struct BotWorkApprovalDock: View {
  let items: [WaitingBotWork]
  @Binding var selectedId: String?
  let asks: PendingAsks
  let onOpenSession: (HostModel, String) -> Void
  let onReplyInstead: () -> Void

  private var currentIndex: Int {
    guard let selectedId, let idx = items.firstIndex(where: { $0.id == selectedId }) else { return 0 }
    return idx
  }

  private var current: WaitingBotWork? {
    items.indices.contains(currentIndex) ? items[currentIndex] : items.first
  }

  var body: some View {
    WithPerceptionTracking {
      if let item = current {
        let ask = item.targetHost.flatMap { host in item.sessionId.flatMap { asks.ask(host, $0) } }
        let answerer = item.targetHost.flatMap { host in item.sessionId.map { asks.answerer(host, $0) } }
        let answers = (ask != nil && answerer != nil) ? (ask?.answers(answerer!) ?? []) : []
        let approve = answers.first { $0.role == .main }
        let reject = answers.first { $0.role == .decline }
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 7) {
            WaitDot(size: 7, still: false).frame(width: 14, height: 14)
            Text(verbatim: headerLine(item))
              .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
              .foregroundStyle(Palette.att)
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)

            if item.sourceKind.isExternal {
              BotSourceBadge(kind: item.sourceKind, label: item.sourceLabel, compact: true)
            }
            if items.count > 1 {
              DockPager(index: currentIndex, count: items.count) { delta in
                let next = (currentIndex + delta + items.count) % items.count
                selectedId = items[next].id
              }
            }
          }
          .padding(.horizontal, 4)

          VStack(alignment: .leading, spacing: 4) {
            if let ask {
              ask.headline(computer: item.hostName, folder: item.summary?.projectPath, mono: 13)
                .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
              if !item.title.isEmpty {
                Text(verbatim: item.title)
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              }
            } else {
              Text(verbatim: item.title)
                .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))

          if let approve {
            Button(action: approve.action) {
              Label {
                approve.title
              } icon: {
                Image(icon: approve.icon)
              }
            }
            .buttonStyle(.dock(.primary))
            .disabled(item.targetHost?.state.isConnected != true)
          } else if let targetHost = item.targetHost, let sessionId = item.sessionId {
            Button {
              onOpenSession(targetHost, sessionId)
            } label: {
              Label("Review & approve", icon: .external)
            }
            .buttonStyle(.dock(.primary))
          }

          HStack(spacing: 8) {
            if let reject {
              Button(action: reject.action) {
                Label("Decline", icon: .close)
              }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(item.targetHost?.state.isConnected != true)
            }
            if let targetHost = item.targetHost, let sessionId = item.sessionId {
              Button {
                onOpenSession(targetHost, sessionId)
              } label: {
                Label("Open session", icon: .external)
              }
              .buttonStyle(.quiet(.regular, fill: true))
            }
          }

          HStack(spacing: 8) {
            Text("Approvals stay inside Kettu")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: onReplyInstead) {
              Text("Message Bot")
                .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
                .foregroundStyle(Palette.primaryInk)
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 4)
          .padding(.top, 6)
          .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .kettuGlass(in: shape, fallback: .tray)
        .overlay(shape.strokeBorder(Palette.attRing, lineWidth: 1))
      }
    }
  }

  private func headerLine(_ item: WaitingBotWork) -> String {
    var parts = [String(localized: "Needs approval")]
    if !item.hostName.isEmpty { parts.append(item.hostName) }
    if !item.projectName.isEmpty { parts.append(item.projectName) }
    return parts.joined(separator: " · ")
  }
}

extension BotWorkbenchSheet.Tab: Identifiable {
  var id: Self { self }
}

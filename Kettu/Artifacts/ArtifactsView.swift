import KettuKit
import SwiftUI

/// The artifacts of the computers the tabs' filter shows, as the desktop's page has them: tabs for
/// the kinds, a filter by agent and project, the order and the layout, then the cards, with
/// Recently deleted at the end; from a session's panel, only its project's, newest first. An
/// offline computer's artifacts come from this iPhone's copy.
struct ArtifactsView: View {
  enum Scope: Hashable {
    case project(hostId: String, path: String)
  }

  var scope: Scope?
  /// The session the panel opened from, whose artifacts say so.
  var sessionId: String?

  @Environment(\.appModel) private var app
  @State private var model = ArtifactsModel()
  @State private var filter = ""
  @State private var searching = false
  @FocusState private var searchFocused: Bool
  /// The kind the page is narrowed to; nil for all.
  @State private var kindFilter: ArtifactKind?
  /// The agents and the projects it is narrowed to; none of either keeps all.
  @State private var agentFilter: Set<String> = []
  @State private var projectFilter: Set<String> = []
  /// The order and the layout hold from one visit to the next, as on the desktop.
  @AppStorage("artifacts.sort") private var sort = ArtifactSort.recent
  @AppStorage("artifacts.grouped") private var grouped = false
  @Environment(\.inSplitLayout) private var inSplitLayout
  @State private var opened: ArtifactRef?
  @State private var showDeleted = false
  @State private var openSession: SessionRef?
  @State private var renaming: ArtifactRef?
  @State private var newTitle = ""
  /// The filter's or the order's menu, open under its button.
  @State private var toolMenu: ToolMenu?
  /// 记录工具栏底边坐标的非观察引用盒，避免列表滚动时每帧写入 SwiftUI 状态。
  @State private var toolsBottomBox = ToolsBottomBox()
  /// 菜单打开时使用的顶边偏移量，仅在弹出或菜单开启期间几何变化时更新。
  @State private var menuTop: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private final class ToolsBottomBox {
    var value: CGFloat = 0
  }

  private enum ToolMenu { case filter, sort }
  private nonisolated static let space = "artifacts"

  private var hosts: [HostModel] {
    switch scope {
    case .project(let hostId, _): app.hosts.filter { $0.id == hostId }
    case nil: app.hostFilter.flatMap(app.host).map { [$0] } ?? app.hosts
    }
  }

  private var connected: [HostModel] { hosts.filter { $0.state.isConnected } }
  private var offline: [HostModel] { hosts.filter { !$0.state.isConnected } }

  private var scopeHost: HostModel? {
    guard case .project(let hostId, _) = scope else { return nil }
    return app.host(hostId)
  }

  private var scopePath: String? {
    guard case .project(_, let path) = scope else { return nil }
    return path
  }

  /// One card: the computer it is on, the artifact, and whether it only comes from this iPhone's copy.
  struct Item: Identifiable {
    var host: HostModel
    var artifact: ArtifactSummary
    var copy: Bool
    var id: String { host.id + "/" + artifact.id }
  }

  /// Every artifact on the computers shown, before the filters narrow them.
  private var allItems: [Item] {
    hosts.flatMap { host -> [Item] in
      let copy = !host.state.isConnected
      let list = copy ? (model.copies[host.id]?.artifacts ?? []) : (model.live[host.id] ?? [])
      return list.filter {
        if case .project(_, let path) = scope { return $0.project == path && !$0.scratch }
        return true
      }
      .map { Item(host: host, artifact: $0, copy: copy) }
    }
  }

  /// When each artifact was opened here or written, whichever is later.
  private var recency: [String: Double] {
    var recency: [String: Double] = [:]
    for host in hosts {
      let rank = ArtifactOpens.recency(host.id)
      for item in allItems where item.host.id == host.id { recency[item.id] = rank(item.artifact) }
    }
    return recency
  }

  private func items(_ recency: [String: Double]) -> [Item] {
    let shown = allItems.filter { item in
      if let kindFilter, item.artifact.kind != kindFilter { return false }
      if !agentFilter.isEmpty, !agentFilter.contains(agentId(item) ?? "") { return false }
      if !projectFilter.isEmpty, !projectFilter.contains(projectKey(item)) { return false }
      return ArtifactGroups.matches(item.artifact.title, filter)
    }
    switch sort {
    case .recent: return shown.sorted { (recency[$0.id] ?? 0) > (recency[$1.id] ?? 0) }
    case .updated: return shown.sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }
    case .name:
      return shown.sorted { $0.artifact.title.localizedStandardCompare($1.artifact.title) == .orderedAscending }
    }
  }

  private func agentId(_ item: Item) -> String? { item.host.summaries[item.artifact.sessionId]?.agentId }

  private func projectKey(_ item: Item) -> String {
    item.host.id + "\n" + (item.artifact.scratch ? "" : item.artifact.project)
  }

  private var filtered: Bool { kindFilter != nil || !agentFilter.isEmpty || !projectFilter.isEmpty }

  private func clearFilters() {
    kindFilter = nil
    agentFilter = []
    projectFilter = []
    filter = ""
  }

  /// A project's cards under its title.
  struct ProjectGroup: Identifiable {
    var host: HostModel
    var name: String
    var icon: ProjectIcon?
    var items: [Item]
    var id: String
  }

  /// The items by computer and project, in the order their first item comes.
  private func groups(_ items: [Item]) -> [ProjectGroup] {
    var groups: [ProjectGroup] = []
    var indexById: [String: Int] = [:]
    for item in items {
      let id = projectKey(item)
      if let index = indexById[id] {
        groups[index].items.append(item)
      } else {
        let name =
          item.artifact.scratch ? String(localized: "No project") : item.host.projectName(item.artifact.project)
        let icon = item.artifact.scratch ? nil : item.host.projectIcon(item.artifact.project)
        indexById[id] = groups.count
        groups.append(ProjectGroup(host: item.host, name: name, icon: icon, items: [item], id: id))
      }
    }
    return groups
  }

  private var loading: Bool { connected.contains { !model.loaded.contains($0.id) } }
  private var nothingAnywhere: Bool { !loading && allItems.isEmpty && !connected.isEmpty }
  private var deletedCount: Int {
    connected.reduce(0) { total, host in
      total
        + (model.deleted[host.id] ?? []).count {
          if case .project(_, let path) = scope { return $0.project == path }
          return true
        }
    }
  }

  var body: some View {
    WithPerceptionTracking {
      let recency = recency
      let items = items(recency)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if scope == nil {
            if inSplitLayout {
              HostFilterChips().padding(.horizontal, 20).padding(.top, 8)
            }
            if nothingAnywhere {
              ArtifactsEmpty()
            } else {
              hello
              tools
              if searching { searchField }
              if grouped {
                ForEach(groups(items)) { group in
                  projectGroupHeader(group)
                  grid(group.items, recency, hostNames: false)
                }
              } else {
                grid(items, recency, hostNames: hosts.count > 1).padding(.top, 14)
              }
              notes(empty: items.isEmpty)
              if !connected.isEmpty { libraryDeletedLink }
            }
          } else {
            if !items.isEmpty {
              let mine = items.count { $0.artifact.sessionId == sessionId }
              SectionTitle(text: Text("In this project"), count: items.count) {
                if mine > 0 { Text("\(mine) from this session") }
              }
              .padding(.top, -10)
            }
            // The project's newest first, whatever order the tab keeps.
            grid(items.sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }, [:], hostNames: false)
            notes(empty: items.isEmpty)
            if deletedCount > 0 { libraryDeletedLink }
          }
        }
        .padding(.bottom, 28)
      }
      .scrollDismissesKeyboard(.immediately)
      .coordinateSpace(name: Self.space)
      .allowsHitTesting(toolMenu == nil)
      .overlay {
        // A tap or drag outside an open menu closes it and does not reach what is under it.
        if toolMenu != nil {
          Color.black.opacity(0.06).ignoresSafeArea()
            .onTapGesture(perform: closeMenu)
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeMenu() })
            .accessibilityHidden(true)
            .transition(.opacity)
        }
      }
      .overlay(alignment: .topTrailing) {
        if let toolMenu {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 0
            )
            Group {
              switch toolMenu {
              case .filter: filterMenu(maxHeight: maxHeight)
              case .sort: sortMenu(maxHeight: maxHeight)
              }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
          }
          .padding(.top, menuTop + 8)
          .padding(.trailing, 16)
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
        }
      }
      .modifier(ArtifactsChrome(host: scopeHost, projectPath: scopePath, searchable: !nothingAnywhere) { toggleSearch() })
      .kettuNavigationDestination(item: $opened) { ref in
        WithPerceptionTracking {
          if let host = app.host(ref.hostId) { ArtifactViewer(host: host, id: ref.id) }
        }
      }
      .navigationDestination(isPresented: $showDeleted) {
        RecentlyDeletedView(model: model, hosts: connected, scope: scope)
      }
      .kettuNavigationDestination(item: $openSession) { ref in
        WithPerceptionTracking {
          if let host = app.host(ref.hostId) { SessionScreen(model: host.session(ref.sessionId)) }
        }
      }
      .kettuOnChange(of: opened) { _, next in if next != nil { toolMenu = nil } }
      .kettuOnChange(of: showDeleted) { _, shown in if shown { toolMenu = nil } }
      .kettuOnChange(of: openSession) { _, next in if next != nil { toolMenu = nil } }
      .kettuOnChange(of: app.hostFilter) { toolMenu = nil }
      .kettuOnChange(of: app.section) { toolMenu = nil }
      .kettuOnChange(of: app.computerMenu.open) { _, open in if open { toolMenu = nil } }
      .onDisappear { toolMenu = nil }
      .task(id: connected.map(\.id)) { await model.follow(connected) }
      .kettuOnChange(of: offline.map(\.id), initial: true) { model.readCopies(offline) }
      .textAlert("Rename artifact", isPresented: renamingShown, text: newTitle, placeholder: "Title", confirm: "Rename") {
        rename($0)
      }
      .alert(
        "Something went wrong",
        isPresented: Binding(get: { model.actionError != nil }, set: { _ in model.actionError = nil })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.actionError ?? "")
      }
    }
  }

  private var renamingShown: Binding<Bool> {
    Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
  }

  private func toggleSearch() {
    withAnimation(.kettuSnappy) { searching.toggle() }
    if searching { searchFocused = true } else { filter = "" }
  }

  // MARK: Parts

  private func closeMenu() {
    withAnimation(.easeOut(duration: 0.15)) { toolMenu = nil }
  }

  private func toggle(_ next: ToolMenu) {
    if toolMenu != next {
      menuTop = toolsBottomBox.value
    }
    withAnimation(.kettuSnappy(duration: 0.25)) { toolMenu = toolMenu == next ? nil : next }
  }

  /// The tab's opening sentence: how many artifacts there are, then which are being written and where.
  private var hello: some View {
    let all = allItems
    let counted = all.count { kindFilter == nil || $0.artifact.kind == kindFilter }
    let writing = all.filter { !$0.copy && !$0.artifact.editing.isEmpty }
    let reading = loading && all.isEmpty
    return TabHello(title: reading ? Text("Artifacts") : Text("\(counted) artifacts")) {
      if reading {
        HStack(spacing: 7) {
          ProgressView().controlSize(.small)
          Text("Reading the artifacts…")
        }
      } else if !writing.isEmpty {
        let hostIds = Set(writing.map(\.host.id))
        HStack(spacing: 5) {
          DotMatrix(phase: .write, size: 13)
          Text("\(writing.count) is being written").fontWeight(.medium).foregroundStyle(Palette.ink)
          if hostIds.count == 1, let host = writing.first?.host {
            Text("on \(host.displayName)")
          } else {
            Text("on \(hostIds.count) computers")
          }
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.top, 6)
  }

  /// The kinds as chips, which scroll under the two round buttons at the row's end: the filter by
  /// agent and project, and the order and layout.
  private var tools: some View {
    HStack(spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          kindChip(nil)
          ForEach([ArtifactKind.document, .slides, .web, .canvas], id: \.self) { kindChip($0) }
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
      }
      .mask {
        HStack(spacing: 0) {
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 30)
        }
      }
      roundButton(.filter, on: toolMenu == .filter || !agentFilter.isEmpty || !projectFilter.isEmpty) {
        toggle(.filter)
      }
      .accessibilityLabel("Filter")
      roundButton(.sort, on: toolMenu == .sort || grouped || sort != .recent) { toggle(.sort) }
        .accessibilityLabel("Sort and layout")
    }
    .padding(.trailing, 16)
    .padding(.top, 16)
    .onGeometryChange(for: CGFloat.self) {
      $0.frame(in: .named(Self.space)).maxY
    } action: {
      toolsBottomBox.value = $0
      // 仅在下拉菜单已经展开时才同步状态，平时滚动零状态写入。
      if toolMenu != nil, abs(menuTop - $0) >= 0.5 {
        menuTop = $0
      }
    }
  }

  private func kindChip(_ kind: ArtifactKind?) -> some View {
    FilterChip(title: Text(verbatim: kind?.pluralName ?? String(localized: "All")), on: kindFilter == kind) {
      kindFilter = kind
    }
  }

  /// A round button at the kind row's end (`.rbtn`): the ink fill while its menu is open or it
  /// holds something other than the default.
  private func roundButton(_ icon: ImageResource, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon)
        .font(Typography.icon(17))
        .foregroundStyle(on ? Palette.onFill : Palette.ink2)
        .frame(width: 32, height: 32)
        .background(on ? Palette.inkFill : Palette.subtle, in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  /// The agents that made the artifacts shown, by name.
  private var agentChoices: [(id: String, name: String)] {
    var seen = Set<String>()
    var choices: [(id: String, name: String)] = []
    for item in allItems {
      guard let id = agentId(item), seen.insert(id).inserted else { continue }
      choices.append((id, item.host.agentName(id)))
    }
    return choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// The projects the artifacts shown are in, each with its computer where several show.
  private var projectChoices: [(key: String, name: String, icon: ProjectIcon?, scratch: Bool)] {
    var seen = Set<String>()
    var choices: [(key: String, name: String, icon: ProjectIcon?, scratch: Bool)] = []
    for item in allItems {
      let key = projectKey(item)
      guard seen.insert(key).inserted else { continue }
      let scratch = item.artifact.scratch
      let name = scratch ? String(localized: "No project") : item.host.projectName(item.artifact.project)
      let icon = scratch ? nil : item.host.projectIcon(item.artifact.project)
      choices.append((key, hosts.count > 1 ? "\(name) · \(item.host.displayName)" : name, icon, scratch))
    }
    return choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  private func projectGroupHeader(_ group: ProjectGroup) -> some View {
    HStack(spacing: 8) {
      HStack(spacing: 6) {
        if let icon = group.icon {
          ProjectIconMark(
            icon: icon,
            size: 14,
            fallback: .line(Palette.ink3),
            defaultIconTint: Palette.ink3,
            relativeTo: .footnote
          )
          .fixedSize()
        }
        Text(
          "\(Text(verbatim: group.name))  \(Text(group.items.count, format: .number).foregroundStyle(Palette.faint).fontWeight(.regular))"
        )
        .lineLimit(1)
      }
      .accessibilityAddTraits(.isHeader)
      .padding(.vertical, 1.25)
      Spacer(minLength: 0)
      HStack(spacing: 5) {
        HostIcon(group.host.info, size: 12, relativeTo: .footnote)
        Text(verbatim: group.host.displayName).lineLimit(1)
      }
      .font(.footnote)
      .foregroundStyle(.tertiary)
    }
    .font(Typography.section)
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.top, 22)
    .padding(.bottom, 6)
  }

  private func flip(_ set: inout Set<String>, _ value: String) {
    if set.contains(value) { set.remove(value) } else { set.insert(value) }
  }

  /// The filter: Any agent and each agent that made what is shown, then All projects and each
  /// project; several of each can be chosen before the menu is put away.
  private func filterMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      filterRows
    }
    .frame(width: 252)
  }

  private var filterRows: some View {
    VStack(alignment: .leading, spacing: 0) {
      MenuHead(text: Text("Agent"))
      MenuButton(title: Text("Any agent"), on: agentFilter.isEmpty) {
        agentFilter = []
      } lead: {
        MenuIcon(.bot)
      }
      ForEach(agentChoices, id: \.id) { choice in
        MenuButton(title: Text(verbatim: choice.name), on: agentFilter.contains(choice.id)) {
          flip(&agentFilter, choice.id)
        } lead: {
          AgentMark(choice.id, size: 18)
        }
      }
      MenuRule()
      MenuHead(text: Text("Project"))
      MenuButton(title: Text("All projects"), on: projectFilter.isEmpty) {
        projectFilter = []
      } lead: {
        MenuIcon(.folderLibrary)
      }
      ForEach(projectChoices, id: \.key) { choice in
        MenuButton(title: Text(verbatim: choice.name), on: projectFilter.contains(choice.key)) {
          flip(&projectFilter, choice.key)
        } lead: {
          if choice.scratch {
            MenuIcon(.dashed)
          } else {
            ProjectIconMark(
              icon: choice.icon,
              size: 18,
              fallback: .line(Palette.iconInk),
              defaultIconTint: Palette.iconInk
            )
          }
        }
      }
    }
  }

  /// The order and the layout, each a choice of one.
  private func sortMenu(maxHeight: CGFloat?) -> some View {
    MenuCard(maxHeight: maxHeight) {
      MenuHead(text: Text("Sort"))
      MenuButton(title: Text("Recently opened"), on: sort == .recent) {
        sort = .recent
      } lead: {
        MenuIcon(.clock)
      }
      MenuButton(title: Text("Recently updated"), on: sort == .updated) {
        sort = .updated
      } lead: {
        MenuIcon(.history)
      }
      MenuButton(title: Text("Name"), on: sort == .name) {
        sort = .name
      } lead: {
        MenuIcon(.text)
      }
      MenuRule()
      MenuHead(text: Text("Layout"))
      MenuButton(title: Text("Flat"), on: !grouped) {
        grouped = false
      } lead: {
        MenuIcon(.grid)
      }
      MenuButton(title: Text("By project"), on: grouped) {
        grouped = true
      } lead: {
        MenuIcon(.folder)
      }
    }
    .frame(width: 244)
  }

  /// The title filter, shown from the bar's search button.
  private var searchField: some View {
    HStack(spacing: 8) {
      Image(icon: .search).font(Typography.icon(17)).foregroundStyle(.secondary)
      TextField("Filter by title", text: $filter)
        .focused($searchFocused)
        .submitLabel(.search)
      if !filter.isEmpty {
        Button {
          filter = ""
        } label: {
          Image(icon: .xCircle).foregroundStyle(.tertiary).frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear")
      }
    }
    .padding(.leading, 11)
    .padding(.trailing, 4)
    .frame(minHeight: 38)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.top, 14)
  }

  private func grid(_ items: [Item], _ recency: [String: Double], hostNames: Bool) -> some View {
    LazyVGrid(
      columns: [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), alignment: .top)],
      spacing: 10
    ) {
      ForEach(items) { item in
        Button {
          ArtifactOpens.opened(item.host.id, item.artifact.id)
          opened = ArtifactRef(hostId: item.host.id, id: item.artifact.id)
        } label: {
          ArtifactCard(
            host: item.host, artifact: item.artifact,
            access: item.copy ? nil : model.access(item.host.id, item.artifact.id),
            // The time the order goes by: when it was opened here or written, or when it was written.
            time: sort == .updated ? nil : recency[item.id], hostName: hostNames ? item.host.displayName : nil,
            tag: scope != nil && item.artifact.sessionId == sessionId ? "This session" : nil)
        }
        .buttonStyle(ArtifactPressStyle())
        .disabled(item.copy)
        .opacity(item.copy ? 0.5 : 1)
        .contextMenu {
          if !item.copy { menu(item.host, item.artifact) }
        }
      }
    }
    .padding(.horizontal, 16)
  }

  /// Recently deleted at the library's end.
  private var libraryDeletedLink: some View {
    Button {
      showDeleted = true
    } label: {
      HStack(spacing: 12) {
        Tile(icon: .trash, size: .small)
        Text("Recently deleted").font(Typography.rowTitle).foregroundStyle(Palette.ink)
        Spacer(minLength: 0)
        Text(deletedCount, format: .number).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 9)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
    .padding(.top, 14)
  }

  @ViewBuilder private func menu(_ host: HostModel, _ artifact: ArtifactSummary) -> some View {
    ArtifactMenuItems(
      host: host, artifact: artifact, published: model.sharing[host.id]?.page(artifact.id),
      rename: {
        newTitle = artifact.title
        renaming = ArtifactRef(hostId: host.id, id: artifact.id)
      },
      openSession: { openSession = SessionRef(hostId: host.id, sessionId: $0) })
  }

  @ViewBuilder private func notes(empty: Bool) -> some View {
    if empty {
      Group {
        if loading {
          ProgressView().padding(.top, 60)
        } else if !filter.trimmingCharacters(in: .whitespaces).isEmpty {
          KettuContentUnavailableView.search(text: filter).padding(.top, 40)
        } else if hosts.isEmpty {
          KettuContentUnavailableView(
            "No computer yet", image: .computer,
            description: Text("Artifacts show here once a computer is added.")
          )
          .padding(.top, 60)
        } else if scope != nil {
          footnote(Text("No artifacts in this project yet. Ask the agent for a report, a deck or a prototype."))
        } else if filtered {
          VStack(alignment: .leading, spacing: 0) {
            footnote(Text("No artifact matches these filters."))
            Button("Clear filters") { clearFilters() }
              .font(.footnote.weight(.medium))
              .padding(.horizontal, 24)
              .padding(.top, 8)
          }
        } else if let host = hosts.first, hosts.count == 1, !host.state.isConnected, allItems.isEmpty {
          footnote(Text("\(host.displayName) is offline. Its artifacts show here once it is back."))
        }
      }
      .frame(maxWidth: .infinity)
    }
    ForEach(offline.filter { model.copies[$0.id] != nil }) { host in
      if let readAt = model.copies[host.id]?.readAt {
        footnote(
          Text(
            "\(host.displayName) is offline: its artifacts are this iPhone's copy from \(Self.time(readAt)) and open once it is back. Published pages still open in Safari from their link."
          ))
      }
    }
    ForEach(connected.filter { model.failures[$0.id] != nil }) { host in
      footnote(Text("Couldn't read the artifacts on \(host.displayName): \(model.failures[host.id] ?? "")"))
        .foregroundStyle(Palette.danger)
    }
  }

  private func footnote(_ text: Text) -> some View {
    text
      .font(.footnote)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 12)
  }

  private static func time(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
  }

  private func rename(_ text: String) {
    guard let renaming, let host = app.host(renaming.hostId) else { return }
    let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.count <= Artifacts.titleChars else {
      model.actionError = String(localized: "Use a title of 1 to 120 characters.")
      return
    }
    model.run { try await host.client.renameArtifact(renaming.id, title: title) }
  }
}

/// The page's bars: on the tab, the tabs' own top bar, whose search opens the title filter, over
/// the plain list's ground; on iPad the navigation bar; in a session's panel, the title over the
/// project.
private struct ArtifactsChrome: ViewModifier {
  let host: HostModel?
  let projectPath: String?
  let searchable: Bool
  let search: () -> Void
  @Environment(\.inSplitLayout) private var inSplitLayout

  func body(content: Content) -> some View {
    WithPerceptionTracking {
      if let host {
        content.panelPage(Text("Artifacts"), subtitle: projectPath.map(host.projectName))
      } else if inSplitLayout {
        content
          .listGround()
          .navigationTitle("Artifacts")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            AccountToolbarItem()
            if searchable {
              ToolbarItem(placement: .topBarTrailing) {
                Button(action: search) {
                  Image(icon: .search)
                }
                .accessibilityLabel("Search")
              }
            }
          }
      } else {
        content
          .listGround()
          .tabTopBar(search: searchable ? .own(search) : .hidden)
      }
    }
  }
}

/// Nothing on the computers shown yet: what shows here, then the four kinds to ask an agent for,
/// each starting New session with a first message for it, and New session itself.
private struct ArtifactsEmpty: View {
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      VStack(alignment: .leading, spacing: 0) {
        TabHello(title: Text("No artifacts yet")) {
          Text("Documents, slide decks, pages and canvases the agents made, in every project, show here.")
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
        SectionTitle("Ask an agent for one")
        VStack(spacing: 0) {
          ForEach(Array(ArtifactsEmpty.kinds.enumerated()), id: \.offset) { index, kind in
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 64) }
            ask(kind)
          }
        }
        .raised(.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16)
        Text("Or ask in any session. Agents make artifacts as they work; there is no blank one to start by hand.")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 32)
          .padding(.top, 10)
        Button {
          app.startNewSession()
        } label: {
          Label {
            Text("New session")
          } icon: {
            Image(icon: .newSession).font(Typography.icon(18))
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .padding(.horizontal, 16)
        .padding(.top, 18)
      }
    }
  }

  private static let kinds: [ArtifactKind] = [.document, .slides, .web, .canvas]

  private func ask(_ kind: ArtifactKind) -> some View {
    Button {
      app.startNewSession(NewSessionTarget(draft: draft(kind)))
    } label: {
      HStack(spacing: 12) {
        Image(icon: kind.tileIcon)
          .font(Typography.icon(20))
          .foregroundStyle(kind.color)
          .frame(width: 40, height: 40)
          .background(kind.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: kind.shortName)
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text(line(kind))
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }

  private func line(_ kind: ArtifactKind) -> LocalizedStringKey {
    switch kind {
    case .document: "A write-up, spec or notes, exports to Word"
    case .slides: "A deck to present, exports to PowerPoint"
    case .web: "A web page you can open and share"
    case .canvas: "Screens and flows side by side"
    }
  }

  /// The first message New session starts with, naming the kind.
  private func draft(_ kind: ArtifactKind) -> String {
    switch kind {
    case .document: String(localized: "Make a document artifact: ")
    case .slides: String(localized: "Make a slide deck artifact: ")
    case .web: String(localized: "Make a web page artifact: ")
    case .canvas: String(localized: "Make a canvas artifact: ")
    }
  }
}

/// A card dims a little while it is pressed.
struct ArtifactPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
  }
}

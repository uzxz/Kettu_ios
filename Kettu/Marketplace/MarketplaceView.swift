import KettuKit
import SwiftUI

/// The sheets the Marketplace's rows and pages open.
enum MarketSheet: Identifiable {
  case connect(CatalogServer?, MarketServer?)
  case install(CatalogServer)
  case installSkill(CatalogSkill)
  /// A Kettu plugin's package, inspected from `source`, with the consent to install it.
  case pluginInstall(PluginSource, title: String)
  /// An update of an installed plugin that asks for more, which waits for the user.
  case pluginUpdate(String)
  case serverAgents(MarketServer)
  case skillAgents(MarketSkill)
  case keys(MarketServer)
  case addSkill
  case addPlugin
  case addWorkflow
  case addServer
  case added(AddedServer)
  case skillFolder
  case communitySkill(CommunityPick)
  case report(listingId: String, name: String)
  case bundle(BundlePlan, kept: MarketServer?)
  case publishFolder
  case publishCheck(path: String, draftId: String?)
  case profile(String)
  case editListing(MineListing)
  case files(MineListing, String)
  /// Importing what discovery found: every row, or the one given.
  case importMcp(String?)
  case terminalOn(String)
  case terminalOff(McpTerminalRow)
  case terminalDrift(McpTerminalRow)
  case terminalRestore(McpTerminalRow)
  /// A library server's tools that changed since the user accepted them.
  case toolReview(serverId: String, title: String)

  var id: String {
    switch self {
    case .connect(let s, let k): "connect:\(s?.id ?? k?.id ?? "")"
    case .install(let s): "install:\(s.id)"
    case .installSkill(let s): "skill:\(s.id)"
    case .pluginInstall(let source, _): "pluginInstall:\(source)"
    case .pluginUpdate(let id): "pluginUpdate:\(id)"
    case .serverAgents(let s): "agents:\(s.id)"
    case .skillAgents(let s): "skillAgents:\(s.id)"
    case .keys(let s): "keys:\(s.id)"
    case .addSkill: "addSkill"
    case .addPlugin: "addPlugin"
    case .addWorkflow: "addWorkflow"
    case .addServer: "addServer"
    case .added(let a): "added:\(a.id)"
    case .skillFolder: "skillFolder"
    case .communitySkill(let p): "communitySkill:\(p.id)"
    case .report(let id, _): "report:\(id)"
    case .bundle(let plan, _): "bundle:\(plan.token ?? plan.name)"
    case .publishFolder: "publishFolder"
    case .publishCheck(let path, let draft): "publishCheck:\(path):\(draft ?? "")"
    case .profile: "profile"
    case .editListing(let l): "editListing:\(l.id)"
    case .files(let l, let v): "files:\(l.id)@\(v)"
    case .importMcp(let row): "importMcp:\(row ?? "")"
    case .terminalOn(let target): "terminalOn:\(target)"
    case .terminalOff(let row): "terminalOff:\(row.target)"
    case .terminalDrift(let row): "terminalDrift:\(row.target)"
    case .terminalRestore(let row): "terminalRestore:\(row.target)"
    case .toolReview(let id, _): "toolReview:\(id)"
    }
  }

  /// One of the MCP library's own sheets.
  var mcp: Bool {
    switch self {
    case .addServer, .importMcp, .terminalOn, .terminalOff, .terminalDrift, .terminalRestore, .toolReview: true
    default: false
    }
  }

  /// A sheet that takes the whole height: a form, a folder browser or a page of its own.
  var tall: Bool {
    switch self {
    case .addServer, .skillFolder, .bundle, .pluginInstall, .pluginUpdate, .publishFolder, .publishCheck, .editListing,
      .files, .importMcp, .terminalOn, .terminalOff, .terminalDrift, .terminalRestore, .toolReview:
      true
    default: false
    }
  }
}

/// A computer's Marketplace, reached from its page: the line under the title is that computer,
/// since everything installs there.
struct MarketplaceView: View {
  @Environment(\.appModel) private var app
  @State private var hostId: String
  private let tab: MarketTab

  init(hostId: String, tab: MarketTab = .all) {
    _hostId = State(initialValue: hostId)
    self.tab = tab
  }

  var body: some View {
    WithPerceptionTracking {
      if let host = app.host(hostId) {
        MarketplacePage(host: host, hostId: $hostId, tab: tab).id(host.id)
      }
    }
  }
}

private struct MarketplacePage: View {
  let host: HostModel
  @Binding var hostId: String
  @Environment(\.appModel) private var app
  @State private var model: MarketplaceModel
  @State private var sheet: MarketSheet?
  /// The sheet that follows the one closing, such as a server's sign-in after Add.
  @State private var nextSheet: MarketSheet?
  @State private var expanded: Set<String> = []
  /// Add your own's menu is open.
  @State private var adding = false
  /// Said once that the harnesses' own plugins are no longer managed here.
  @AppStorage("marketHarnessPluginsNoteSeen") private var harnessNoteSeen = false
  /// A library server's page opened at launch in a Debug build.
  @State private var launchServer: String?

  init(host: HostModel, hostId: Binding<String>, tab: MarketTab) {
    self.host = host
    _hostId = hostId
    let model = MarketplaceModel(host: host)
    model.tab = tab
    _model = State(initialValue: model)
  }

  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  /// The note under the tabs on the directory's first tabs, until it is dismissed or the page left.
  private var showsHarnessNote: Bool {
    !harnessNoteSeen && (model.tab == .all || model.tab == .plugins) && host.state.isConnected
  }

  var body: some View {
    WithPerceptionTracking {
      ScrollViewReader { reader in
        Form {
          Section {
            MarketTop(model: model)
          }
          ForEach(model.finishingOnComputer, id: \.self) { id in
            Section {
              Banner(tone: .warn, icon: .alert) {
                Text(
                  "\(Text(verbatim: model.keptServer(id)?.title ?? id).fontWeight(.medium)) finishes in a browser on \(host.displayName). Not connected yet."
                )
              }
              // 14 under the tabs, as the frame has it, inside the section's own spacing.
              .padding(.top, -8)
              .formBareRow()
            }
          }
          if !host.state.isConnected {
            Section {
              MarketNote(text: Text("\(host.displayName) is offline. The Marketplace shows once it is back."))
                .padding(.top, 14)
            }
          } else if model.tab == .installed {
            InstalledList(model: model, sheet: $sheet)
          } else if model.tab == .published {
            PublishedSections(model: model, sheet: $sheet)
          } else if model.tab == .workflows {
            WorkflowSections(model: model, library: library, sheet: $sheet)
          } else {
            directory
          }
        }
        #if DEBUG
          .task(id: host.state.isConnected) {
            guard host.state.isConnected, let anchor = McpLaunch.scroll else { return }
            try? await Task.sleep(for: .seconds(2))
            reader.scrollTo(anchor, anchor: .top)
          }
        #endif
      }
      .deskForm()
      // The search sits just under the bar, as the frame has it.
      .kettuContentMargins(.top, -11, for: .scrollContent)
      .scrollDismissesKeyboard(.immediately)
      .navigationTitle(Text("Marketplace"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) { hostMenu }
        ToolbarItem(placement: .topBarTrailing) {
          if model.tab == .published { PublishMenu(model: model, sheet: $sheet) } else { addButton }
        }
      }
      .allowsHitTesting(!adding)
      .overlay {
        // A tap or drag outside the open menu closes it and does not reach what is under it.
        if adding {
          Color.black.opacity(0.06).ignoresSafeArea()
            .onTapGesture { withAnimation(.kettuSnappy) { adding = false } }
            .simultaneousGesture(
              DragGesture(minimumDistance: 6).onChanged { _ in withAnimation(.kettuSnappy) { adding = false } }
            )
            .accessibilityHidden(true)
            .transition(.opacity)
        }
      }
      .overlay(alignment: .topTrailing) {
        if adding {
          GeometryReader { geometry in
            let maxHeight = FloatingMenuLayout.maxHeightBelow(
              containerHeight: geometry.size.height,
              topOffset: 0
            )
            MarketAddMenu(host: host, maxHeight: maxHeight) { choice in
              withAnimation(.kettuSnappy) { adding = false }
              sheet = choice
            }
            // Right under the bar's buttons, over the search.
            .padding(.top, -4)
            .padding(.trailing, 16)
            .frame(maxWidth: .infinity, alignment: .topTrailing)
          }
          .transition(.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
        }
      }
      .sheet(item: $sheet) {
        WithPerceptionTracking {
          if let next = nextSheet {
            nextSheet = nil
            sheet = next
          }
        }
      } content: {
        MarketSheetView(model: model, sheet: $0) { nextSheet = $0 }
      }
      .kettuOnChange(of: sheet != nil) { _, open in if open { adding = false } }
      .onDisappear { adding = false }
      .overlay(alignment: .bottom) {
        if let toast = model.toast, sheet == nil {
          MarketToastView(toast: toast) { model.toast = nil }
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
      }
      .animation(.kettuSnappy, value: model.toast)
      .animation(.kettuSnappy, value: model.finishingOnComputer)
      .refreshable { await model.refresh() }
      .task(id: host.state.isConnected) {
        guard host.state.isConnected else { return }
        host.admin.start()
        await model.open()
      }
      .task(id: "\(model.query)/\(model.tab)") { await model.find() }
      // Again once the computer connects, which may come after the page opens.
      .task(id: "\(model.communityScope(model.tab))/\(host.state.isConnected)") {
        guard host.state.isConnected, model.tab != .installed, model.tab != .published else { return }
        // A search waits for the typing to settle before the host asks the Kettu Marketplace.
        if model.communityScope(model.tab).query != nil { try? await Task.sleep(for: .milliseconds(350)) }
        guard !Task.isCancelled else { return }
        await model.loadCommunity(model.communityScope(model.tab))
      }
      .task { await library.follow() }
      .task(id: host.id) { await McpLibrary.of(host).follow() }
      #if DEBUG
        .kettuNavigationDestination(item: $launchServer) { McpServerPage(model: model, serverId: $0) }
        .task(id: host.state.isConnected) {
          guard host.state.isConnected,
            UserDefaults.standard.string(forKey: "KettuMcpServer") != nil
              || UserDefaults.standard.string(forKey: "KettuMcpSheet") != nil
          else { return }
          for _ in 0..<40 where model.kept == nil || McpLibrary.of(host).terminal == nil {
            try? await Task.sleep(for: .milliseconds(250))
          }
          // A push while the Marketplace's own push still runs is dropped.
          try? await Task.sleep(for: .seconds(2))
          if let name = McpLaunch.server {
            launchServer = model.kept?.mcp.first { $0.name == name || $0.title == name }?.id
          } else if let next = McpLaunch.sheet(in: model) {
            sheet = next
          }
        }
      #endif
      .task { await model.kettuPlugins.follow() }
      .onDisappear { if showsHarnessNote { harnessNoteSeen = true } }
    }
  }

  // MARK: Bar

  private var hostMenu: some View {
    Menu {
      ForEach(app.hosts) { item in
        Button {
          hostId = item.id
        } label: {
          Text(item.displayName)
          Text(item.state.isConnected ? String(localized: "Online") : String(localized: "Offline"))
          Image(host: item.info)
        }
      }
    } label: {
      VStack(spacing: 1) {
        Text("Marketplace").font(Typography.navTitle).foregroundStyle(Palette.ink)
        HStack(spacing: 4) {
          HostIcon(host.info, size: 11, relativeTo: .caption)
          Text(verbatim: host.displayName).lineLimit(1)
          Image(icon: .chevronDown).font(Typography.icon(11))
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
      }
      .frame(maxWidth: 220)
    }
    .accessibilityLabel(Text("Marketplace on \(host.displayName)"))
  }

  /// The + of the bar, opening the menu card of what can be added.
  private var addButton: some View {
    Button {
      withAnimation(.kettuSnappy) { adding.toggle() }
    } label: {
      Image(icon: .plus)
    }
    .disabled(!host.state.isConnected)
    .accessibilityLabel("Add your own")
  }

  // MARK: Directory

  @ViewBuilder private var directory: some View {
    if model.tab == .plugins, !model.kettuPlugins.supported {
      Section {
        MarketNote(text: Text(verbatim: PluginsUnavailable.message)).padding(.top, 4)
      }
    } else {
      listing
    }
  }

  @ViewBuilder private var listing: some View {
    let sections = MarketSections.of(model, tab: model.tab)
    if showsHarnessNote, model.kettuPlugins.supported {
      Section {
        Banner(tone: .neutral, icon: .info) {
          VStack(alignment: .leading, spacing: 8) {
            Text(
              "Claude Code and Codex plugins are now managed by Claude Code and Codex. The ones you installed keep working there. Kettu plugins work on every agent."
            )
            Button("Got it") { withAnimation(.kettuSnappy) { harnessNoteSeen = true } }
              .buttonStyle(.secondary(.small))
          }
        }
        .formBareRow()
      }
    }
    if let note = sourceNote {
      Section {
        MarketNote(text: Text(note)).padding(.top, 4)
      }
    }
    if model.tab == .mcp, model.query.isEmpty {
      McpTabSections(model: model, sheet: $sheet)
    }
    let community = model.communityPages[model.communityScope(model.tab)]
    if sections.allSatisfy({ $0.items.isEmpty }),
      community?.items.isEmpty ?? true, community?.yours.isEmpty ?? true
    {
      Section {
        if loading || community?.read != true {
          FormLoadingRow().padding(.vertical, 40).formBareRow()
        } else {
          KettuContentUnavailableView(
            "Nothing found", image: .search,
            description: Text(
              !model.query.isEmpty
                ? "Nothing matches “\(model.query)”."
                : model.tab == .plugins
                  ? "A Kettu plugin works on every agent you run. Add one from GitHub with +."
                  : "Nothing is listed here yet.")
          )
          .formBareRow()
        }
      }
    }
    ForEach(sections) { section in
      if !section.items.isEmpty {
        if section.cards {
          Section {
            MarketFeatured(model: model, items: section.items, sheet: $sheet)
          } header: {
            MarketCountHeader(title: Text(verbatim: section.title), count: section.items.count)
          }
        } else {
          let open = expanded.contains(section.id)
          Section {
            ForEach(open ? section.items : Array(section.items.prefix(Self.shown))) { item in
              MarketItemRow(model: model, item: item, sheet: $sheet)
            }
            if !open && section.items.count > Self.shown { more(section) }
          } header: {
            MarketCountHeader(title: Text(verbatim: section.title), count: section.items.count)
          }
        }
      }
    }
    CommunitySections(model: model, scope: model.communityScope(model.tab), sheet: $sheet)
  }

  private var loading: Bool {
    (model.catalog == nil && model.catalogError == nil) || (model.skills == nil && model.skillsError == nil)
      || model.searching
  }

  /// Why a source could not be read, under the tabs.
  private var sourceNote: String? {
    let notes = [
      model.catalogError.map { String(localized: "Couldn't reach the MCP Registry: \($0)") },
      model.catalog?.error.map { _ in
        String(localized: "The MCP Registry couldn't be reached, so the catalog may be out of date.")
      },
      model.skillsError.map { String(localized: "Couldn't read the skills catalog: \($0)") },
    ]
    let found = notes.compactMap(\.self)
    return found.isEmpty ? nil : found.joined(separator: " ")
  }

  /// How many rows a section shows before the rest fold.
  private static let shown = 4

  /// The rows past the first few, folded: their tiles and "Figma, Vercel and 18 more".
  private func more(_ section: MarketSection) -> some View {
    let rest = Array(section.items.dropFirst(Self.shown))
    return MarketFold(
      tiles: rest.prefix(3).map { model.art($0) },
      texts: MarketFold.words(rest.prefix(2).map(\.title), total: rest.count)
    ) {
      withAnimation(.kettuSnappy) { _ = expanded.insert(section.id) }
    }
  }
}

/// Add your own (`.menu`, 300 wide): each way to add with what it takes on a second line, a
/// workflow apart under a rule.
private struct MarketAddMenu: View {
  let host: HostModel
  var maxHeight: CGFloat? = nil
  let pick: (MarketSheet) -> Void

  init(host: HostModel, maxHeight: CGFloat? = nil, pick: @escaping (MarketSheet) -> Void) {
    self.host = host
    self.maxHeight = maxHeight
    self.pick = pick
  }

  var body: some View {
    WithPerceptionTracking {
      MenuCard(maxHeight: maxHeight) {
        MenuHead(text: Text("Add your own"))
        row(.addServer, MarketTileArt.server, Text("An MCP server…"), Text("A URL, or a command on \(host.displayName)"))
        row(.skillFolder, .folder, Text("A skill from a folder…"), Text("A SKILL.md folder on \(host.displayName)"))
        row(.addSkill, .github, Text("A skill from GitHub…"), Text("A repository, or a folder in one"))
        row(.addPlugin, MarketTileArt.plugin, Text("A plugin from GitHub…"), Text("A repository, or a folder in one"))
        MenuRule()
        row(
          .addWorkflow, MarketTileArt.workflow, Text("A workflow someone shared…"),
          Text("A GitHub file URL, or a .yaml file"))
      }
      // 300 wide as drawn, wider where a computer's name needs it.
      .fixedSize(horizontal: true, vertical: false)
      .frame(minWidth: 300)
    }
  }

  private func row(_ sheet: MarketSheet, _ icon: ImageResource, _ title: Text, _ note: Text) -> some View {
    Button {
      pick(sheet)
    } label: {
      HStack(spacing: 11) {
        Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(
          width: Typography.iconSpace(20))
        VStack(alignment: .leading, spacing: 1) {
          title.font(Typography.body).foregroundStyle(Palette.ink)
          note.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
        }
        .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 42)
    }
    .buttonStyle(MenuCardRowStyle())
  }
}

/// The top of a tab (`.mk-top`): the search, then the tabs as chips that scroll sideways, fading
/// at the edge that has more.
private struct MarketTop: View {
  @Perception.Bindable var model: MarketplaceModel
  @State private var start = true
  @State private var end = false

  var body: some View {
    WithPerceptionTracking {
      VStack(spacing: 10) {
        SearchField(prompt: Text(prompt), text: $model.query, desk: true)
          .submitLabel(.search)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
          .padding(.horizontal, 16)
        ScrollViewReader { reader in
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(model.tabs, id: \.self) { tab in
                FilterChip(title: Text(tab.name), on: model.tab == tab, desk: true) { model.tab = tab }
                  .id(tab)
              }
            }
            .padding(.horizontal, 16)
          }
          .kettuOnScrollGeometryChange(for: [Bool].self) { geometry in
            [
              geometry.contentOffset.x <= 1,
              geometry.contentOffset.x + geometry.containerSize.width >= geometry.contentSize.width - 1,
            ]
          } action: { _, edges in
            start = edges[0]
            end = edges[1]
          }
          .mask {
            HStack(spacing: 0) {
              LinearGradient(colors: [start ? .black : .clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 36)
              Color.black
              LinearGradient(colors: [.black, end ? .black : .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 36)
            }
          }
          .onAppear { reader.scrollTo(model.tab, anchor: .center) }
          // Published joins once the account reads, after the row first appears.
          .kettuOnChange(of: model.tabs) { reader.scrollTo(model.tab, anchor: .center) }
          .kettuOnChange(of: model.tab) { _, tab in
            withAnimation(.kettuSnappy) { reader.scrollTo(tab, anchor: .center) }
          }
        }
        .kettuSensoryFeedback(.selection, trigger: model.tab)
      }
      .marketEdgeRow()
    }
  }

  private var prompt: String {
    switch model.tab {
    case .installed: String(localized: "Search what’s installed")
    case .published: String(localized: "Search what you published")
    default: String(localized: "Search the Marketplace")
    }
  }
}

extension View {
  /// A row across the page's whole width, such as a row of chips or cards that scrolls sideways.
  func marketEdgeRow() -> some View {
    frame(maxWidth: .infinity)
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets())
      .listRowSeparator(.hidden)
      .formBareFlag()
  }
}

/// Featured (`.feat`): cards in a row that scrolls sideways, each its tile and action, the name
/// with its kind and three lines of description.
private struct MarketFeatured: View {
  let model: MarketplaceModel
  let items: [MarketItem]
  @Binding var sheet: MarketSheet?

  var body: some View {
    WithPerceptionTracking {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 10) {
          ForEach(items) { item in
            NavigationLink {
              MarketItemPage(model: model, item: item)
            } label: {
              card(item)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 1)
        .padding(.bottom, 3)
      }
      .kettuScrollClipDisabled()
      .marketEdgeRow()
    }
  }

  private func card(_ item: MarketItem) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top) {
        MarketTile(art: model.art(item), size: .list)
        Spacer(minLength: 8)
        MarketRowAction(model: model, item: item, sheet: $sheet)
      }
      HStack(spacing: 6) {
        Text(verbatim: item.title).font(Typography.scaled(15.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink).lineLimit(1)
        MarketKind.of(item)
      }
      .padding(.top, 11)
      Text(verbatim: item.line)
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .lineSpacing(1.5)
        .lineLimit(3, reservesSpace: true)
        .padding(.top, 5)
    }
    .padding(.horizontal, 14)
    .padding(.top, 14)
    .padding(.bottom, 16.5)
    .frame(width: 236, alignment: .leading)
    .kitCard(padding: nil)
    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
  }
}

/// A directory row: its tile, name, facts and description, opening its page, with what installs
/// it at its end.
struct MarketItemRow: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    WithPerceptionTracking {
      NavigationLink {
        MarketItemPage(model: model, item: item)
      } label: {
        MarketRow(tile: MarketTile(art: model.art(item), size: .list), title: item.title, description: item.line) {
          MarketFacts(kind: MarketKind.of(item), parts: model.facts(item))
        } trailing: {
          MarketRowAction(model: model, item: item, sheet: $sheet)
        }
      }
      .kettuNavigationLinkIndicatorVisibility(.hidden)
      .marketRowInsets()
      .task {
        if let url = model.siteURL(item) { await SiteIcons.shared.load([url]) }
      }
    }
  }
}

/// What ends a directory row: Install, Connect, Set up or Reconnect, the installed mark once it
/// is here, or a spinner while it changes.
struct MarketRowAction: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    WithPerceptionTracking {
      if model.busy.contains(busyKey) {
        ProgressView().frame(width: 30, height: 30)
      } else {
        switch item {
        case .server(let server):
          if let kept = model.keptServer(server.id) {
            keptAction(kept)
          } else if server.spec.oauthFlow != nil {
            Button("Connect") { sheet = model.connect(server) }.marketAction()
          } else if !server.spec.inputs.isEmpty {
            Button("Set up") { sheet = .install(server) }.marketAction()
          } else {
            Button("Install") { sheet = .install(server) }.marketAction()
          }
        case .kept(let kept): keptAction(kept)
        case .skill(let skill):
          if model.keptSkill(skill.id) != nil {
            MarketDone()
          } else {
            Button("Install") { sheet = .installSkill(skill) }.marketAction()
          }
        case .keptSkill: MarketDone()
        }
      }
    }
  }

  @ViewBuilder private func keptAction(_ kept: MarketServer) -> some View {
    if kept.spec.oauthFlow != nil, case .needsReconnect? = model.connections[kept.id] {
      Button("Reconnect") { sheet = .connect(nil, kept) }.marketAction()
    } else {
      MarketDone()
    }
  }

  private var busyKey: String {
    switch item {
    case .server(let s): s.id
    case .kept(let s): s.id
    case .skill(let s): "skill:\(s.id)"
    case .keptSkill(let s): "skill:\(s.id)"
    }
  }
}

// MARK: Sections

struct MarketSection: Identifiable {
  let id: String
  let title: String
  var note: String?
  let items: [MarketItem]
  /// Drawn as cards in a row that scrolls sideways, as Featured is.
  var cards = false
}

/// The directory's groups for a tab, as the desktop builds them.
enum MarketSections {
  private static let featuredSkills = ["pdf", "docx", "xlsx", "pptx", "skill-creator", "webapp-testing"]

  @MainActor static func of(_ model: MarketplaceModel, tab: MarketTab) -> [MarketSection] {
    let query = model.query.trimmingCharacters(in: .whitespaces)
    if !query.isEmpty { return found(model, tab: tab, query: query) }
    switch tab {
    case .all: return all(model)
    case .plugins: return []
    case .skills: return skills(model)
    case .mcp: return mcp(model, skip: nil)
    case .workflows, .installed, .published: return []
    }
  }

  private static func skillFromAnthropic(_ s: CatalogSkill) -> Bool {
    s.publisher.localizedCaseInsensitiveContains("anthropic") || s.id.hasPrefix("anthropics/skills")
  }

  /// The lists taken in turn, one item from each, so a group mixes its kinds.
  private static func interleave(_ lists: [[MarketItem]]) -> [MarketItem] {
    var out: [MarketItem] = []
    var index = 0
    while lists.contains(where: { index < $0.count }) {
      for list in lists where index < list.count { out.append(list[index]) }
      index += 1
    }
    return out
  }

  private static func sectionTitle(_ id: String) -> String {
    switch id {
    case "featured": String(localized: "Featured")
    case "development": String(localized: "Developer tools")
    case "data": String(localized: "Data")
    case "productivity": String(localized: "Productivity")
    case "design": String(localized: "Design")
    default: String(localized: "More servers")
    }
  }

  @MainActor private static func mcp(_ model: MarketplaceModel, skip: String?) -> [MarketSection] {
    (model.catalog?.sections ?? []).filter { $0.id != skip }.map {
      MarketSection(id: "mcp-\($0.id)", title: sectionTitle($0.id), items: $0.items.map(MarketItem.server))
    }
  }

  @MainActor private static func all(_ model: MarketplaceModel) -> [MarketSection] {
    let skills = model.skills?.catalog ?? []
    let featuredMcp = model.catalog?.sections.first { $0.id == "featured" }?.items ?? []
    let rank = { (name: String) in featuredSkills.firstIndex(of: name) ?? featuredSkills.count }
    let featured = interleave([
      featuredMcp.map(MarketItem.server),
      skills.filter(\.official).sorted { rank($0.name) < rank($1.name) }.prefix(3).map(MarketItem.skill),
    ])
    return [
      MarketSection(id: "featured", title: String(localized: "Featured"), items: featured, cards: true),
      MarketSection(
        id: "anthropic", title: String(localized: "From Anthropic"),
        items: skills.filter(skillFromAnthropic).map(MarketItem.skill)),
    ] + mcp(model, skip: "featured")
  }

  @MainActor private static func skills(_ model: MarketplaceModel) -> [MarketSection] {
    var order: [String] = []
    var groups: [String: [CatalogSkill]] = [:]
    for skill in model.skills?.catalog ?? [] {
      if groups[skill.publisher] == nil { order.append(skill.publisher) }
      groups[skill.publisher, default: []].append(skill)
    }
    let official = { (publisher: String) in groups[publisher]?.contains(where: \.official) == true }
    return order.enumerated().sorted { a, b in
      official(a.element) != official(b.element) ? official(a.element) : a.offset < b.offset
    }
    .map { _, publisher in
      MarketSection(
        id: "publisher-\(publisher)", title: String(localized: "From \(publisher)"),
        items: (groups[publisher] ?? []).map(MarketItem.skill))
    }
  }

  @MainActor private static func found(_ model: MarketplaceModel, tab: MarketTab, query: String) -> [MarketSection] {
    let needle = query.lowercased()
    func matches(_ parts: [String?]) -> Bool {
      parts.compactMap(\.self).joined(separator: " ").lowercased().contains(needle)
    }
    var sections: [MarketSection] = []
    if tab == .all || tab == .skills {
      sections.append(
        MarketSection(
          id: "found-skills", title: String(localized: "Skills"),
          items: (model.skills?.catalog ?? []).filter { matches([$0.name, $0.publisher, $0.description]) }
            .map(MarketItem.skill)))
    }
    if tab == .all || tab == .mcp {
      if let search = model.search, query.count >= 3 {
        sections.append(
          MarketSection(
            id: "found-registry", title: String(localized: "From the MCP Registry"),
            items: search.items.map(MarketItem.server)))
      } else {
        var seen: Set<String> = []
        let servers = (model.catalog?.sections ?? []).flatMap(\.items).filter { seen.insert($0.id).inserted }
        sections.append(
          MarketSection(
            id: "found-mcp", title: String(localized: "MCP servers"),
            items: servers.filter { matches([$0.title, $0.publisher, $0.description, $0.id]) }.map(MarketItem.server)))
      }
    }
    return sections
  }
}

import KettuKit
import SwiftUI

/// An item's page: the head card with its tile, name, publisher, line and facts; which agents get
/// it once it is here; what it runs and needs; the values it asks for; where it comes from; more
/// like it; and at the foot the one action, or Installed with its switch and the rest in a menu.
struct MarketItemPage: View {
  let model: MarketplaceModel
  let item: MarketItem
  @State private var sheet: MarketSheet?
  @State private var values: [String: String] = [:]
  @State private var confirming = false

  private var host: HostModel { model.host }

  /// The catalog's entry for a kept server, which knows its publisher and links.
  private var catalogServer: CatalogServer? {
    switch item {
    case .server(let s): s
    case .kept(let k):
      model.catalog?.sections.flatMap(\.items).first { $0.id == k.id }
        ?? model.search?.items.first { $0.id == k.id }
    default: nil
    }
  }

  private var keptServer: MarketServer? {
    switch item {
    case .server(let s): model.keptServer(s.id)
    case .kept(let k): model.keptServer(k.id) ?? k
    default: nil
    }
  }

  private var catalogSkill: CatalogSkill? {
    switch item {
    case .skill(let s): s
    case .keptSkill(let k): model.skills?.catalog.first { $0.id == k.id }
    default: nil
    }
  }

  private var keptSkill: MarketSkill? {
    switch item {
    case .skill(let s): model.keptSkill(s.id)
    case .keptSkill(let k): model.keptSkill(k.id) ?? k
    default: nil
    }
  }

  /// The plugin this kept server or skill came with, which alone removes it.
  private var fromPlugin: InstalledKettuPlugin? {
    guard let id = keptServer?.id ?? keptSkill?.id else { return nil }
    return model.kettuPlugins.plugin(ofItem: id)
  }

  private var art: MarketTileArt {
    if let catalogServer { return model.art(.server(catalogServer)) }
    return model.art(item)
  }

  var body: some View {
    WithPerceptionTracking {
      Form {
        switch item {
        case .server, .kept: serverBody
        case .skill, .keptSkill: skillBody
        }
      }
      .deskForm()
      .kettuContentMargins(.top, -16, for: .scrollContent)
      .navigationTitle(Text(verbatim: ""))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if let link = shareLink {
          ToolbarItem(placement: .topBarTrailing) {
            ShareLink(item: link) { Image(icon: .share) }
              .accessibilityLabel("Share")
          }
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) { bar }
      .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
      .overlay(alignment: .bottom) {
        if let toast = model.toast, sheet == nil {
          MarketToastView(toast: toast) { model.toast = nil }
            .padding(.bottom, 80)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
      }
      .animation(.kettuSnappy, value: model.toast)
      .confirmationDialog(uninstallTitle, isPresented: $confirming, titleVisibility: .visible) {
        Button(uninstallVerb, role: .destructive) { Task { await uninstall() } }
      } message: {
        Text(uninstallBody)
      }
      .task {
        if let url = model.siteURL(catalogServer.map(MarketItem.server) ?? item) { await SiteIcons.shared.load([url]) }
      }
    }
  }

  // MARK: Head

  private func head(kind: MarketKind, by: [Text], facts: [MarketFactGrid.Fact]) -> some View {
    Section {
      MarketHeadCard(art: art, title: item.title, kind: kind, line: description) {
        MarketByLine(parts: by, official: officialItem)
      } facts: {
        MarketFactGrid(facts: facts)
      }
    }
  }

  private var officialItem: Bool {
    if case .kept = item { return catalogServer?.official == true }
    if case .keptSkill = item { return catalogSkill?.official == true }
    return item.official
  }

  private var description: String? {
    switch item {
    case .server(let s): s.description
    case .kept: catalogServer?.description
    case .skill(let s): s.description
    case .keptSkill(let k): k.description
    }
  }

  private var shareLink: URL? {
    let link: String? =
      switch item {
      case .server, .kept: catalogServer?.repository ?? catalogServer?.website
      case .skill, .keptSkill: catalogSkill?.repository
      }
    return link.flatMap(URL.init(string:))
  }

  private func fact(_ name: Text, _ value: some View) -> MarketFactGrid.Fact {
    MarketFactGrid.Fact(name: name, value: AnyView(value))
  }

  /// What the item can be handed to; Choose agents says which of them it is.
  private func worksWith(skills: Bool) -> MarketFactGrid.Fact {
    fact(
      Text("Works with"),
      MarketAgentMarks(agentIds: MarketAgents.all.ids(in: model, skills: skills), text: Text("Every agent")))
  }

  // MARK: The bar

  @ViewBuilder private var bar: some View {
    switch item {
    case .server, .kept: serverBar
    case .skill, .keptSkill: skillBar
    }
  }

  @ViewBuilder private var serverBar: some View {
    if let kept = keptServer {
      MarketInstalledBar(
        note: serverState(kept),
        on: Binding(get: { kept.on }, set: { on in Task { await model.changeServer(kept.id) { $0.on = on } } }),
        switchLabel: Text("\(kept.title) on")
      ) {
        if !kept.spec.inputs.isEmpty {
          Button {
            sheet = .keys(kept)
          } label: {
            Label("Change keys…", icon: .key)
          }
        }
        Button {
          sheet = .serverAgents(kept)
        } label: {
          Label("Choose agents…", icon: .users)
        }
        if kept.spec.oauthFlow != nil {
          Button {
            sheet = .connect(nil, kept)
          } label: {
            Label("Reconnect…", icon: .refresh)
          }
          if case .connected? = model.connections[kept.id] {
            Button {
              Task { await model.disconnect(kept) }
            } label: {
              Label("Disconnect", icon: .unlink)
            }
          }
        }
        if fromPlugin == nil {
          Divider()
          Button(role: .destructive) {
            confirming = true
          } label: {
            Label("Uninstall…", icon: .trash)
          }
          .destructiveMenuIcon()
        }
      }
    } else if let server = catalogServer {
      MarketBar {
        if server.spec.oauthFlow != nil {
          MarketBarAction(title: Text("Connect")) { sheet = model.connect(server) }
        } else if server.spec.inputs.isEmpty {
          MarketBarAction(title: Text("Install"), busy: model.busy.contains(server.id)) { sheet = .install(server) }
        } else {
          MarketBarAction(title: Text("Install"), busy: model.busy.contains(server.id)) {
            Task {
              let trimmed = values.mapValues { $0.trimmingCharacters(in: .whitespaces) }
              await model.installServer(server, agents: .all, values: trimmed)
            }
          }
          .disabled(missing(server))
        }
      }
    }
  }

  /// "Connected as sam", why it needs reconnecting, or who gets it.
  private func serverState(_ server: MarketServer) -> Text {
    if !server.on { return Text("Off") }
    guard server.spec.oauthFlow != nil else { return marketAgentWords(server.agents, model: model) }
    switch model.connections[server.id] {
    case .connected(let account?)?: return Text("Connected as \(account)")
    case .connected?: return Text("Connected")
    case .needsReconnect?: return Text("Needs reconnecting")
    case .error(let message)?: return Text(verbatim: message)
    default:
      return server.spec.oauthFlow == "device"
        ? Text("Not connected") : Text("Finish signing in on \(host.displayName)")
    }
  }

  @ViewBuilder private var skillBar: some View {
    if let kept = keptSkill {
      MarketInstalledBar(
        note: marketAgentWords(kept.agents, model: model),
        on: Binding(get: { kept.on }, set: { on in Task { await model.changeSkill(kept.id) { $0.on = on } } }),
        switchLabel: Text("\(MarketText.title(kept.name)) on")
      ) {
        Button {
          sheet = .skillAgents(kept)
        } label: {
          Label("Choose agents…", icon: .users)
        }
        if fromPlugin == nil {
          Divider()
          Button(role: .destructive) {
            confirming = true
          } label: {
            Label("Remove…", icon: .trash)
          }
          .destructiveMenuIcon()
        }
      }
    } else if let skill = catalogSkill {
      MarketBar {
        MarketBarAction(title: Text("Install"), busy: model.busy.contains("skill:\(skill.id)")) {
          sheet = .installSkill(skill)
        }
      }
    }
  }

  // MARK: Servers

  @ViewBuilder private var serverBody: some View {
    let spec = keptServer?.spec ?? catalogServer?.spec
    head(
      kind: MarketKind(text: String(localized: "MCP server"), icon: .mcp),
      by: catalogServer.map { [Text(verbatim: $0.publisher)] } ?? [Text("Added by you")],
      facts: [
        worksWith(skills: false),
        fact(
          Text("From"),
          Text(
            catalogServer != nil || keptServer?.source == "registry"
              ? "MCP Registry" : keptServer?.source == "kettu" ? "Kettu Marketplace" : "You")),
        fact(Text("Version"), Text(verbatim: catalogServer?.version ?? keptServer?.version ?? "—").monospacedDigit()),
        fact(Text("Updated"), Text(verbatim: MarketDay.text(catalogServer?.updated) ?? "—")),
      ])
    if let plugin = fromPlugin { PluginOriginSection(model: model, plugin: plugin) }
    if let kept = keptServer {
      MarketChooseAgents(model: model, agents: kept.agents) { next in
        Task { await model.changeServer(kept.id) { $0.agents = next } }
      }
    }
    if let spec { MarketRunsAndNeeds(host: host, title: item.title, spec: spec) }
    if keptServer == nil, let server = catalogServer, server.spec.oauthFlow == nil, !server.spec.inputs.isEmpty {
      setUp(server)
    }
    links(
      publisher: catalogServer?.publisher, repository: catalogServer?.repository, website: catalogServer?.website)
    moreLikeThis(serverNeighbours)
  }

  /// The values a local server needs, in password fields for its secrets; Install in the bar.
  private func setUp(_ server: CatalogServer) -> some View {
    Section {
      ForEach(server.spec.inputs, id: \.name) { input in
        MarketField(input: input, value: binding(input.name))
      }
    } header: {
      Text("Set up")
    } footer: {
      FormFootnoteMark {
        Text(
          "Sent to \(host.displayName) over the encrypted channel and kept in its keychain. Not kept on this iPhone, and not shown again."
        )
      }
    }
  }

  private func missing(_ server: CatalogServer) -> Bool {
    server.spec.inputs.contains {
      $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }
  }

  private func binding(_ name: String) -> Binding<String> {
    Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
  }

  /// Others from the same group of the catalog.
  private var serverNeighbours: [MarketItem] {
    guard let id = catalogServer?.id ?? keptServer?.id else { return [] }
    let section = model.catalog?.sections.first { $0.id != "featured" && $0.items.contains { $0.id == id } }
    return (section?.items ?? []).filter { $0.id != id }.prefix(3).map(MarketItem.server)
  }

  // MARK: Skills

  @ViewBuilder private var skillBody: some View {
    head(
      kind: MarketKind(text: String(localized: "Skill"), icon: .sparkles),
      by: [Text(verbatim: catalogSkill?.publisher ?? String(localized: "You"))],
      facts: [
        worksWith(skills: true),
        fact(Text("From"), Text(verbatim: sourceName)),
        fact(
          Text("Version"),
          Text(verbatim: String((catalogSkill?.version ?? keptSkill?.version ?? "—").prefix(7))).monospacedDigit()),
        fact(Text("Publisher"), Text(verbatim: catalogSkill?.publisher ?? String(localized: "You"))),
      ])
    if let plugin = fromPlugin { PluginOriginSection(model: model, plugin: plugin) }
    if let kept = keptSkill {
      MarketChooseAgents(model: model, agents: kept.agents, skills: true) { next in
        Task { await model.changeSkill(kept.id) { $0.agents = next } }
      }
    }
    links(
      publisher: catalogSkill?.publisher,
      repository: catalogSkill?.repository ?? keptSkill.flatMap { $0.source == "github" ? $0.origin : nil },
      website: nil,
      footnote: Text("An agent reads a skill when a task calls for it, so it costs little until then."))
    moreLikeThis(
      (model.skills?.catalog ?? []).filter { $0.publisher == catalogSkill?.publisher && $0.id != catalogSkill?.id }
        .prefix(3).map(MarketItem.skill))
  }

  private var sourceName: String {
    switch keptSkill?.source ?? "catalog" {
    case "github": String(localized: "GitHub")
    case "local": String(localized: "A folder")
    case "kettu": String(localized: "Kettu Marketplace")
    default: String(localized: "Skills catalog")
    }
  }

  // MARK: Parts

  /// Who publishes it, its source and site, and where to report a problem.
  @ViewBuilder private func links(publisher: String?, repository: String?, website: String?, footnote: Text? = nil)
    -> some View
  {
    let source = repository.flatMap(URL.init(string:))
    let site = website.flatMap(URL.init(string:))
    if publisher != nil || source != nil || site != nil {
      Section {
        if let publisher, !publisher.isEmpty {
          NavigationLink {
            MarketPublisherPage(model: model, publisher: publisher)
          } label: {
            LabeledContent {
              Text(verbatim: publisher)
            } label: {
              Label("Publisher", icon: .user)
            }
          }
        }
        if let source {
          OutLink(
            title: Text("Source"), icon: .sourceCode, value: Text(verbatim: source.lastPathComponent), url: source)
        }
        if let site {
          OutLink(
            title: Text("Website"), icon: .globe, value: Text(verbatim: site.host() ?? site.absoluteString), url: site)
        }
        if let source, source.host() == "github.com" {
          OutLink(title: Text("Report a problem"), icon: .flag, url: source.appending(path: "issues"))
        }
      } footer: {
        FormFootnoteMark {
          if let footnote { footnote }
        }
      }
    }
  }

  @ViewBuilder private func moreLikeThis(_ items: [MarketItem]) -> some View {
    if !items.isEmpty {
      Section {
        ForEach(items) { MarketItemRow(model: model, item: $0, sheet: $sheet) }
      } header: {
        Text("More like this")
      }
    }
  }

  // MARK: Removing

  private var uninstallTitle: String {
    String(localized: "Uninstall \(item.title)?")
  }

  private var uninstallVerb: String {
    if case .skill = item { return String(localized: "Remove") }
    if case .keptSkill = item { return String(localized: "Remove") }
    return String(localized: "Uninstall")
  }

  private var uninstallBody: String {
    keptSkill != nil
      ? String(localized: "Agents' new sessions start without it, and its files are deleted from \(host.displayName).")
      : String(localized: "New sessions start without it, and its keys are deleted from \(host.displayName).")
  }

  private func uninstall() async {
    if let kept = keptSkill {
      await model.removeSkill(kept)
    } else if let kept = keptServer {
      await model.uninstallServer(kept)
    }
  }
}

/// What one publisher lists in the catalogs: its servers and skills.
struct MarketPublisherPage: View {
  let model: MarketplaceModel
  let publisher: String
  @State private var sheet: MarketSheet?

  var body: some View {
    WithPerceptionTracking {
      let needle = publisher.lowercased()
      let items: [MarketItem] =
        (model.catalog?.sections.flatMap(\.items) ?? []).filter { $0.publisher.lowercased() == needle }
        .reduce(into: [CatalogServer]()) { list, server in
          if !list.contains(where: { $0.id == server.id }) { list.append(server) }
        }
        .map(MarketItem.server)
        + (model.skills?.catalog ?? []).filter { $0.publisher.lowercased() == needle }.map(MarketItem.skill)
      Form {
        Section {
          ForEach(items) { MarketItemRow(model: model, item: $0, sheet: $sheet) }
        } header: {
          MarketCountHeader(title: Text(verbatim: publisher), count: items.count)
        }
      }
      .formPage(Text(verbatim: publisher))
      .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    }
  }
}

/// A value a server asks for: its name in mono over the field, a password field for a secret.
struct MarketField: View {
  let input: McpInput
  @Binding var value: String
  /// The computer already holds a value for it.
  var kept = false
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Text(verbatim: input.name).font(Typography.mono(12, relativeTo: .caption)).foregroundStyle(.secondary)
        if kept {
          Text("Kept on the computer").font(.caption).foregroundStyle(.tertiary)
        } else if input.required {
          Text("Required").font(.caption).foregroundStyle(.tertiary)
        }
      }
      Group {
        if input.secret {
          SecureField(input.name, text: $value)
        } else {
          TextField(input.name, text: $value)
        }
      }
      .font(Typography.mono(14))
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .focused($focused)
      if let description = input.description, !description.isEmpty {
        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
      }
    }
    .padding(.vertical, 2)
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
  }
}

/// A warning line, as for a plugin's hooks.
struct MarketWarning: View {
  let text: Text

  var body: some View {
    Label {
      text.font(.subheadline).fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(icon: .alert).foregroundStyle(Palette.warning)
    }
  }
}

/// Names in mono chips that wrap.
struct MarketChips: View {
  let names: [String]

  var body: some View {
    MarketFlow(spacing: 5) {
      ForEach(names, id: \.self) { name in
        Text(verbatim: name)
          .font(Typography.mono(12, relativeTo: .caption))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      }
    }
  }
}

/// Lays its children out in rows, wrapping when one is full.
struct MarketFlow: Layout {
  var spacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let limit = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    var widest: CGFloat = 0
    for subview in subviews {
      let raw = subview.sizeThatFits(.unspecified)
      let width = GeometrySafety.nonNegativeFinite(raw.width)
      let height = GeometrySafety.nonNegativeFinite(raw.height)
      if x > 0, x + width > limit {
        y += line + gap
        x = 0
        line = 0
      }
      x += width + gap
      widest = max(widest, x - gap)
      line = max(line, height)
    }
    return CGSize(width: proposedWidth ?? widest, height: y + line)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x = bounds.minX
    var y = bounds.minY
    var line: CGFloat = 0
    for subview in subviews {
      let raw = subview.sizeThatFits(.unspecified)
      let size = CGSize(
        width: GeometrySafety.nonNegativeFinite(raw.width),
        height: GeometrySafety.nonNegativeFinite(raw.height)
      )
      if x > bounds.minX, x + size.width > bounds.maxX {
        y += line + gap
        x = bounds.minX
        line = 0
      }
      subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + gap
      line = max(line, size.height)
    }
  }
}

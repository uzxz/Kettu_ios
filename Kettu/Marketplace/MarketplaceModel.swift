import KettuKit
import SwiftUI

/// What a Marketplace row or page shows: a server of the catalog or one Kettu keeps, or a skill.
enum MarketItem: Hashable, Identifiable {
  case server(CatalogServer)
  case kept(MarketServer)
  case skill(CatalogSkill)
  case keptSkill(MarketSkill)

  var id: String {
    switch self {
    case .server(let s): "mcp:\(s.id)"
    case .kept(let s): "mcp:\(s.id)"
    case .skill(let s): "skill:\(s.id)"
    case .keptSkill(let s): "skill:\(s.id)"
    }
  }

  var title: String {
    switch self {
    case .server(let s): s.title
    case .kept(let s): s.title
    case .skill(let s): MarketText.title(s.name)
    case .keptSkill(let s): MarketText.title(s.name)
    }
  }

  var line: String {
    switch self {
    case .server(let s): s.description
    case .kept(let s): s.spec.runs
    case .skill(let s): s.description
    case .keptSkill(let s): s.description
    }
  }

  var official: Bool {
    switch self {
    case .server(let s): s.official
    case .skill(let s): s.official
    case .kept, .keptSkill: false
    }
  }
}

/// The tabs over the directory, as the desktop's; Published shows only while the computer is
/// signed in to Kettu.
enum MarketTab: Hashable, CaseIterable {
  case all, plugins, skills, mcp, workflows, installed, published

  var name: String {
    switch self {
    case .all: String(localized: "All")
    case .plugins: String(localized: "Plugins")
    case .skills: String(localized: "Skills")
    case .mcp: String(localized: "MCP servers")
    case .workflows: String(localized: "Workflows")
    case .installed: String(localized: "Installed")
    case .published: String(localized: "Published")
    }
  }

  /// The kind of Kettu Marketplace listings the tab lists; nil for every kind.
  var communityKind: String? {
    switch self {
    case .plugins: "agent-plugin"
    case .skills: "skill"
    case .mcp: "mcp-server"
    case .workflows: "workflow"
    default: nil
    }
  }
}

/// A Connect under way or failed, as its sheet shows it.
struct ConnectFlow: Equatable {
  enum Phase: Equatable { case starting, waiting(ConnectStart), failed(String) }

  var serverId: String
  var title: String
  /// Added to the settings by this Connect, so taken out again if it does not finish.
  var fresh: Bool
  var phase: Phase
}

/// One host's Marketplace: its catalogs, what Kettu and the agents keep, and the changes made from
/// this iPhone, which go to the host as the desktop makes them.
@Perceptible
@MainActor
final class MarketplaceModel {
  let host: HostModel

  private(set) var catalog: MarketCatalog?
  private(set) var catalogError: String?
  private(set) var skills: MarketSkills?
  private(set) var skillsError: String?
  private(set) var kept: MarketSettings?
  var keys: [String: [String]] = [:]
  private(set) var connections: [String: MarketConnection] = [:]
  private(set) var status: McpStatus?
  private(set) var search: MarketSearch?
  private(set) var searching = false
  /// What is being installed or changed, by item id.
  var busy: Set<String> = []
  var connecting: ConnectFlow?
  /// The latest change, for the page's toast.
  var toast: MarketToast?
  var query = ""
  var tab = MarketTab.all

  // The Kettu Marketplace and Published, read with the computer's own Kettu account.

  /// The directory's pages read, by kind and query.
  var communityPages: [CommunityScope: CommunityPages] = [:]
  /// Where each item installed from it stands.
  var communityInstalled: CommunityInstalled?
  /// Listings' pages as last read, by listing id.
  var listings: [String: ListingRead] = [:]
  /// Workflow listings' flows as their current versions' files read, by listing id.
  var listingFlows: [String: ListingFlow] = [:]
  /// The computer's Kettu account; nil while it is signed out or its services are off.
  var account: MarketAccount?
  var published: MarketPublished?
  var publishedError: String?
  /// A server added by hand and what its sign-in check found, for the sheet that follows Add.
  var added: AddedServer?
  /// Servers added here whose browser sign-in finishes on the computer, by id.
  var addedForComputer: [String] = []

  init(host: HostModel) {
    self.host = host
  }

  /// Reads everything at once, then follows the host's changes while the page shows.
  func open() async {
    async let a: Void = loadCatalog()
    async let b: Void = kettuPlugins.load()
    async let j: Void = kettuPlugins.loadOwn()
    async let c: Void = loadSkills()
    async let d: Void = loadKept()
    async let e: Void = loadKeys()
    async let f: Void = loadConnections()
    async let g: Void = loadStatus()
    async let h: Void = loadCommunityInstalled()
    async let i: Void = loadAccount()
    _ = await (a, b, c, d, e, f, g, h, i, j)
    for await event in host.events() {
      if let change = MarketConnectionChange(event: event) {
        connections[change.serverId] = change.connection
        finishConnect(change)
        continue
      }
      switch event["type"]?.stringValue {
      case "market.keysChanged": await loadKeys()
      case "market.publishedChanged": await loadAccount()
      case "settings.changed":
        if let settings = try? (event["settings"]?["marketplace"] ?? .null).decode(as: MarketSettings.self) {
          kept = settings
        }
      default: break
      }
    }
  }

  func refresh() async {
    async let a: Void = loadCatalog(refresh: true)
    async let b: Void = kettuPlugins.load()
    async let c: Void = loadSkills(refresh: true)
    async let d: Void = loadKept()
    async let e: Void = loadConnections()
    async let f: Void = refreshCommunity()
    async let g: Void = loadAccount()
    _ = await (a, b, c, d, e, f, g)
  }

  func loadCatalog(refresh: Bool = false) async {
    do {
      catalog = try await host.client.marketCatalog(refresh: refresh)
      catalogError = nil
    } catch {
      catalogError = error.localizedDescription
    }
  }

  func loadSkills(refresh: Bool = false) async {
    do {
      skills = try await host.client.marketSkills(refresh: refresh)
      skillsError = nil
    } catch {
      skillsError = error.localizedDescription
    }
  }

  func loadKept() async {
    if let read = try? await host.client.marketplace() { kept = read }
  }

  func loadKeys() async {
    if let read = try? await host.client.marketKeys() { keys = read }
  }

  private func loadConnections() async {
    if let read = try? await host.client.marketConnections() { connections = read }
  }

  private func loadStatus() async {
    status = try? await host.client.mcpStatus()
  }

  /// Asks the registry once typing rests, for a query of 3 to 100 characters.
  func find() async {
    let text = String(query.trimmingCharacters(in: .whitespaces).prefix(100))
    guard text.count >= 3, tab == .all || tab == .mcp else {
      search = nil
      return
    }
    try? await Task.sleep(for: .milliseconds(300))
    guard !Task.isCancelled else { return }
    searching = true
    defer { searching = false }
    search = try? await host.client.marketSearch(text)
  }

  // MARK: What is kept

  /// A server Kettu keeps; one a Connect under way added counts once it connects.
  /// A server's title for the name a workflow gives it, "GitHub" for `github`; the name itself
  /// when neither the computer nor the catalog knows it.
  func serverTitle(_ name: String) -> String {
    if let server = kept?.mcp.first(where: { $0.name == name }) { return server.title }
    let listed = (catalog?.sections ?? []).flatMap(\.items)
    return listed.first { MarketServer.name(for: $0.id, kept: []) == name }?.title ?? name
  }

  func keptServer(_ id: String) -> MarketServer? {
    if let flow = connecting, flow.fresh, flow.serverId == id { return nil }
    return kept?.mcp.first { $0.id == id }
  }
  func keptSkill(_ id: String) -> MarketSkill? { kept?.skills.first { $0.id == id } }

  func isInstalled(_ item: MarketItem) -> Bool {
    switch item {
    case .server(let s): keptServer(s.id) != nil
    case .kept: true
    case .skill(let s): keptSkill(s.id) != nil
    case .keptSkill: true
    }
  }

  /// The agents the host lists that a server or skill can be given, as the agent menu lists them.
  var agents: [AgentStatus] { host.setUpAgents.filter { $0.hidden != true && !$0.isOff } }

  /// Pi starts with fixed arguments, so Kettu has nowhere to hand it a skills folder.
  static func takesSkills(_ agentId: String) -> Bool { AgentMark.harness(agentId) != "pi" }

  /// The tabs this computer shows: Published only while it is signed in to Kettu.
  var tabs: [MarketTab] { MarketTab.allCases.filter { $0 != .published || account != nil } }

  /// How many things Kettu and the agents keep, as the Installed tab counts them.
  var installedCount: Int {
    (kept?.mcp.count ?? 0) + (kept?.skills.count ?? 0) + kettuPlugins.installed.count
  }

  // MARK: Servers

  func saveServers(_ servers: [MarketServer]) async throws {
    kept = try await host.client.setMarketServers(servers)
  }

  func saveSkills(_ skills: [MarketSkill]) async throws {
    kept = try await host.client.setMarketSkills(skills)
  }

  func show(_ text: String, ok: Bool = true, waiting: Bool = false) {
    toast = MarketToast(text: text, ok: ok, waiting: waiting)
  }

  /// "Notion is ready for every agent", or for the ones chosen.
  func ready(_ name: String, _ agents: MarketAgents) {
    switch agents {
    case .all: show(String(localized: "\(name) is ready for every agent."))
    case .some(let ids):
      let names = ids.map(host.agentName).formatted(.list(type: .and))
      show(String(localized: "\(name) is ready for \(names)."))
    }
  }

  /// Kettu keeps the catalog server for `agents`, then its values go to the host's key store.
  @discardableResult
  func installServer(
    _ server: CatalogServer, agents: MarketAgents, values: [String: String], announce: Bool = true
  ) async -> Bool {
    guard !busy.contains(server.id) else { return false }
    busy.insert(server.id)
    defer { busy.remove(server.id) }
    let others = (kept?.mcp ?? []).filter { $0.id != server.id }
    let entry = MarketServer(
      id: server.id, name: MarketServer.name(for: server.id, kept: others), title: server.title,
      source: Self.source(of: server.id), version: server.version, spec: server.spec, agents: agents, on: true)
    do {
      try await saveServers(others + [entry])
    } catch {
      show(String(localized: "Couldn't install \(server.title): \(error.localizedDescription)"), ok: false)
      return false
    }
    let filled = values.filter { !$0.value.isEmpty }
    if !filled.isEmpty {
      do {
        keys = try await host.client.setMarketKeys(serverId: server.id, values: filled)
      } catch {
        show(
          String(localized: "\(server.title) is installed, but its keys weren't saved: \(error.localizedDescription)"),
          ok: false)
        return true
      }
    }
    if announce { ready(server.title, agents) }
    return true
  }

  /// Sends the values typed for a kept server's inputs to the host's key store; the rest stay.
  func changeKeys(_ server: MarketServer, values: [String: String]) async -> Bool {
    guard !values.isEmpty, !busy.contains(server.id) else { return false }
    busy.insert(server.id)
    defer { busy.remove(server.id) }
    do {
      keys = try await host.client.setMarketKeys(serverId: server.id, values: values)
      show(String(localized: "Saved \(server.title)'s keys on \(host.displayName)."))
      return true
    } catch {
      show(String(localized: "Couldn't save \(server.title)'s keys: \(error.localizedDescription)"), ok: false)
      return false
    }
  }

  /// Keeps a server whose sign-in opens a browser, which only the computer can finish, so the page
  /// says it waits there until it connects.
  func keepForComputer(_ server: CatalogServer, agents: MarketAgents) async {
    if keptServer(server.id) == nil {
      guard await installServer(server, agents: agents, values: [:], announce: false) else { return }
    }
    if !addedForComputer.contains(server.id) { addedForComputer.append(server.id) }
  }

  /// Connect on a server not yet added: the code's sheet for a sign-in with a code; one that
  /// finishes in a browser is added for every agent and finished on the computer, which the
  /// directory's banner says.
  func connect(_ server: CatalogServer) -> MarketSheet? {
    if server.spec.oauthFlow == "device" { return .connect(server, nil) }
    Task { await keepForComputer(server, agents: .all) }
    return nil
  }

  /// The servers added here that still wait for their sign-in on the computer.
  var finishingOnComputer: [String] {
    addedForComputer.filter { id in
      guard keptServer(id) != nil else { return false }
      if case .connected? = connections[id] { return false }
      return true
    }
  }

  func changeServer(_ id: String, _ change: (inout MarketServer) -> Void) async {
    guard var servers = kept?.mcp, let index = servers.firstIndex(where: { $0.id == id }) else { return }
    change(&servers[index])
    do {
      // By id, so a change made at the same time on the computer or another device is kept.
      kept = try await host.client.editMarketServers(put: [servers[index]], kept: servers)
    } catch {
      show(String(localized: "Couldn't change \(servers[index].title): \(error.localizedDescription)"), ok: false)
    }
  }

  func uninstallServer(_ server: MarketServer) async {
    do {
      kept = try await host.client.editMarketServers(
        remove: [server.id], kept: (kept?.mcp ?? []).filter { $0.id != server.id })
      show(String(localized: "\(server.title) uninstalled."))
    } catch {
      show(String(localized: "Couldn't change \(server.title): \(error.localizedDescription)"), ok: false)
    }
  }

  /// Where a server Kettu keeps came from, by its id: the Kettu Marketplace's or the registry's.
  static func source(of id: String) -> String { CommunityIds.listing(of: id) != nil ? "kettu" : "registry" }

  // MARK: Connecting

  /// Connects a server that signs in with OAuth; a catalog server is installed for `agents` first,
  /// since connecting is installing. GitHub's device code needs no callback, so it finishes here;
  /// a browser sign-in's callback reaches only the computer, so that one waits on it.
  func connect(_ server: CatalogServer?, kept keptOne: MarketServer?, agents: MarketAgents) async {
    guard let id = server?.id ?? keptOne?.id, let title = server?.title ?? keptOne?.title else { return }
    if let flow = connecting, flow.serverId == id, flow.phase == .starting { return }
    connecting = ConnectFlow(serverId: id, title: title, fresh: false, phase: .starting)
    if let server, keptServer(id) == nil {
      connecting?.fresh = true
      let others = (kept?.mcp ?? []).filter { $0.id != id }
      do {
        try await saveServers(
          others + [
            MarketServer(
              id: id, name: MarketServer.name(for: id, kept: others), title: title, source: Self.source(of: id),
              version: server.version, spec: server.spec, agents: agents, on: true)
          ])
      } catch {
        connecting = ConnectFlow(serverId: id, title: title, fresh: false, phase: .failed(error.localizedDescription))
        return
      }
      // Cancelled while it was saved.
      guard connecting?.serverId == id else { return await dropFresh(id) }
    }
    let start: ConnectStart
    do {
      start = try await host.client.connectServer(id)
    } catch {
      return await fail(id, error.localizedDescription)
    }
    guard let flow = connecting, flow.serverId == id, flow.phase == .starting else {
      try? await host.client.cancelConnect(start.loginId)
      return
    }
    connecting?.phase = .waiting(start)
    // The sign-in ends in `market.connectionChanged`; past five minutes it is given up.
    try? await Task.sleep(for: .seconds(300))
    if case .waiting(let waiting)? = connecting?.phase, waiting.loginId == start.loginId {
      try? await host.client.cancelConnect(start.loginId)
      await fail(id, String(localized: "It timed out before the sign-in finished."))
    }
  }

  private func finishConnect(_ change: MarketConnectionChange) {
    guard let flow = connecting, case .waiting(let start) = flow.phase, start.loginId == change.loginId else { return }
    if case .connected = change.connection {
      connecting = nil
      let server = keptServer(flow.serverId)
      if let server, case .some(let ids) = server.agents {
        let names = ids.map(host.agentName).formatted(.list(type: .and))
        show(String(localized: "Connected \(flow.title). \(names) can use it."))
      } else {
        show(String(localized: "Connected \(flow.title). Every agent can use it."))
      }
    } else {
      let why: String =
        switch change.connection {
        case .error(let message): message
        case .needsReconnect(let reason): reason
        default: change.error ?? String(localized: "The sign-in did not finish.")
        }
      Task { await fail(flow.serverId, change.error ?? why) }
    }
  }

  private func fail(_ id: String, _ why: String) async {
    guard let flow = connecting, flow.serverId == id else { return }
    if flow.fresh { await dropFresh(id) }
    connecting = ConnectFlow(serverId: id, title: flow.title, fresh: false, phase: .failed(why))
  }

  private func dropFresh(_ id: String) async {
    try? await saveServers((kept?.mcp ?? []).filter { $0.id != id })
  }

  /// Stops a Connect under way; a server it added goes again.
  func cancelConnect() async {
    guard let flow = connecting else { return }
    connecting = nil
    if case .waiting(let start) = flow.phase { try? await host.client.cancelConnect(start.loginId) }
    if flow.fresh { await dropFresh(flow.serverId) }
  }

  func disconnect(_ server: MarketServer) async {
    do {
      try await host.client.disconnectServer(server.id)
      connections[server.id] = .disconnected
      show(String(localized: "Disconnected from \(server.title)."))
    } catch {
      show(String(localized: "Couldn't disconnect \(server.title): \(error.localizedDescription)"), ok: false)
    }
  }

  // MARK: Skills

  @discardableResult
  func installSkill(_ source: SkillSource, agents: MarketAgents, key: String) async -> Bool {
    guard !busy.contains(key) else { return false }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      var skill = try await host.client.addSkill(source)
      skill.agents = agents
      skill.on = true
      try await saveSkills((kept?.skills ?? []).filter { $0.id != skill.id } + [skill])
      ready(MarketText.title(skill.name), agents)
      return true
    } catch {
      show(String(localized: "Couldn't add the skill: \(error.localizedDescription)"), ok: false)
      return false
    }
  }

  func changeSkill(_ id: String, _ change: (inout MarketSkill) -> Void) async {
    guard var skills = kept?.skills, let index = skills.firstIndex(where: { $0.id == id }) else { return }
    change(&skills[index])
    do {
      try await saveSkills(skills)
    } catch {
      show(
        String(localized: "Couldn't change \(MarketText.title(skills[index].name)): \(error.localizedDescription)"),
        ok: false)
    }
  }

  func removeSkill(_ skill: MarketSkill) async {
    do {
      try await saveSkills((kept?.skills ?? []).filter { $0.id != skill.id })
      show(String(localized: "\(MarketText.title(skill.name)) removed."))
    } catch {
      show(
        String(localized: "Couldn't change \(MarketText.title(skill.name)): \(error.localizedDescription)"), ok: false)
    }
  }
}

extension MarketplaceModel {
  /// The host's Kettu plugins, which the composer and New session read as well.
  var kettuPlugins: HostPlugins { HostPlugins.of(host) }

  /// An item's tile, with a remote server's site icon once read.
  func art(_ item: MarketItem) -> MarketTileArt {
    .of(item, site: siteURL(item).flatMap { SiteIcons.shared.icon(for: $0) })
  }

  /// The address a remote server connects to, whose site's icon stands in for a mark.
  func siteURL(_ item: MarketItem) -> URL? {
    let spec: McpSpec? =
      switch item {
      case .server(let server): BrandMark.named(server.brand) == nil ? server.spec : nil
      case .kept(let kept): BrandMark.named(kept.name) == nil ? kept.spec : nil
      default: nil
      }
    return spec?.url.flatMap(URL.init(string:))
  }

  /// A row's facts after its kind: who publishes it and how many installed it.
  func facts(_ item: MarketItem) -> [Text] {
    switch item {
    case .server(let server):
      return server.publisher.isEmpty ? [] : [Text(verbatim: server.publisher)]
    case .kept(let kept):
      return [Text(verbatim: kept.spec.runs)]
    case .skill(let skill):
      return [Text(verbatim: skill.publisher)]
    case .keptSkill(let skill):
      return [Text(verbatim: skill.origin)]
    }
  }
}

/// What the page's toast says, and whether it went well.
struct MarketToast: Equatable, Identifiable {
  let id = UUID()
  let text: String
  let ok: Bool
  /// Done on its side, but waiting for something such as a review.
  var waiting = false
}

/// Names as the desktop shows them.
enum MarketText {
  private static let cased: [String: String] = [
    "ai": "AI", "api": "API", "aws": "AWS", "claude": "Claude", "codex": "Codex", "css": "CSS", "docx": "DOCX",
    "github": "GitHub", "gitlab": "GitLab", "html": "HTML", "ios": "iOS", "json": "JSON", "lsp": "LSP", "mcp": "MCP",
    "md": "MD", "pdf": "PDF", "pptx": "PPTX", "pr": "PR", "sdk": "SDK", "sql": "SQL", "ui": "UI", "url": "URL",
    "xlsx": "XLSX",
  ]

  /// A name to show for a slug such as `code-review` (Code review); other names stay as they are.
  static func title(_ name: String) -> String {
    guard name.wholeMatch(of: /[a-z0-9][a-z0-9._-]*/) != nil else { return name }
    let words = name.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
    return words.enumerated().map { index, word in
      cased[word] ?? (index == 0 ? word.prefix(1).uppercased() + word.dropFirst() : word)
    }
    .joined(separator: " ")
  }

  /// "48K installs", or "1 install".
  static func installs(_ count: Int) -> Text {
    count < 1000
      ? Text("\(count) installs")
      : Text("\(count.formatted(.number.notation(.compactName))) installs")
  }
}

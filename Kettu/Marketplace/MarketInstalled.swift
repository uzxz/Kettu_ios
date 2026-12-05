import KettuKit
import SwiftUI

/// Installed: what is built in first, then the Kettu plugins, the MCP servers and Skills Kettu keeps,
/// and what each agent keeps itself, by folder and read only. A row ends with its switch,
/// an Update before it, or what a sign-in needs; who it goes to is in its facts.
struct InstalledList: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }

  var body: some View {
    WithPerceptionTracking {
      let servers = model.kept?.mcp ?? []
      let skills = model.kept?.skills ?? []
      let plugins = model.kettuPlugins.installed
      let kettu = model.status?.servers.first(where: \.builtIn)
      let kettuSkills = model.skills?.builtIn ?? []
      if kettu != nil || !kettuSkills.isEmpty {
        Section {
          if let kettu { kettuRow(kettu) }
          if !kettuSkills.isEmpty { kettuSkillsRow(kettuSkills) }
        } header: {
          MarketCountHeader(title: Text("Built in"), count: (kettu == nil ? 0 : 1) + (kettuSkills.isEmpty ? 0 : 1))
        }
      }
      if !plugins.isEmpty {
        Section {
          ForEach(plugins) { pluginRow($0) }
        } header: {
          MarketCountHeader(title: Text("Plugins"), count: plugins.count)
        }
      }
      if !servers.isEmpty {
        Section {
          ForEach(servers) { serverRow($0) }
        } header: {
          MarketCountHeader(title: Text("MCP servers"), count: servers.count)
        }
      }
      if !skills.isEmpty {
        Section {
          ForEach(skills) { skillRow($0) }
        } header: {
          MarketCountHeader(title: Text("Skills"), count: skills.count)
        }
      }
      agentsOwn
      if servers.isEmpty && skills.isEmpty && plugins.isEmpty && model.kept != nil {
        MarketNote(text: Text("Nothing is installed yet. Find servers, Skills and plugins under All."))
      }
    }
  }

  // MARK: Built in

  private func kettuRow(_ kettu: McpStatus.Server) -> some View {
    MarketRow(
      tile: MarketTile(art: .kettu, size: .list), title: kettu.title, tight: true,
      tags: [MarketKind(text: String(localized: "MCP"), icon: .mcp), MarketKind(text: String(localized: "Built in"))]
    ) {
      InstalledFacts {
        if kettu.running {
          Circle().fill(Palette.success).frame(width: 8, height: 8)
          Text("Running · \(kettu.tools.count) tools")
        } else {
          Circle().fill(Palette.danger).frame(width: 8, height: 8)
          Text(verbatim: kettu.error ?? String(localized: "Not running")).foregroundStyle(Palette.danger)
        }
      }
    } trailing: {
      KettuAgentsMenu(model: model)
    }
    .marketRowInsets(tight: true)
  }

  private func kettuSkillsRow(_ skills: [BuiltInSkill]) -> some View {
    MarketRow(
      tile: MarketTile(art: .kettu, size: .list), title: String(localized: "Kettu skills"), tight: true,
      tags: [
        MarketKind(text: String(localized: "Skill"), icon: .sparkles), MarketKind(text: String(localized: "Built in")),
      ]
    ) {
      InstalledFacts {
        Text(verbatim: "kettu-*").font(Typography.mono(12, relativeTo: .caption))
        InstalledSep()
        Text("\(skills.count) skills, handed with the server")
      }
    } trailing: {
      EmptyView()
    }
    .marketRowInsets(tight: true)
  }

  // MARK: MCP servers

  private func serverRow(_ server: MarketServer) -> some View {
    let update = model.update(forKept: server.id, version: server.version)
    return NavigationLink {
      if let listing = CommunityIds.listing(of: server.id) {
        CommunityItemPage(model: model, listingId: listing, name: server.title)
      } else {
        McpServerPage(model: model, serverId: server.id)
      }
    } label: {
      MarketRow(tile: MarketTile(art: art(server), size: .list), title: server.title, tight: true) {
        InstalledFacts {
          if let plugin = model.kettuPlugins.plugin(ofItem: server.id) {
            InstalledFrom(name: model.pluginName(plugin))
            InstalledSep()
          }
          if let update {
            Text("\(update) available").foregroundStyle(Palette.primaryInk)
          } else {
            serverState(server)
          }
          InstalledAgents(ids: server.agents.ids(in: model))
        }
        .opacity(server.on ? 1 : 0.6)
      } trailing: {
        HStack(spacing: 10) {
          if update != nil { updateButton(server.id) { await updateServer(server) } }
          serverEnd(server)
        }
      }
    }
    .kettuNavigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets(tight: true)
  }

  /// "Connected as sam", what a sign-in needs, where it runs or what it connects to.
  @ViewBuilder private func serverState(_ server: MarketServer) -> some View {
    if !server.on {
      Text("Off")
    } else if server.spec.oauthFlow != nil {
      switch model.connections[server.id] {
      case .connected(let account?)?: Text("Connected as \(account)").foregroundStyle(Palette.success)
      case .connected?: Text("Connected").foregroundStyle(Palette.success)
      case .needsReconnect?: Text("Needs reconnecting").foregroundStyle(Palette.att)
      case .error(let message)?: Text(verbatim: message).foregroundStyle(Palette.danger)
      default:
        if model.finishingOnComputer.contains(server.id) {
          Text("Finish signing in on \(host.displayName)").foregroundStyle(Palette.att)
        } else {
          Text("Not connected").foregroundStyle(Palette.att)
        }
      }
    } else if let url = server.spec.url {
      Text("Connects to \(URL(string: url)?.host() ?? url)")
    } else {
      Text(
        "Runs with \(((server.spec.json["command"]?.stringValue ?? server.spec.runs) as NSString).lastPathComponent)")
    }
  }

  /// The switch, or what a sign-in needs before there is anything to switch.
  @ViewBuilder private func serverEnd(_ server: MarketServer) -> some View {
    switch server.spec.oauthFlow == nil ? nil : model.connections[server.id] {
    case .needsReconnect?, .error?:
      Button("Reconnect") { sheet = .connect(nil, server) }.marketAction()
    case nil where server.spec.oauthFlow == "device":
      Button("Connect") { sheet = .connect(nil, server) }.marketAction()
    default:
      Toggle(
        "\(server.title) on",
        isOn: Binding(get: { server.on }, set: { on in Task { await model.changeServer(server.id) { $0.on = on } } })
      )
      .kettuLabelsHidden()
    }
  }

  private func updateServer(_ server: MarketServer) async {
    switch await model.updateCommunityServer(server) {
    case .done: break
    case .ask(let plan): sheet = .bundle(plan, kept: server)
    case .blocked(let plan):
      model.show(String(localized: "Can't install \(plan.name) here: \(plan.blocked ?? "")"), ok: false)
    }
  }

  private func art(_ server: MarketServer) -> MarketTileArt {
    if let entry = model.catalog?.sections.flatMap(\.items).first(where: { $0.id == server.id }) {
      return model.art(.server(entry))
    }
    return model.art(.kept(server))
  }

  // MARK: Skills

  private func skillRow(_ skill: MarketSkill) -> some View {
    let update = model.update(forKept: skill.id, version: skill.version)
    let title = MarketText.title(skill.name)
    return NavigationLink {
      if let listing = CommunityIds.listing(of: skill.id) {
        CommunityItemPage(model: model, listingId: listing, name: title)
      } else {
        MarketItemPage(model: model, item: MarketItem.keptSkill(skill))
      }
    } label: {
      MarketRow(tile: MarketTile(art: .of(.keptSkill(skill)), size: .list), title: title, tight: true) {
        InstalledFacts {
          if let plugin = model.kettuPlugins.plugin(ofItem: skill.id) {
            InstalledFrom(name: model.pluginName(plugin))
          } else {
            Text(verbatim: by(skill))
          }
          InstalledSep()
          if let update {
            Text("\(update) available").foregroundStyle(Palette.primaryInk)
          } else {
            Text(verbatim: agentsWords(skill.agents, skills: true))
          }
        }
        .opacity(skill.on ? 1 : 0.6)
      } trailing: {
        HStack(spacing: 10) {
          if update != nil { updateButton(skill.id) { await model.updateCommunitySkill(skill) } }
          Toggle(
            "\(title) on",
            isOn: Binding(get: { skill.on }, set: { on in Task { await model.changeSkill(skill.id) { $0.on = on } } })
          )
          .kettuLabelsHidden()
        }
      }
    }
    .kettuNavigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets(tight: true)
  }

  /// Who publishes a kept skill: the catalog's publisher, else where it came from.
  private func by(_ skill: MarketSkill) -> String {
    if let listed = model.skills?.catalog.first(where: { $0.id == skill.id }) { return listed.publisher }
    if skill.source == "local" { return String(localized: "Your folder") }
    return skill.origin
  }

  // MARK: Plugins

  private func pluginRow(_ plugin: InstalledKettuPlugin) -> some View {
    let contents = plugin.contents
    let update = pluginUpdate(plugin)
    return NavigationLink {
      PluginDestination(model: model, plugin: plugin)
    } label: {
      MarketRow(
        tile: MarketTile(art: .kettuPlugin(name: contents.name, icon: contents.icon), size: .list),
        title: model.pluginName(plugin), tight: true,
        tags: plugin.development ? [MarketKind(text: String(localized: "Dev"))] : [], holds: contents.tags
      ) {
        InstalledFacts {
          Text(verbatim: plugin.publisher(model: model))
          InstalledSep()
          if let held = plugin.held {
            (held.version.map { Text("\($0) asks for more") } ?? Text("An update asks for more"))
              .foregroundStyle(Palette.warning)
          } else if let update {
            Text("\(update) available").foregroundStyle(Palette.primaryInk)
          } else {
            Text("^[\(contents.itemCount) item](inflect: true)")
            InstalledSep()
            Text("Every agent")
          }
        }
        .opacity(plugin.enabled ? 1 : 0.6)
      } trailing: {
        HStack(spacing: 10) {
          if plugin.held == nil, update != nil {
            if model.busy.contains(MarketplaceModel.pluginBusy(plugin.id)) {
              ProgressView()
            } else {
              Button("Update") { Task { await model.checkPluginUpdate(plugin) } }.marketAction()
            }
          }
          Toggle(
            "\(model.pluginName(plugin)) on",
            isOn: Binding(get: { plugin.enabled }, set: { on in Task { await model.setPluginOn(plugin, on) } })
          )
          .kettuLabelsHidden()
        }
      }
    }
    .kettuNavigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets(tight: true)
  }

  /// The version a plugin from the Kettu Marketplace can update to.
  private func pluginUpdate(_ plugin: InstalledKettuPlugin) -> String? {
    guard case .kettu(let id) = plugin.source else { return nil }
    return model.communityInstalled?.standings[id]?.update(from: plugin.contents.version)
  }

  // MARK: The agents' own

  /// The skills each agent keeps itself, once per folder however many agents read it, and the
  /// file where an agent keeps MCP servers of its own. Kettu only reads them.
  @ViewBuilder private var agentsOwn: some View {
    let own = (model.skills?.own ?? []).filter { $0.plugin == nil }
    let folders = Dictionary(grouping: own) { ($0.path as NSString).deletingLastPathComponent }
    let places = (model.status?.places ?? []).filter(\.exists)
    let names = Set(own.map { "\(($0.path as NSString).deletingLastPathComponent)/\($0.name)" })
    let ownPlugins = model.kettuPlugins.own?.plugins ?? []
    if !own.isEmpty || !places.isEmpty || !ownPlugins.isEmpty {
      Section {
        ForEach(ownPlugins, id: \.self) { plugin in
          MarketRow(
            tile: MarketTile(art: .glyph(.puzzle), size: .list), title: MarketText.title(plugin.name), tight: true
          ) {
            InstalledFacts {
              Text(verbatim: host.agentName(plugin.agentId))
              InstalledSep()
              Text(verbatim: plugin.version ?? String(localized: "Plugin"))
              InstalledSep()
              Text("managed by the agent")
            }
          } trailing: {
            EmptyView()
          }
          .opacity(plugin.enabled ? 1 : 0.5)
          .marketRowInsets(tight: true)
        }
        let keys = folders.keys.sorted()
        ForEach(keys, id: \.self) { folder in
          let skills = folders[folder] ?? []
          // The line over the next folder's head runs the card's width.
          let more = folder != keys.last || !places.isEmpty
          let unique = Dictionary(grouping: skills, by: \.name).values.compactMap(\.first).sorted { $0.name < $1.name }
          InstalledFolderHead(
            icon: .folder, path: Self.homeShort(folder), agents: Array(Set(skills.map(\.agentId))).sorted())
          ForEach(Array(unique.enumerated()), id: \.element.path) { index, skill in
            MarketRow(tile: MarketTile(art: .glyph(.sparkles), size: .list), title: skill.name, tight: true) {
              InstalledFacts {
                Text(verbatim: skill.description.isEmpty ? String(localized: "No description") : skill.description)
              }
            } trailing: {
              EmptyView()
            }
            .opacity(skill.enabled ? 1 : 0.5)
            .alignmentGuide(.listRowSeparatorLeading) { more && index == unique.count - 1 ? $0[.leading] : 52 }
            .marketRowInsets(tight: true)
            .listRowSeparator(index == 0 ? .hidden : .automatic, edges: .top)
          }
        }
        ForEach(places, id: \.path) { place in
          InstalledFolderHead(icon: .doc, path: Self.homeShort(place.path), agents: [place.agentId])
          MarketRow(
            tile: MarketTile(art: .glyph(.mcp), size: .list), title: String(localized: "MCP servers it configured"),
            tight: true
          ) {
            InstalledFacts {
              if let command = place.listCommand {
                Text("\(command) in \(host.agentName(place.agentId)) lists them")
              } else {
                Text("Kept by \(host.agentName(place.agentId))")
              }
              InstalledSep()
              Text("read-only")
            }
          } trailing: {
            EmptyView()
          }
          .alignmentGuide(.listRowSeparatorLeading) { place.path == places.last?.path ? 52 : $0[.leading] }
          .marketRowInsets(tight: true)
          .listRowSeparator(.hidden, edges: .top)
        }
      } header: {
        MarketCountHeader(title: Text("Agents’ own"), count: names.count + places.count + ownPlugins.count)
      } footer: {
        FormFootnoteMark {
          Text("Kettu only reads these. Change them where the agent keeps them.")
        }
      }
    }
  }

  // MARK: Parts

  /// Update before a row's switch, turning while it runs.
  @ViewBuilder private func updateButton(_ id: String, run: @escaping () async -> Void) -> some View {
    let key = id.hasPrefix("community:") ? id : CommunityIds.listing(of: id).map { "community:\($0)" } ?? id
    if model.busy.contains(key) {
      ProgressView()
    } else {
      Button("Update") { Task { await run() } }.marketAction()
    }
  }

  /// "Every agent", "Every agent but Pi" for Skills, or the agents named.
  private func agentsWords(_ agents: MarketAgents, skills: Bool) -> String {
    switch agents {
    case .all:
      let left = skills ? model.agents.filter { !MarketplaceModel.takesSkills($0.id) } : []
      return left.isEmpty
        ? String(localized: "Every agent")
        : String(localized: "Every agent but \(left.map(\.name).formatted(.list(type: .and)))")
    case .some(let ids):
      return ids.isEmpty ? String(localized: "No agent") : ids.map(host.agentName).formatted(.list(type: .and))
    }
  }

  /// A path with the home folder as `~`, for showing only.
  static func homeShort(_ path: String) -> String {
    path.replacing(/^(\/Users\/[^\/]+|\/home\/[^\/]+|\/root|[A-Za-z]:\\Users\\[^\\]+)(?=[\\\/]|$)/, with: "~")
  }
}

/// An Installed row's facts (`.mrow-facts`): its state, then who it goes to, on one line.
private struct InstalledFacts<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 5) { content }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .tracking(-0.125)
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
  }
}

/// "From <plugin>" on an item the plugin brought.
private struct InstalledFrom: View {
  let name: String

  var body: some View {
    HStack(spacing: 3) {
      Image(icon: .puzzle).font(Typography.icon(12))
      Text("From \(name)")
    }
  }
}

private struct InstalledSep: View {
  var body: some View { Text(verbatim: "·").foregroundStyle(Palette.faint) }
}

/// The agents a server goes to, as their marks after a dot.
private struct InstalledAgents: View {
  let ids: [String]

  var body: some View {
    if !ids.isEmpty {
      InstalledSep()
      ForEach(ids.prefix(4), id: \.self) { AgentMark($0, size: 13) }
      if ids.count > 4 { Text(verbatim: "+\(ids.count - 4)") }
    }
  }
}

/// A folder or file the agents keep things in (`.fhead`), with the agents that read it.
private struct InstalledFolderHead: View {
  let icon: ImageResource
  let path: String
  let agents: [String]

  var body: some View {
    HStack(spacing: 8) {
      Image(icon: icon).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
      Text(verbatim: path).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
        .lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 8)
      HStack(spacing: 3) {
        ForEach(agents, id: \.self) { AgentMark($0, size: 14) }
      }
    }
    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    .formRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 4, trailing: 14))
    .listRowSeparator(.hidden, edges: .bottom)
    .accessibilityElement(children: .combine)
  }
}

/// "4 agents" on Kettu's own row: the agents its server goes to, each ticked in the menu.
private struct KettuAgentsMenu: View {
  let model: MarketplaceModel
  @State private var failed: String?

  private var admin: HostAdminModel { model.host.admin }

  var body: some View {
    WithPerceptionTracking {
      let off = admin.settings?.mcp.kettu.off
      let agents = model.agents
      let count = agents.count { !(off ?? []).contains($0.id) }
      Menu {
        ForEach(agents, id: \.id) { agent in
          Toggle(
            isOn: Binding(
              get: { !(off ?? []).contains(agent.id) },
              set: { on in set(agent.id, on: on, off: off ?? []) })
          ) {
            Text(verbatim: agent.name)
          }
        }
        // The app's own switch is for rows; a menu ticks its items.
        .toggleStyle(.automatic)
      } label: {
        HStack(spacing: 3) {
          Text("\(count) agents")
          Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
        }
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink)
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(height: 30)
        .background { Color.clear.raised(.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
      }
      .menuActionDismissBehavior(.disabled)
      .tint(Palette.ink)
      .disabled(off == nil || !model.host.state.isConnected)
      .accessibilityLabel(Text("Agents that get Kettu's tools"))
      .alert(
        "Couldn't change Kettu's tools", isPresented: Binding(get: { failed != nil }, set: { _ in failed = nil })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(verbatim: failed ?? "")
      }
    }
  }

  private func set(_ agentId: String, on: Bool, off: [String]) {
    let next = on ? off.filter { $0 != agentId } : off + [agentId]
    Task {
      do {
        try await admin.update(HostSettingsPatch().kettuServerOff(next))
      } catch {
        failed = error.localizedDescription
      }
    }
  }
}

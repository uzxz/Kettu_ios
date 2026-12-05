import KettuKit
import SwiftUI

/// The MCP servers tab's own groups, above the catalog, as the desktop's MCP column has them: the
/// notice of servers found, Your servers, Found elsewhere and Terminal and apps.
struct McpTabSections: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?
  @State private var foundOpen = false

  private var library: McpLibrary { McpLibrary.of(model.host) }
  private var host: HostModel { model.host }

  var body: some View {
    WithPerceptionTracking {
      notice
      yours
      found
      McpTerminalGroup(model: model, sheet: $sheet)
    }
  }

  // MARK: The notice

  @ViewBuilder private var notice: some View {
    let fresh = library.fresh
    if library.discovery?.notice != nil, !fresh.isEmpty {
      let names = McpWords.owners(fresh.flatMap(\.sources), host: host)
      Section {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .top, spacing: 11) {
            Tile(icon: .search, tone: .blue, size: .small)
            VStack(alignment: .leading, spacing: 1) {
              Text("Found \(fresh.count) servers in \(names.formatted(.list(type: .and)))")
                .font(Typography.scaled(15, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
              Text("Kettu doesn’t have them yet.").foregroundStyle(Palette.ink2)
            }
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
              Task { await library.dismissNotice() }
            } label: {
              Image(icon: .close).font(Typography.icon(15)).foregroundStyle(Palette.faint)
                .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .padding(.trailing, -4)
            .accessibilityLabel(Text("Dismiss"))
          }
          Button("Review and import") { sheet = .importMcp(nil) }
            .buttonStyle(.secondary(.small))
            .padding(.leading, 39)
        }
        .formRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 12))
      }
    }
  }

  // MARK: Your servers

  @ViewBuilder private var yours: some View {
    let servers = model.kept?.mcp ?? []
    Section {
      if servers.isEmpty, model.kept != nil {
        MarketNote(text: Text("No MCP servers yet.")).padding(.vertical, 4)
      }
      ForEach(servers) { server in
        McpLibraryRow(model: model, server: server, sheet: $sheet)
      }
    } header: {
      CountedHeader(title: Text("Your servers"), count: servers.count)
    }
  }

  // MARK: Found elsewhere

  @ViewBuilder private var found: some View {
    let rows = library.found
    let shown = foundOpen ? rows : Array(rows.prefix(3))
    let errors = library.discovery?.errors ?? []
    Section {
      if library.discoveryFailed {
        McpLine(icon: .alertCircle, text: Text("Could not look for MCP servers on this computer.")) {
          Button("Try again") { Task { await library.loadDiscovery() } }.buttonStyle(.secondary(.small))
        }
      } else if library.discovery == nil {
        FormLoadingRow().padding(.vertical, 12)
      } else if rows.isEmpty && errors.isEmpty {
        MarketNote(text: Text("No other MCP servers found.")).padding(.vertical, 4)
      }
      ForEach(shown) { row in
        McpFoundRow(model: model, row: row, sheet: $sheet)
      }
      if !foundOpen && rows.count > 3 {
        let rest = Array(rows.dropFirst(3))
        MarketFold(
          tiles: rest.prefix(3).map { McpTileArt.found(name: $0.name, spec: $0.spec) },
          texts: [Text("Show all \(rows.count)")]
        ) {
          withAnimation(.kettuSnappy) { foundOpen = true }
        }
      }
      ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
        let owner = McpWords.owner(agentId: error.source.agentId, app: error.source.app, host: host)
        McpLine(
          icon: .alertCircle,
          text: Text(
            "Could not read \(owner)’s file · \(McpWords.fileReason(error.reason, line: error.line))"),
          path: error.source.path
        ) {
          McpCopyPath(path: error.source.path) { model.show($0) }
        }
      }
    } header: {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          CountedHeader(title: Text("Found elsewhere"), count: rows.count)
          Spacer(minLength: 8)
          if library.discovery != nil, !rows.isEmpty || !errors.isEmpty {
            Button("Import…") { sheet = .importMcp(nil) }
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.primaryInk)
              .textCase(nil)
          }
        }
        Text("Importing leaves their own config alone.")
          .font(Typography.scaled(13, relativeTo: .footnote)).fontWeight(.regular).foregroundStyle(Palette.ink3)
      }
    }
    .id("mcp-found")
  }
}

/// A server of the library (`.srv`): its state and transport, its tools and the agents that get
/// it, what it needs under them, and its switch. It opens the server's page.
struct McpLibraryRow: View {
  let model: MarketplaceModel
  let server: MarketServer
  @Binding var sheet: MarketSheet?
  @State private var signingIn = false

  private var library: McpLibrary { McpLibrary.of(model.host) }

  var body: some View {
    WithPerceptionTracking {
      let check = library.state(of: server, connection: model.connections[server.id])
      let agents = server.agents.ids(in: model)
      NavigationLink {
        McpServerPage(model: model, serverId: server.id)
      } label: {
        McpRow(tile: McpTiles.kept(server, model: model), name: Text(verbatim: MarketText.title(server.title))) {
          McpFacts([
            AnyView(McpStateLabel(check: check, spec: server.spec)), AnyView(Text(McpWords.transport(server.spec))),
          ])
          if case .connected(let tools, _, _, _)? = check {
            McpFacts([AnyView(Text("\(tools) tools")), AnyView(McpAgentMarks(ids: agents))])
          } else if !agents.isEmpty {
            McpAgentMarks(ids: agents)
          }
          if check == .needsSignIn, server.spec.oauthFlow == "browser" {
            Text("Sign in on \(model.host.displayName)")
          }
        } actions: {
          if check == .needsSignIn, server.spec.oauthFlow != "browser", server.spec.isRemote {
            Button("Sign in") { Task { await signIn() } }
              .buttonStyle(.secondary(.small)).disabled(signingIn)
          }
          if case .error? = check {
            Button("Check") { Task { await recheck() } }.buttonStyle(.secondary(.small))
          }
          if let changes = library.toolChanges[server.id] {
            Button("Review") { sheet = .toolReview(serverId: server.id, title: server.title) }
              .buttonStyle(.secondary(.small))
            McpTag(text: Text(verbatim: McpWords.changedTag(changes)))
          }
        } trailing: {
          Toggle(
            isOn: Binding(get: { server.on }, set: { on in Task { await model.changeServer(server.id) { $0.on = on } } })
          ) {
            Text("\(server.title) on")
          }
          .kettuLabelsHidden()
        }
      }
      .kettuNavigationLinkIndicatorVisibility(.hidden)
      .mcpRowInsets()
      .task { if let url = model.siteURL(.kept(server)) { await SiteIcons.shared.load([url]) } }
    }
  }

  private func recheck() async {
    do {
      try await library.check(server.id)
    } catch {
      model.show(String(localized: "Could not check this server."), ok: false)
    }
  }

  private func signIn() async {
    signingIn = true
    sheet = await model.mcpSignIn(server)
    signingIn = false
  }
}

/// A server found in an agent's or an app's file: its transport and where it is, the keys written
/// in it, Import and the files' paths.
struct McpFoundRow: View {
  let model: MarketplaceModel
  let row: McpDiscoveryRow
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }

  var body: some View {
    WithPerceptionTracking {
      let owners = McpWords.owners(row.sources, host: host)
      let keys = row.sources.contains { !$0.keys.isEmpty }
      McpRow(
        tile: McpTiles.found(name: row.name, spec: row.spec), name: Text(verbatim: MarketText.title(row.name)),
        newDot: row.isNew
      ) {
        ViewThatFits(in: .horizontal) {
          McpFacts([
            AnyView(Text(McpWords.transport(row.spec))), AnyView(Text("In \(owners.formatted(.list(type: .and)))")),
          ])
          .fixedSize()
          VStack(alignment: .leading, spacing: 2) {
            Text(McpWords.transport(row.spec))
            Text("In \(owners.formatted(.list(type: .and)))").truncationMode(.tail)
          }
        }
        if keys {
          HStack(spacing: 4) {
            Image(icon: .key).font(Typography.icon(13))
            if row.differentKeys.isEmpty {
              Text("Hard-coded keys")
            } else {
              Text("Keys differ in \(row.sources.count) places")
            }
          }
          .foregroundStyle(Palette.warning)
        }
      } trailing: {
        Button(row.existing.isEmpty ? "Import" : "Import another copy…") { sheet = .importMcp(row.id) }
          .buttonStyle(.secondary(.small))
          .fixedSize()
        Menu {
          ForEach(row.sources) { source in
            Button {
              UIPasteboard.general.string = source.path
              model.show(String(localized: "Copied the path"))
            } label: {
              Label(
                "Copy path from \(McpWords.owner(agentId: source.agentId, app: source.app, host: host))", icon: .copy)
            }
          }
        } label: {
          Image(icon: .more).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
            .frame(width: 24, height: 30).contentShape(Rectangle())
        }
        .padding(.trailing, -4)
        .accessibilityLabel(Text("Configuration files"))
      }
      .mcpRowInsets()
      .task { if let url = row.spec.url.flatMap(URL.init(string:)) { await SiteIcons.shared.load([url]) } }
    }
  }
}

/// A found server's tile as the fold's small tiles take it.
@MainActor
enum McpTileArt {
  static func found(name: String, spec: McpSpec) -> MarketTileArt {
    if let mark = BrandMark.named(name) { return .mark(mark) }
    if let url = spec.url.flatMap(URL.init(string:)), let icon = SiteIcons.shared.icon(for: url) { return .site(icon) }
    return .tinted(MarketTileArt.server, MarketHue.of(name))
  }
}

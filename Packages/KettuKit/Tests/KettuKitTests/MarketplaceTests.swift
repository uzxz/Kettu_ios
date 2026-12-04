import Foundation
import Testing

@testable import KettuKit

// The Marketplace's requests as the agent host validates them (`src/agent-host/validate.ts`) and
// its answers as `src/shared/marketplace.ts` shapes them.

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let notionSpec: JSONValue = [
  "type": "http", "transport": "streamable-http", "url": "https://mcp.notion.com/mcp", "headers": [],
  "oauth": ["flow": "browser"],
]

private let postgresSpec: JSONValue = [
  "type": "stdio", "command": "npx", "args": ["-y", "@modelcontextprotocol/server-postgres"],
  "env": [
    ["name": "DATABASE_URL", "input": true, "secret": true, "required": true, "description": "The database"],
    ["name": "LOG", "value": "1"],
  ],
]

private let notion: JSONValue = [
  "id": "com.notion/mcp", "title": "Notion", "publisher": "Notion Labs", "official": true,
  "description": "Search your workspace", "version": "1.0.0", "updated": nil, "repository": nil,
  "website": "https://notion.so", "brand": "notion", "spec": notionSpec,
]

private let keptServer: JSONValue = [
  "id": "io.github.modelcontextprotocol/postgres", "name": "postgres", "title": "Postgres", "source": "registry",
  "version": "0.6.2", "spec": postgresSpec, "agents": ["claude-code", "codex"], "on": true,
]

private func j(_ value: JSONValue) -> JSONValue { value }

@Suite struct MarketplaceDecoding {
  @Test func readsTheCatalogAndASpecsInputs() throws {
    let catalog: MarketCatalog = try j([
      "sections": [["id": "featured", "items": [notion]]], "fetchedAt": 1_762_000_000_000, "error": nil,
    ]).decode()
    let server = try #require(catalog.sections.first?.items.first)
    #expect(server.official && server.brand == "notion")
    #expect(server.spec.isRemote && server.spec.oauthFlow == "browser")
    #expect(server.spec.runs == "https://mcp.notion.com/mcp")
    let local: McpSpec = try postgresSpec.decode()
    #expect(local.runs == "npx -y @modelcontextprotocol/server-postgres")
    #expect(local.inputs.map(\.name) == ["DATABASE_URL"])
    #expect(local.inputs.first?.secret == true && local.inputs.first?.required == true)
  }

  @Test func readsConnectionsAndConnectStarts() throws {
    let connections: [String: MarketConnection] = try j([
      "a": ["state": "connected", "account": "amigoer"], "b": ["state": "disconnected"],
      "c": ["state": "needs-reconnect", "reason": "expired"], "d": ["state": "error", "message": "refused"],
    ]).decode()
    #expect(connections["a"] == .connected(account: "amigoer"))
    #expect(connections["b"] == .disconnected)
    #expect(connections["c"] == .needsReconnect(reason: "expired"))
    #expect(connections["d"] == .error(message: "refused"))
    let device: ConnectStart = try j([
      "loginId": "l1", "kind": "device", "userCode": "K7QF-2MXP", "verificationUri": "https://github.com/login/device",
      "expiresAt": 1_762_000_900_000,
    ]).decode()
    #expect(
      device
        == .device(
          loginId: "l1", userCode: "K7QF-2MXP", verificationUri: "https://github.com/login/device",
          expiresAt: 1_762_000_900_000))
    let browser: ConnectStart = try j(["loginId": "l2", "kind": "browser", "url": "https://x"]).decode()
    #expect(browser.loginId == "l2")
    let change = try #require(
      MarketConnectionChange(event: [
        "type": "market.connectionChanged", "serverId": "s", "connection": ["state": "connected", "account": nil],
        "loginId": "l1",
      ]))
    #expect(change.connection == .connected(account: nil) && change.loginId == "l1")
    #expect(MarketConnectionChange(event: ["type": "usage.changed"]) == nil)
  }

  @Test func readsSkillsAndKettusServer() throws {
    let skills: MarketSkills = try j([
      "catalog": [
        [
          "id": "anthropics/skills:pdf", "name": "pdf", "description": "PDF files", "publisher": "Anthropic",
          "official": true, "repository": "https://github.com/anthropics/skills", "path": "skills/pdf",
          "version": nil,
        ]
      ],
      "own": [
        [
          "agentId": "claude-code", "name": "release-notes", "description": "", "path": "/u/.claude/skills/x",
          "enabled": true, "plugin": nil,
        ]
      ],
      "error": nil,
    ]).decode()
    #expect(skills.catalog.first?.name == "pdf" && skills.own.first?.plugin == nil)
    #expect(skills.builtIn == nil)
    let handed: MarketSkills = try j([
      "catalog": [], "own": [], "error": nil,
      "builtIn": [["name": "kettu-sessions", "description": "Hand work to another session"]],
    ]).decode()
    #expect(handed.builtIn?.map(\.name) == ["kettu-sessions"])
    let status: McpStatus = try j([
      "servers": [
        [
          "name": "kettu", "title": "Kettu", "builtIn": true, "running": true, "error": nil,
          "tools": [["name": "create_artifact", "description": "Creates"]],
        ]
      ],
      "places": [
        [
          "agentId": "claude-code", "path": "/u/.claude.json", "exists": true, "env": nil, "chosen": false,
          "project": ".mcp.json", "listCommand": "/mcp",
        ]
      ],
    ]).decode()
    #expect(status.servers.first?.tools.count == 1 && status.places.first?.listCommand == "/mcp")
  }

  @Test func namesARegistryServerAsTheDesktopDoes() {
    let kept = [
      MarketServer(
        id: "x", name: "github", title: "", source: "registry", version: nil, spec: McpSpec(json: [:]), agents: .all,
        on: true)
    ]
    #expect(MarketServer.name(for: "io.github.github/github-mcp-server", kept: kept) == "github-2")
    #expect(MarketServer.name(for: "com.notion/mcp", kept: []) == "mcp")
    #expect(MarketServer.name(for: "io.github.modelcontextprotocol/server-postgres", kept: []) == "server-postgres")
    #expect(MarketServer.name(for: "a/Kettu", kept: []) == "kettu-2")
  }
}

@Suite struct MarketplaceRequests {
  @Test func readsAndWritesTheKeptServersWholeWithTheirSpecUntouched() async throws {
    let settings: JSONValue = ["general": ["sessionTitles": true], "marketplace": ["mcp": [keptServer], "skills": []]]
    let channel = RecordingChannel(["settings.get": settings, "settings.update": settings])
    let client = HostClient(channel: channel)
    let kept = try await client.marketplace()
    var server = try #require(kept.mcp.first)
    #expect(server.agents == .some(["claude-code", "codex"]))
    server.on = false
    server.agents = .all
    _ = try await client.setMarketServers([server])
    var written = keptServer.objectValue ?? [:]
    written["on"] = false
    written["agents"] = "all"
    #expect(channel.requests.last?.method == "settings.update")
    #expect(channel.requests.last?.params == ["patch": ["marketplace": ["mcp": [.object(written)]]]])
  }

  @Test func sendsTheParamsTheHostValidates() async throws {
    let channel = RecordingChannel([
      "market.catalog": ["sections": [], "fetchedAt": nil, "error": nil],
      "market.search": ["query": "notion", "items": [notion], "error": nil],
      "market.connect": ["loginId": "l", "kind": "open"],
      "market.addSkill": [
        "id": "anthropics/skills:pdf", "name": "pdf", "description": "", "source": "catalog", "origin": "o",
        "version": nil, "agents": "all", "on": true,
      ],
      "marketplace.setKeys": ["s": ["DATABASE_URL"]],
    ])
    let client = HostClient(channel: channel)
    _ = try await client.marketCatalog()
    _ = try await client.marketCatalog(refresh: true)
    _ = try await client.marketSearch("notion")
    _ = try await client.connectServer("com.notion/mcp")
    try await client.cancelConnect("l")
    let skill = try await client.addSkill(.catalog(id: "anthropics/skills:pdf"))
    #expect(skill.agents == .all)
    let keys = try await client.setMarketKeys(serverId: "s", values: ["DATABASE_URL": "postgres://", "OLD": nil])
    #expect(keys == ["s": ["DATABASE_URL"]])
    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "market.catalog", "market.catalog", "market.search", "market.connect", "market.cancelConnect",
        "market.addSkill", "marketplace.setKeys",
      ])
    #expect(asked[0].params == [:])
    #expect(asked[1].params == ["refresh": true])
    #expect(asked[2].params == ["query": "notion"])
    #expect(asked[3].params == ["serverId": "com.notion/mcp"])
    #expect(asked[5].params == ["source": ["kind": "catalog", "id": "anthropics/skills:pdf"]])
    #expect(
      asked[6].params == ["patch": ["serverId": "s", "values": ["DATABASE_URL": "postgres://", "OLD": nil]]])
  }
}

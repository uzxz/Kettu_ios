import Foundation
import Testing

@testable import KettuKit

// The MCP library's requests as the agent host validates them (`src/agent-host/validate.ts`) and
// the import choices as the desktop's import dialog builds them.

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let failures: [String: HostRequestError]
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:], failing failures: [String: HostRequestError] = [:]) {
    self.results = results
    self.failures = failures
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    if let failure = failures[method], params["patch"]?["marketplace"]?["mcpEdit"] != nil { throw failure }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let commandSpec = McpSpec(json: ["type": "stdio", "command": "npx", "args": ["-y", "brave"], "env": []])

private func row(
  _ id: String, name: String? = nil, sources: [McpDiscoverySource] = [], differentKeys: [String] = [],
  existing: [String] = [], nameConflict: Bool = false
) -> McpDiscoveryRow {
  McpDiscoveryRow(
    id: id, name: name ?? id, spec: commandSpec, sources: sources, differentKeys: differentKeys, existing: existing,
    nameConflict: nameConflict)
}

@Suite struct McpImportChoices {
  @Test func checksOnlyRowsThatNeedNoChoice() {
    let rows = [
      row("notion"),
      row("brave", differentKeys: ["BRAVE_API_KEY"]),
      row("postgres", nameConflict: true),
      row("github", existing: ["io.github.github/github-mcp-server"]),
    ]
    let picks = McpImportPlan.picks(rows: rows, add: false)
    #expect(picks.map(\.rowId) == ["notion", "brave", "postgres"])
    #expect(picks.map(\.checked) == [true, false, false])
    #expect(picks[2].name == "")
    #expect(
      McpImportPlan.choices(picks, add: false, keptNames: []) == [
        McpImportChoice(id: "notion", name: "notion", agents: .all, another: false)
      ])
  }

  @Test func aServerKeptAlreadyComesOnlyAsAnotherCopyWhenAskedFor() {
    let rows = [row("notion"), row("brave", differentKeys: ["K"], existing: ["manual:1"])]
    let picks = McpImportPlan.picks(rows: rows, add: false, given: "brave")
    #expect(picks.map(\.rowId) == ["notion", "brave"])
    #expect(picks.map(\.checked) == [false, false])
    #expect(picks[1].copy && picks[1].another && picks[1].name == "")
  }

  @Test func choosingAFileTakesItsNameAndWaitsForTheCheck() {
    let sources = [
      McpDiscoverySource(id: "a", name: "brave-search", path: "~/.claude.json", agentId: "claude-code", keys: ["K"]),
      McpDiscoverySource(id: "b", name: "brave", path: "~/.codex/config.toml", agentId: "codex", keys: ["K"]),
    ]
    let found = row("brave", sources: sources, differentKeys: ["K"])
    var pick = McpImportPlan.picks(rows: [found], add: false)[0]
    #expect(!pick.checked)
    pick = McpImportPlan.choose("b", in: found, pick: pick)
    #expect(pick.sourceId == "b" && pick.name == "brave" && !pick.checked)
    pick.name = "brave-work"
    pick = McpImportPlan.choose("a", in: found, pick: pick)
    #expect(pick.sourceId == "a" && pick.name == "brave-work")
    pick.checked = true
    #expect(
      McpImportPlan.choices([pick], add: false, keptNames: [])
        == [McpImportChoice(id: "brave", sourceId: "a", name: "brave-work", agents: .all, another: false)])
  }

  @Test func aCopyCannotTakeTheFileTheOtherTook() {
    let sources = [
      McpDiscoverySource(id: "a", name: "brave", path: "p", keys: ["K"]),
      McpDiscoverySource(id: "b", name: "brave", path: "q", keys: ["K"], imported: true),
    ]
    let found = row("brave", sources: sources, differentKeys: ["K"])
    var first = McpImportPick(row: found, checked: true)
    first.sourceId = "a"
    let copy = McpImportPick(row: found, checked: false, copy: true)
    let picks = [first, copy]
    #expect(McpImportPlan.blocked(sources[0], for: copy, among: picks))
    #expect(McpImportPlan.blocked(sources[1], for: first, among: picks))
    #expect(!McpImportPlan.blocked(sources[0], for: first, among: picks))
  }

  @Test func refusesNamesTheLibraryWouldRefuse() {
    var a = McpImportPick(row: row("a"), checked: true)
    var b = McpImportPick(row: row("b"), checked: true)
    #expect(McpImportPlan.choices([a, b], add: false, keptNames: ["a"]) == nil)
    a.name = "Kettu"
    #expect(McpImportPlan.choices([a], add: false, keptNames: []) == nil)
    a.name = "kettu"
    #expect(McpImportPlan.choices([a], add: false, keptNames: []) == nil)
    a.name = "same"
    b.name = "same"
    #expect(McpImportPlan.choices([a, b], add: false, keptNames: []) == nil)
    b.checked = false
    #expect(McpImportPlan.choices([a, b], add: false, keptNames: [])?.map(\.name) == ["same"])
    // Adding sends every row, checked or not.
    b.name = "other"
    #expect(McpImportPlan.choices([a, b], add: true, keptNames: [])?.map(\.name) == ["same", "other"])
    #expect(McpImportPlan.choices([], add: true, keptNames: []) == nil)
  }
}

@Suite struct McpLibraryRequests {
  @Test func sendsChoicesWithoutTheFieldsLeftOut() async throws {
    let channel = RecordingChannel(["market.importMcp": ["s1"]])
    let ids = try await HostClient(channel: channel).importMcp([
      McpImportChoice(id: "brave", name: "brave", agents: .some(["codex"])),
      McpImportChoice(id: "x", sourceId: "b", name: "x-2", agents: .all, another: true),
    ])
    #expect(ids == ["s1"])
    #expect(
      channel.requests.last?.params == [
        "choices": [
          ["id": "brave", "name": "brave", "agents": ["codex"]],
          ["id": "x", "sourceId": "b", "name": "x-2", "agents": "all", "another": true],
        ]
      ])
  }

  @Test func asksForTheTerminalAndTheCallsAsTheHostTakesThem() async throws {
    let channel = RecordingChannel(["market.mcpCalls": ["calls": []]])
    let client = HostClient(channel: channel)
    // The host takes a whole number of milliseconds and refuses a fraction.
    _ = try await client.mcpCalls(serverId: "s", failed: true, since: 1000.6, query: "get")
    _ = try await client.mcpCalls(serverId: "s", failed: false, since: 1000)
    try await client.mcpTerminalOn("app:cursor", planId: "p")
    try await client.mcpTerminalResolve("claude-code", choices: ["github": "kettu"])
    try await client.mcpTerminalRestore("codex", backupId: "b")
    try await client.stopMcp(serverId: "s", instance: "i")
    _ = try? await client.mcpInsight()
    let asked = channel.requests
    #expect(asked[0].params == ["serverId": "s", "failed": true, "since": 1000, "query": "get"])
    #expect(asked[1].params == ["serverId": "s", "failed": false, "since": 1000])
    #expect(asked[2].params == ["target": "app:cursor", "planId": "p"])
    #expect(asked[3].params == ["target": "claude-code", "choices": ["github": "kettu"]])
    #expect(asked[4].params == ["target": "codex", "backupId": "b"])
    #expect(asked[5].params == ["serverId": "s", "instance": "i"])
    #expect(asked[6].method == "market.mcpInsight" && asked[6].params == .null)
  }

  @Test func readsTheHostsShapes() throws {
    let check: JSONValue = ["state": "error", "reason": "command-not-found", "step": "start"]
    #expect(
      try check.decode(as: McpCheck.self)
        == .error(reason: "command-not-found", step: "start", seconds: nil, status: nil, detail: nil))
    let connected: JSONValue = [
      "state": "connected", "tools": 21, "startMs": 1400, "initializeMs": 200, "toolsMs": 100,
    ]
    #expect(
      try connected.decode(as: McpCheck.self) == .connected(tools: 21, startMs: 1400, initializeMs: 200, toolsMs: 100))
    let row: JSONValue = [
      "target": "app:windsurf", "file": "/u/.codeium/windsurf/mcp_config.json", "on": false, "own": 0,
      "backedUpAt": nil, "changed": 0, "error": "invalid-json",
    ]
    let terminal = try row.decode(as: McpTerminalRow.self)
    #expect(terminal.switchDisabled && McpTerminalApps.app(of: terminal.target) == "windsurf")
    #expect(McpTerminalApps.app(of: "claude-code") == nil)
  }

  @Test func showsSignInForAnOAuthServerThatIsNotConnected() {
    #expect(McpCheck.shown(check: nil, oauth: true, connection: .disconnected) == .needsSignIn)
    #expect(McpCheck.shown(check: .needsSignIn, oauth: true, connection: .connected(account: nil)) == nil)
    let failed = McpCheck.error(reason: "http", step: nil, seconds: nil, status: 500, detail: nil)
    #expect(McpCheck.shown(check: failed, oauth: true, connection: .disconnected) == failed)
    #expect(McpCheck.shown(check: .checking, oauth: true, connection: .disconnected) == .checking)
    #expect(McpCheck.shown(check: nil, oauth: false, connection: nil) == nil)
  }
}

@Suite struct KeptServerFields {
  private let kept: JSONValue = [
    "id": "manual:1", "name": "postgres", "title": "Postgres", "source": "manual", "version": nil,
    "spec": ["type": "stdio", "command": "uvx", "args": ["postgres-mcp"], "env": []], "agents": "all", "on": true,
    "run": ["mode": "folder"], "toolsOff": ["drop_table"], "projects": ["mode": "only", "paths": ["/p"]],
    "importedFrom": [["path": "/u/.cursor/mcp.json", "app": "Cursor"]],
  ]

  @Test func aServerWrittenBackKeepsWhatThisVersionDoesNotShow() throws {
    var server = try kept.decode(as: MarketServer.self)
    #expect(server.runMode == "folder" && server.toolsOff == ["drop_table"] && server.importedFrom.count == 1)
    server.on = false
    var expected = kept.objectValue ?? [:]
    expected["on"] = false
    #expect(try JSONValue(encoding: server) == .object(expected))
  }

  @Test func dropsRunSettingsBackAtTheirDefaults() throws {
    var server = try kept.decode(as: MarketServer.self)
    server.run = McpRun(mode: "session", idleMinutes: 10, startSeconds: 30)
    server.toolsOff = []
    server.projects = nil
    let written = try JSONValue(encoding: server)
    #expect(written["run"] == nil && written["toolsOff"] == nil && written["projects"] == nil)
    server.run = McpRun(mode: "all", idleMinutes: 10)
    #expect(try JSONValue(encoding: server)["run"] == ["mode": "all"])
  }

  @Test func editsTheListAndFallsBackToTheWholeListOnAnOldHost() async throws {
    let settings: JSONValue = ["marketplace": ["mcp": [kept], "skills": []]]
    let server = try kept.decode(as: MarketServer.self)
    let fresh = RecordingChannel(["settings.update": settings])
    _ = try await HostClient(channel: fresh).editMarketServers(remove: ["manual:1"], kept: [server])
    #expect(fresh.requests.last?.params == ["patch": ["marketplace": ["mcpEdit": ["remove": ["manual:1"]]]]])

    let old = RecordingChannel(
      ["settings.update": settings],
      failing: [
        "settings.update": HostRequestError(code: "invalid_params", message: "Unknown setting \"marketplace.mcpEdit\"")
      ])
    _ = try await HostClient(channel: old).editMarketServers(remove: ["manual:1"], kept: [server])
    #expect(old.requests.map(\.method) == ["settings.update", "settings.update"])
    #expect(old.requests.last?.params == ["patch": ["marketplace": ["mcp": []]]])
  }
}

@Suite struct McpCommandLines {
  @Test func splitsAsTheDesktopDoes() {
    #expect(McpCommand.split("npx -y  @x/server") == ["npx", "-y", "@x/server"])
    #expect(McpCommand.split(#"uvx "my tool" 'a b' c\ d"#) == ["uvx", "my tool", "a b", "c d"])
    #expect(McpCommand.split(#"say "a \"q\" b""#) == ["say", #"a "q" b"#])
    #expect(McpCommand.split(#"echo '' x"#) == ["echo", "", "x"])
    #expect(McpCommand.split("open 'quote") == nil)
    #expect(McpCommand.split("   ") == [])
  }

  @Test func writesALineThatReadsBackTheSame() {
    let args = ["--root", "/My Files", "it's", "a=b"]
    let line = McpCommand.format("uvx", args)
    #expect(line == #"uvx --root '/My Files' 'it'\''s' a=b"#)
    #expect(McpCommand.split(line) == ["uvx"] + args)
  }

  @Test func replacesOnlyTheCommandOfACommandServer() {
    let spec = McpSpec(json: ["type": "stdio", "command": "npx", "args": ["a"], "env": [["name": "K", "value": "v"]]])
    #expect(spec.commandLine == "npx a")
    let next = spec.running("uvx postgres-mcp --access-mode=restricted")
    #expect(next?.json["command"] == "uvx")
    #expect(next?.json["args"] == ["postgres-mcp", "--access-mode=restricted"])
    #expect(next?.json["env"] == spec.json["env"])
    #expect(spec.running("  ") == nil)
    #expect(McpSpec(json: ["type": "http", "url": "https://x"]).running("npx") == nil)
  }
}

@Suite struct McpCallsAsTheHostSendsThem {
  @Test func readsATerminalCallWithANullSession() async throws {
    let call: JSONValue = [
      "at": 1_795_792_926_898, "serverId": "manual:1", "sessionId": nil, "agentId": "claude-code",
      "tool": "delete_note", "ms": 0, "bytes": 41, "result": "ok", "folder": "/u/habit-tracker",
    ]
    let channel = RecordingChannel(["market.mcpCalls": ["calls": [call]]])
    let calls = try await HostClient(channel: channel).mcpCalls(serverId: "manual:1", failed: false, since: 0)
    #expect(calls.count == 1)
    #expect(calls.first?.sessionId == nil && calls.first?.folder == "/u/habit-tracker" && calls.first?.ms == 0)
  }
}

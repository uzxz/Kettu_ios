import Foundation
import Testing

@testable import KettuKit

// Harnesses, an agent's page and updates, as the agent host validates the requests
// (`src/agent-host/validate.ts`) and `src/shared/agent-host.ts` and `src/shared/updates.ts` shape
// what it sends.

private final class HarnessChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func forget() { asked.withLock { $0.removeAll() } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

/// Claude Code's default agent on an API key, its program from Homebrew with an update out, and
/// a failed update's log.
private let claude: JSONValue = [
  "id": "claude-code", "name": "Claude Code", "harnessId": "claude-code", "harnessName": "Claude Code",
  "isDefault": true, "registered": true, "uninstallCommand": "brew uninstall --cask claude-code", "hidden": false,
  "disabled": false, "apiKey": ["set": true, "providers": true], "state": "available", "version": nil,
  "package": [
    "name": "@anthropic-ai/claude-agent-sdk", "version": "0.3.8", "installed": true, "isSdk": true,
  ],
  "signIn": "signed-in", "authMethods": [], "canLogout": true,
  "account": ["kind": "api_key", "label": "Anthropic API key", "email": nil],
  "limits": [], "detail": nil, "installUrl": nil, "progress": [], "launchCommand": "claude",
  "binaryOverride": nil, "binaryCommand": nil, "update": nil, "updateCheckedAt": 1_763_190_000_000,
  "updateSkipped": false,
  "task": [
    "kind": "update", "state": "failed", "command": "brew upgrade --cask claude-code", "method": "brew",
    "progress": ["==> Upgrading claude-code", "Error: Download failed: timed out"],
    "error": "brew upgrade --cask claude-code failed: Download failed",
  ],
  "installMethods": [],
  "cli": [
    "command": "claude",
    "installed": ["path": "/opt/homebrew/bin/claude", "version": "2.1.42", "variable": nil, "problem": nil],
    "method": "brew", "update": ["version": "2.2.0", "command": "brew upgrade --cask claude-code"],
  ],
  "configDir": ["runs": "/Users/a/.claude", "active": nil, "created": false],
  "kettuServer": ["runs": true, "active": nil],
  "capabilities": [:],
]

/// An added Claude Code agent with its dot, as the host lists it after the default one.
private let work: JSONValue = [
  "id": "claude-code~work", "name": "Work", "harnessId": "claude-code", "harnessName": "Claude Code",
  "isDefault": false, "hidden": false, "color": "violet", "apiKey": ["set": false, "providers": true],
  "state": "available", "version": nil, "signIn": "unknown", "limits": [], "updateSkipped": false,
  "updateCheckedAt": nil, "task": nil, "installMethods": [],
]

/// OpenCode with an active plan, a key-based provider and one that needs signing in again.
private let openCode: JSONValue = [
  "id": "opencode", "name": "OpenCode", "harnessId": "opencode", "harnessName": "OpenCode", "isDefault": true,
  "state": "ready", "version": "1.4.2", "limits": [], "apiKey": nil, "updateSkipped": true,
  "providersError": nil, "binaryCommand": "opencode",
  "providers": [
    [
      "id": "anthropic", "name": "Anthropic",
      "methods": [["type": "oauth", "label": "Claude Pro/Max"], ["type": "key", "label": "API key"]],
      "accounts": [["id": "a1", "label": "Claude Max", "method": "oauth", "needsAuth": false, "active": true]],
      "loginCommand": "opencode auth login anthropic", "usage": nil,
    ],
    [
      "id": "openrouter", "name": "OpenRouter", "methods": [["type": "key", "label": "API key"]],
      "accounts": [["id": "o1", "label": "API key", "method": "key", "needsAuth": false]],
      "loginCommand": "",
      "usage": [
        "state": "ready", "limits": [], "balances": [["label": "Credits", "amount": 12.4, "currency": "USD"]],
        "observedAt": 1_763_190_000_000, "error": nil,
      ],
    ],
    [
      "id": "github-copilot", "name": "GitHub Copilot", "methods": [["type": "oauth", "label": "Sign in"]],
      "accounts": [["id": nil, "label": "", "method": "env", "needsAuth": true]],
      "loginCommand": "opencode auth login github-copilot", "usage": nil,
    ],
  ],
  "task": [
    "kind": "install", "state": "running", "command": "npm install -g opencode-ai@1.4.2", "method": "npm",
    "progress": ["npm warn deprecated node-domexception@1.0.0"], "error": nil,
  ],
]

@Suite struct HarnessDecoding {
  @Test func readsWhatHarnessesAndAnAgentsPageShow() throws {
    let status = try claude.decode(as: AgentStatus.self)
    #expect(status.apiKey == AgentStatus.ApiKey(set: true, providers: true))
    #expect(status.uninstallCommand == "brew uninstall --cask claude-code")
    #expect(status.updateCheckedAt == 1_763_190_000_000)
    #expect(status.updateSkipped == false)
    #expect(status.package?.name == "@anthropic-ai/claude-agent-sdk")
    #expect(status.package?.version == "0.3.8")
    #expect(status.package?.isSdk == true)
    #expect(status.task?.method == "brew")
    #expect(status.task?.progress == ["==> Upgrading claude-code", "Error: Download failed: timed out"])
    #expect(status.cli?.update?.version == "2.2.0")
    #expect(status.color == nil)

    let added = try work.decode(as: AgentStatus.self)
    #expect(added.color == "violet")
    #expect(added.apiKey?.set == false)
    #expect(AgentStatus.colors.contains("violet"))
  }

  @Test func readsOpenCodesProvidersAndTheirCredentials() throws {
    let status = try openCode.decode(as: AgentStatus.self)
    #expect(status.apiKey == nil)
    #expect(status.updateSkipped == true)
    #expect(status.task?.state == "running")
    let providers = try #require(status.providers)
    #expect(providers.map(\.id) == ["anthropic", "openrouter", "github-copilot"])
    #expect(providers[0].activeAccount?.id == "a1")
    #expect(providers[0].takesKey)
    #expect(providers[0].loginCommand == "opencode auth login anthropic")
    #expect(providers[1].activeAccount == nil)
    #expect(providers[1].usage?.balances.first?.amount == 12.4)
    #expect(!providers[2].takesKey)
    #expect(providers[2].accounts?.first?.id == nil)
    #expect(providers[2].accounts?.first?.needsAuth == true)
  }

  @Test func readsAnAdapterInstallThatRunsWithoutATask() throws {
    let json: JSONValue = [
      "id": "agoragentic", "name": "Agoragentic", "harnessId": "agoragentic", "isDefault": true,
      "registered": false, "state": "installing", "limits": [], "task": nil,
      "package": ["name": "agoragentic-acp", "version": "0.4.1", "installed": false],
      "progress": ["added 112 packages in 6s"],
    ]
    let status = try json.decode(as: AgentStatus.self)
    #expect(status.task == nil)
    #expect(status.state == "installing")
    #expect(status.progress == ["added 112 packages in 6s"])
  }

  @Test func readsAStatusFromAHostOlderThanTheseFields() throws {
    let json: JSONValue = [
      "id": "codex", "name": "Codex", "state": "ready", "limits": [],
      "package": ["installed": true], "task": ["kind": "install", "state": "running", "command": "npm i"],
      "providers": [["id": "openai", "name": "OpenAI"]],
    ]
    let status = try json.decode(as: AgentStatus.self)
    #expect(status.apiKey == nil)
    #expect(status.package?.name == nil)
    #expect(status.task?.progress == nil)
    #expect(status.providers?.first?.accounts == nil)
    #expect(status.providers?.first?.takesKey == false)
  }

  @Test func readsTheEnvironmentAndAnUninstallsResult() async throws {
    let channel = HarnessChannel([
      "agents.environment": [
        "source": "login-shell", "shell": "/bin/zsh", "resolvedAt": 1_763_190_000_000, "durationMs": 412,
        "warning": nil, "nodeVersion": "v22.11.0", "npmPath": "/opt/homebrew/bin/npm",
      ],
      "agents.uninstall": [
        "command": "brew uninstall --cask claude-code", "error": "Error: claude-code is not installed",
      ],
      "agents.reloadEnvironment": [claude, openCode],
    ])
    let client = HostClient(channel: channel)
    let environment = try await client.agentEnvironment()
    #expect(environment.source == "login-shell")
    #expect(environment.shell == "/bin/zsh")
    #expect(environment.durationMs == 412)
    let result = try await client.uninstallHarness("claude-code", removeProgram: true)
    #expect(
      result
        == HarnessUninstall(command: "brew uninstall --cask claude-code", error: "Error: claude-code is not installed"))
    #expect(try await client.reloadEnvironment().map(\.id) == ["claude-code", "opencode"])
    #expect(channel.requests.map(\.method) == ["agents.environment", "agents.uninstall", "agents.reloadEnvironment"])
    #expect(channel.requests[1].params == ["agentId": "claude-code", "removeProgram": true])
  }

  @Test func readsWhichVersionNotNowPutOffAndWhetherUpdateStartedTheDownload() throws {
    let json: JSONValue = [
      "state": ["kind": "downloading", "version": "0.2.2", "percent": 62, "manual": true],
      "mode": "install", "readOnly": false, "current": "0.2.1", "updatedFrom": nil, "dismissed": "0.2.2",
    ]
    let downloading = try json.decode(as: HostUpdateStatus.self)
    #expect(downloading.state == .downloading(version: "0.2.2", percent: 62))
    #expect(downloading.manual)
    #expect(downloading.dismissed == "0.2.2")
    let olderJSON: JSONValue = [
      "state": ["kind": "available", "version": "0.2.2", "mode": "install"], "current": "0.2.1",
    ]
    let older = try olderJSON.decode(as: HostUpdateStatus.self)
    #expect(older.dismissed == nil)
    #expect(!older.manual)
  }
}

@Suite struct HarnessRequests {
  @Test func namesEachRequestAsTheHostDoes() async throws {
    let channel = HarnessChannel(["agents.check": [openCode]])
    let client = HostClient(channel: channel)
    #expect(try await client.checkAgents("opencode").map(\.id) == ["opencode"])
    _ = try await client.checkAgents()
    #expect(channel.requests.map(\.params) == [["agentId": "opencode"], [:]])
    #expect(channel.requests.map(\.method) == ["agents.check", "agents.check"])
    channel.forget()
    try await client.reinstallHarness("opencode")
    try await client.retryAgent("opencode")
    try await client.cancelAgentTask("opencode")
    try await client.skipAgentUpdate("codex")
    try await client.unskipAgentUpdate("codex")
    try await client.clearApiKey("claude-code~work")
    try await client.setAgentColor("claude-code~work", color: "teal")
    try await client.cancelUpdate()
    try await client.dismissUpdate()
    #expect(
      channel.requests.map(\.method) == [
        "agents.reinstall", "agents.retry", "agents.cancelTask", "agents.skipUpdate", "agents.unskipUpdate",
        "agents.clearApiKey", "settings.setAgentColor", "updates.cancel", "updates.dismiss",
      ])
    #expect(channel.requests[0].params == ["agentId": "opencode"])
    #expect(channel.requests[3].params == ["agentId": "codex"])
    #expect(channel.requests[6].params == ["agentId": "claude-code~work", "color": "teal"])
    #expect(channel.requests[7].params == .null)
    #expect(channel.requests[8].params == .null)
  }

  @Test func leavesAnEmptyBaseUrlAndModelOut() async throws {
    let channel = HarnessChannel()
    let client = HostClient(channel: channel)
    try await client.setApiKey("codex", key: "sk-proj-1", baseUrl: "", model: nil)
    try await client.setApiKey(
      "claude-code~work", key: "sk-ant-2", baseUrl: "https://gateway.example.com", model: "claude-sonnet-4-5")
    #expect(channel.requests.map(\.method) == ["agents.setApiKey", "agents.setApiKey"])
    #expect(channel.requests[0].params == ["agentId": "codex", "key": "sk-proj-1"])
    #expect(
      channel.requests[1].params == [
        "agentId": "claude-code~work", "key": "sk-ant-2", "baseUrl": "https://gateway.example.com",
        "model": "claude-sonnet-4-5",
      ])
  }

  @Test func shapesEachProviderActionAsTheHostValidatesIt() async throws {
    let channel = HarnessChannel()
    let client = HostClient(channel: channel)
    try await client.activateProvider("opencode", providerId: "openrouter", credentialId: "o1")
    try await client.logOutProvider("opencode", providerId: "anthropic", credentialId: "a1")
    try await client.setProviderKey("opencode", providerId: "deepseek", key: "sk-ds-3")
    #expect(channel.requests.map(\.method) == Array(repeating: "agents.providerAction", count: 3))
    #expect(
      channel.requests[0].params == [
        "agentId": "opencode", "providerId": "openrouter", "action": "activate", "credentialId": "o1",
      ])
    #expect(
      channel.requests[1].params == [
        "agentId": "opencode", "providerId": "anthropic", "action": "logout", "credentialId": "a1",
      ])
    // A key makes a new credential, so it takes no credential id.
    #expect(
      channel.requests[2].params == [
        "agentId": "opencode", "providerId": "deepseek", "action": "set-key", "key": "sk-ds-3",
      ])
  }

  @Test func marksAHarnessUninstalledWithItsDefaultAgentOff() {
    #expect(
      HostSettingsPatch().uninstalled("claude-code").json == [
        "agents": ["claude-code": ["uninstalled": true, "enabled": false]]
      ])
  }
}

@Suite(.serialized) struct ApiKeyKeeping {
  /// Every value the app's defaults hold, written out, to look for a key in.
  private func defaultsText() -> String {
    let suites = [UserDefaults.standard] + [UserDefaults(suiteName: AppGroup.id)].compactMap { $0 }
    return suites.map { String(describing: $0.dictionaryRepresentation()) }.joined()
  }

  @Test func sendsAnAgentsKeyOnlyInItsRequest() async throws {
    let key = "sk-ant-api03-\(UUID().uuidString)"
    let channel = HarnessChannel()
    let client = HostClient(channel: channel)
    try await client.setApiKey("claude-code~work", key: key, baseUrl: nil, model: nil)
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].params["key"] == .string(key))
    #expect(!defaultsText().contains(key))
  }

  @Test func sendsAProvidersKeyOnlyInItsRequest() async throws {
    let key = "sk-or-v1-\(UUID().uuidString)"
    let channel = HarnessChannel()
    let client = HostClient(channel: channel)
    try await client.setProviderKey("opencode", providerId: "openrouter", key: key)
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].params["key"] == .string(key))
    #expect(!defaultsText().contains(key))
  }
}

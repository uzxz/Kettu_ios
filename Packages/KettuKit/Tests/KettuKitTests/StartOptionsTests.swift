import Foundation
import Testing

@testable import KettuKit

// An agent's options as the hosts write them (`src/agent-host/claude/config.ts`,
// `src/agent-host/codex/config.ts`, `src/agent-host/acp/mapper.ts`): a switch such as Fast mode is
// listed only for a model that has it, so the list changes with the model.

private func select(_ id: String, _ category: String, _ value: String, _ choices: [String]) -> JSONValue {
  [
    "id": .string(id), "name": .string(id), "category": .string(category), "type": "select", "value": .string(value),
    "choices": .array(choices.map { ["value": .string($0), "name": .string($0.capitalized)] }),
  ]
}

private let ultracode: JSONValue = [
  "id": "__ultracode", "name": "Ultracode", "description": "Runs several agents", "category": "other",
  "type": "boolean", "value": "default", "defaultValue": nil, "indicator": true, "idleOnly": true,
]

private let claudeFast: JSONValue = [
  "id": "fast", "name": "Fast mode", "description": "Faster responses on supported models",
  "category": "model_config", "type": "boolean", "value": false,
]

private let codexFast: JSONValue = [
  "id": "fast-mode", "name": "Fast mode", "description": "Faster responses", "category": "model_config",
  "type": "boolean", "value": true,
]

private func codexServiceTier(value: String = "default", idleOnly: Bool? = nil) -> JSONValue {
  var json: JSONObject = [
    "id": "service-tier", "name": "Speed", "description": "Processing speed tier for the session",
    "category": "model_config", "type": "select", "value": .string(value),
    "choices": [
      ["value": "default", "name": "Standard", "description": "Standard speed and usage"],
      ["value": "priority", "name": "Fast", "description": "1.5x speed, more usage"],
      ["value": "ultrafast", "name": "Ultrafast", "description": "Fastest available responses, highest usage"],
    ],
  ]
  if let idleOnly { json["idleOnly"] = .bool(idleOnly) }
  return .object(json)
}

private func claude(model: String, fast: Bool) -> JSONValue {
  let head: [JSONValue] = [
    select("mode", "mode", "default", ["default", "plan"]),
    select("model", "model", model, ["default", "sonnet", "haiku"]),
    select("effort", "thought_level", "high", ["low", "high"]),
  ]
  return .array(head + (fast ? [claudeFast] : []) + [ultracode])
}

private func codex(model: String, fast: Bool) -> JSONValue {
  let head: [JSONValue] = [
    select("mode", "mode", "auto", ["read-only", "auto"]),
    select("collaboration-mode", "other", "default", ["default", "plan"]),
    select("model", "model", model, ["gpt-5.5", "gpt-5.5-mini"]),
    select("effort", "thought_level", "medium", ["low", "medium"]),
  ]
  return .array(head + (fast ? [codexFast] : []))
}

private func codexMultiTier(model: String, tier: String = "default", idleOnly: Bool? = nil) -> JSONValue {
  .array([
    select("mode", "mode", "auto", ["read-only", "auto"]),
    select("collaboration-mode", "other", "default", ["default", "plan"]),
    select("model", "model", model, ["gpt-6.3-ultra", "gpt-5.5-mini"]),
    select("effort", "thought_level", "medium", ["low", "medium"]),
    codexServiceTier(value: tier, idleOnly: idleOnly),
  ])
}

private func options(_ json: JSONValue) throws -> [ConfigOption] { try json.decode() }

private func summary(_ id: String, agentId: String = "claude-code", prepared: JSONValue? = nil) throws
  -> SessionSummary
{
  var json: JSONObject = [
    "id": .string(id), "agentId": .string(agentId), "projectPath": "/tmp/project", "scratch": false, "title": nil,
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1, "parentId": nil,
    "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil,
    "archivedAt": nil,
  ]
  if let prepared { json["prepared"] = prepared }
  return try JSONValue.object(json).decode()
}

private func prepared(_ config: JSONValue, openedAt: Double = 10) -> JSONValue {
  ["config": config, "notices": [], "openedAt": .double(openedAt)]
}

private final class RecordingChannel: HostChannel {
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct ModelSwitches {
  @Test func claudeCodeListsFastOnlyForAModelThatHasIt() throws {
    let with = try options(claude(model: "default", fast: true)).switches
    #expect(with.map(\.id) == ["fast", "__ultracode"])
    #expect(with.map(\.isFast) == [true, false])
    #expect(try options(claude(model: "haiku", fast: false)).switches.map(\.id) == ["__ultracode"])
  }

  @Test func codexListsItsFastSwitchUnderItsOwnId() throws {
    let with = try options(codex(model: "gpt-5.5", fast: true)).switches
    #expect(with.map(\.id) == ["fast-mode"])
    #expect(with[0].isFast)
    #expect(try options(codex(model: "gpt-5.5-mini", fast: false)).switches.isEmpty)
  }

  @Test func listsASwitchAnAgentFilesUnderNoCategory() throws {
    let config: JSONValue = [
      select("model", "model", "a", ["a", "b"]),
      ["id": "speed_fast", "name": "Priority", "category": "other", "type": "boolean", "value": false],
      ["id": "web", "name": "Web search", "category": "other", "type": "boolean", "value": true],
    ]
    let switches = try options(config).switches
    #expect(switches.map(\.id) == ["speed_fast", "web"])
    #expect(switches.map(\.isFast) == [true, false])
  }

  @Test func separatesModelConfigSelectsFromBooleanSwitches() throws {
    let multi = try options(codexMultiTier(model: "gpt-6.3-ultra", tier: "priority", idleOnly: true))
    #expect(multi.switches.isEmpty)
    #expect(multi.modelConfigSelects.map(\.id) == ["service-tier"])
    let speed = try #require(multi.modelConfigSelects.first)
    #expect(speed.isSelect)
    #expect(speed.isModelConfigSelect)
    #expect(speed.isSpeedSelect)
    #expect(speed.idleOnly == true)
    #expect(speed.activeChoice?.name == "Fast")
    #expect(speed.activeChoice?.description == "1.5x speed, more usage")

    // Legacy boolean fast-mode stays a switch and never duplicates into modelConfigSelects.
    let legacy = try options(codex(model: "gpt-5.5", fast: true))
    #expect(legacy.switches.map(\.id) == ["fast-mode"])
    #expect(legacy.modelConfigSelects.isEmpty)
  }

  @Test func resolvesActiveSpeedForStandardFastUltrafastAndLegacyBoolean() throws {
    let standard = try options(codexMultiTier(model: "gpt-6.3-ultra", tier: "default"))
    #expect(standard.activeSpeed == nil)

    let fast = try options(codexMultiTier(model: "gpt-6.3-ultra", tier: "priority"))
    #expect(fast.activeSpeed == ActiveSpeed(tier: .fast, label: "Fast", isSelect: true))
    #expect(fast.activeSpeed?.isUltrafast == false)

    let ultrafast = try options(codexMultiTier(model: "gpt-6.3-ultra", tier: "ultrafast"))
    #expect(ultrafast.activeSpeed == ActiveSpeed(tier: .ultrafast, label: "Ultrafast", isSelect: true))
    #expect(ultrafast.activeSpeed?.isUltrafast == true)

    // Alias matching across localized host labels and underscore/hyphen tier values.
    let localized: JSONValue = [
      [
        "id": "service-tier", "name": "速度", "category": "model_config", "type": "select", "value": "ultra_fast",
        "choices": [
          ["value": "standard", "name": "标准"],
          ["value": "fast", "name": "快速"],
          ["value": "ultra_fast", "name": "极速"],
        ],
      ]
    ]
    let zhOptions = try options(localized)
    #expect(zhOptions.activeSpeed == ActiveSpeed(tier: .ultrafast, label: "极速", isSelect: true))
    #expect(zhOptions.showing(picks: ["service-tier": .string("standard")], levels: [:]).activeSpeed == nil)
    #expect(
      zhOptions.showing(picks: ["service-tier": .string("fast")], levels: [:]).activeSpeed
        == ActiveSpeed(tier: .fast, label: "快速", isSelect: true))

    // Legacy boolean fast switches still report an active non-select speed when enabled.
    let codexLegacyOn = try options(codex(model: "gpt-5.5", fast: true))
    #expect(codexLegacyOn.activeSpeed == ActiveSpeed(tier: .fast, label: "Fast mode", isSelect: false))
    let claudeLegacyOff = try options(claude(model: "default", fast: true))
    #expect(claudeLegacyOff.activeSpeed == nil)
    #expect(
      claudeLegacyOff.showing(picks: ["fast": .bool(true)], levels: [:]).activeSpeed
        == ActiveSpeed(tier: .fast, label: "Fast mode", isSelect: false))

    // Non-speed model_config selects appear in modelConfigSelects without triggering speed badges.
    let nonSpeed: JSONValue = [
      select("model", "model", "gpt-6.3-ultra", ["gpt-6.3-ultra"]),
      select("reasoning-summary", "model_config", "detailed", ["auto", "detailed"]),
    ]
    let parsedNonSpeed = try options(nonSpeed)
    #expect(parsedNonSpeed.modelConfigSelects.map(\.id) == ["reasoning-summary"])
    #expect(parsedNonSpeed.activeSpeed == nil)
  }
}

@Suite struct StartOptions {
  private func agent(
    _ config: JSONValue, remembered: JSONValue = [:], levels: JSONValue = [:], startMode: String? = nil
  ) throws -> AgentOptions {
    var json: JSONObject = [
      "agentId": "claude-code", "config": config, "levels": levels, "remembered": remembered, "observedAt": 1,
    ]
    if let startMode { json["startMode"] = .string(startMode) }
    return try JSONValue.object(json).decode()
  }

  @Test func startsInTheStartModeTheHostSettingsName() throws {
    let entry = try agent(claude(model: "default", fast: false), startMode: "plan")
    #expect(entry.startConfig(picks: [:]).first { $0.id == "mode" }?.value == .string("plan"))
    // Only a pick of the mode overrides it.
    let picked = entry.startConfig(picks: ["mode": .string("default")])
    #expect(picked.first { $0.id == "mode" }?.value == .string("default"))
  }

  @Test func passesOverAStartModeTheModeOptionDoesNotTake() throws {
    let entry = try agent(claude(model: "default", fast: false), startMode: "auto")
    #expect(entry.startConfig(picks: [:]).first { $0.id == "mode" }?.value == .string("default"))
  }

  @Test func startsFromTheDefaultsThenWhatWasRememberedThenThePicks() throws {
    let entry = try agent(
      claude(model: "default", fast: true), remembered: ["model": "sonnet", "fast": true, "mode": "plan"])
    let shown = entry.startConfig(picks: ["effort": .string("low")])
    #expect(shown.first { $0.id == "model" }?.value == .string("sonnet"))
    #expect(shown.first { $0.id == "fast" }?.value == .bool(true))
    #expect(shown.first { $0.id == "effort" }?.value == .string("low"))
    // A mode never carries over.
    #expect(shown.first { $0.id == "mode" }?.value == .string("default"))
  }

  @Test func showsTheLevelsThePickedModelOfferedWhenLastSeen() throws {
    let entry = try agent(
      claude(model: "default", fast: true),
      levels: ["haiku": select("effort", "thought_level", "low", ["low", "medium"])])
    let effort = entry.startConfig(picks: ["model": .string("haiku")]).first { $0.id == "effort" }
    #expect(effort?.choices?.map(\.value) == ["low", "medium"])
    #expect(effort?.value == .string("low"))
  }

  @Test func aPreparedSessionShowsItsOwnListWithThePicksItHasNotAnswered() throws {
    let config = try options(claude(model: "haiku", fast: false))
    let shown = config.showing(picks: ["model": .string("default"), "fast": .bool(true)], levels: [:])
    #expect(shown.first { $0.id == "model" }?.value == .string("default"))
    // No switch is made up for a model before the agent lists it.
    #expect(shown.switches.map(\.id) == ["__ultracode"])
  }

  @Test func startValuesCarryASwitchPickedOutsideTheModelCategories() throws {
    let config = try options(claude(model: "default", fast: true))
    let plain = config.startValues(picks: [:])
    #expect(plain["__ultracode"] == nil)
    #expect(plain["fast"] == .bool(false))
    #expect(config.startValues(picks: ["__ultracode": .bool(true)])["__ultracode"] == .bool(true))
  }

  @Test func carriesRememberedAndPickedServiceTierThroughStartConfigShowingAndStartValues() throws {
    let entry = try agent(
      codexMultiTier(model: "gpt-6.3-ultra", tier: "default"),
      remembered: ["service-tier": "ultrafast"])

    let rememberedShown = entry.startConfig(picks: [:])
    #expect(rememberedShown.first { $0.id == "service-tier" }?.value == .string("ultrafast"))
    #expect(rememberedShown.activeSpeed == ActiveSpeed(tier: .ultrafast, label: "Ultrafast", isSelect: true))
    #expect(rememberedShown.startValues(picks: [:])["service-tier"] == .string("ultrafast"))

    // Picking Standard or Fast overrides the remembered tier cleanly.
    let pickedStandard = entry.startConfig(picks: ["service-tier": .string("default")])
    #expect(pickedStandard.first { $0.id == "service-tier" }?.value == .string("default"))
    #expect(pickedStandard.activeSpeed == nil)
    #expect(
      rememberedShown.startValues(picks: ["service-tier": .string("default")])["service-tier"] == .string("default"))

    let pickedFast = rememberedShown.showing(picks: ["service-tier": .string("priority")], levels: [:])
    #expect(pickedFast.first { $0.id == "service-tier" }?.value == .string("priority"))
    #expect(pickedFast.activeSpeed == ActiveSpeed(tier: .fast, label: "Fast", isSelect: true))

    // Invalid choice or wrong value type is ignored.
    let invalid = rememberedShown.showing(picks: ["service-tier": .string("unknown")], levels: [:])
    #expect(invalid.first { $0.id == "service-tier" }?.value == .string("ultrafast"))
    let wrongType = rememberedShown.showing(picks: ["service-tier": .bool(true)], levels: [:])
    #expect(wrongType.first { $0.id == "service-tier" }?.value == .string("ultrafast"))
  }
}

@Suite struct PreparedSessions {
  @Test func aPreparedSessionStaysOffTheListAndFollowsItsAgentsOptions() throws {
    var cache = HostCache()
    cache.load(sessions: [try summary("s1")], projects: [], agents: [], agentOptions: [])
    cache.apply(.sessionSummary(try summary("p1", prepared: prepared(claude(model: "haiku", fast: false)))))
    #expect(cache.summaries.keys.sorted() == ["s1"])
    #expect(cache.prepared?.id == "p1")
    #expect(cache.prepared?.prepared?.config.switches.map(\.id) == ["__ultracode"])

    // The model changed to one with Fast mode: the host sends the session's new list.
    cache.apply(.sessionSummary(try summary("p1", prepared: prepared(claude(model: "default", fast: true)))))
    #expect(cache.prepared?.prepared?.config.switches.map(\.id) == ["fast", "__ultracode"])
  }

  @Test func aReplacementTakesOverAndAnOlderOneDoesNot() throws {
    var cache = HostCache()
    cache.apply(.sessionSummary(try summary("p1", prepared: prepared(codex(model: "gpt-5.5", fast: true)))))
    cache.apply(
      .sessionSummary(try summary("p0", prepared: prepared(codex(model: "gpt-5.5", fast: true), openedAt: 5))))
    #expect(cache.prepared?.id == "p1")
    cache.apply(
      .sessionSummary(try summary("p2", prepared: prepared(codex(model: "gpt-5.5", fast: true), openedAt: 20))))
    #expect(cache.prepared?.id == "p2")
    // The one it replaced going does not take it along.
    cache.apply(.sessionRemoved(sessionId: "p1"))
    #expect(cache.prepared?.id == "p2")
  }

  @Test func theFirstMessageMakesItASessionAndRemovalForgetsIt() throws {
    var cache = HostCache()
    cache.apply(.sessionSummary(try summary("p1", prepared: prepared(claude(model: "default", fast: true)))))
    cache.apply(.sessionSummary(try summary("p1")))
    #expect(cache.prepared == nil)
    #expect(cache.summaries["p1"] != nil)

    cache.apply(.sessionSummary(try summary("p2", prepared: prepared(claude(model: "default", fast: true)))))
    cache.apply(.sessionRemoved(sessionId: "p2"))
    #expect(cache.prepared == nil)

    cache.apply(.sessionSummary(try summary("p3", prepared: prepared(claude(model: "default", fast: true)))))
    cache.load(sessions: [], projects: [], agents: [], agentOptions: [])
    #expect(cache.prepared == nil)
  }

  @Test func anAgentsOptionsFollowTheHostsEvent() throws {
    var cache = HostCache()
    let event: JSONValue = [
      "type": "agent.options",
      "options": [
        "agentId": "codex", "config": codex(model: "gpt-5.5", fast: true), "levels": [:], "remembered": [:],
        "observedAt": 2,
      ],
    ]
    cache.apply(try HostEvent(json: event))
    #expect(cache.agentOptions.map(\.agentId) == ["codex"])
    #expect(cache.agentOptions[0].config.switches.map(\.id) == ["fast-mode"])

    let multiTierEvent: JSONValue = [
      "type": "agent.options",
      "options": [
        "agentId": "codex", "config": codexMultiTier(model: "gpt-6.3-ultra", tier: "ultrafast"), "levels": [:],
        "remembered": ["service-tier": "ultrafast"], "observedAt": 3,
      ],
    ]
    cache.apply(try HostEvent(json: multiTierEvent))
    #expect(cache.agentOptions[0].config.modelConfigSelects.map(\.id) == ["service-tier"])
    #expect(
      cache.agentOptions[0].config.activeSpeed == ActiveSpeed(tier: .ultrafast, label: "Ultrafast", isSelect: true))
  }

  @Test func setConfigOptionSendsServiceTierStringAndBooleanFastValues() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.setConfigOption("s1", optionId: "service-tier", value: .string("ultrafast"))
    try await client.setConfigOption("s1", optionId: "service-tier", value: .string("default"))
    try await client.setConfigOption("s1", optionId: "fast-mode", value: .bool(true))

    #expect(channel.requests.count == 3)
    #expect(channel.requests[0].method == "sessions.setConfigOption")
    #expect(channel.requests[0].params == ["sessionId": "s1", "optionId": "service-tier", "value": "ultrafast"])
    #expect(channel.requests[1].params == ["sessionId": "s1", "optionId": "service-tier", "value": "default"])
    #expect(channel.requests[2].params == ["sessionId": "s1", "optionId": "fast-mode", "value": true])
  }

  @Test func asksTheHostAsItValidatesTheRequests() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    _ = try? await client.prepareSession(
      agentId: "claude-code", projectPath: nil, options: ["model": .string("haiku")])
    try await client.discardSession("p1")
    _ = try? await client.createSession(
      agentId: "claude-code", projectPath: "/tmp/project", options: [:], prompt: [.text("Hi")], preparedId: "p1")
    _ = try? await client.createSession(agentId: "claude-code", projectPath: "/tmp/project", prompt: nil)
    let prepare = channel.requests[0]
    #expect(prepare.method == "sessions.prepare")
    #expect(prepare.params["projectPath"] == .null)
    #expect(prepare.params["options"] == ["model": "haiku"])
    #expect(channel.requests[1].method == "sessions.discard")
    #expect(channel.requests[1].params == ["sessionId": "p1"])
    #expect(channel.requests[2].params["preparedId"] == "p1")
    #expect(channel.requests[3].params["preparedId"] == nil)
  }
}

// The host lists its whole catalog (`src/agent-host/agents.ts`): the owner's agents, and with
// `registered` false the harnesses that are no agent there, also when their program is found.
private func status(_ id: String, _ more: String = "") throws -> AgentStatus {
  let json = #"{"id":"\#(id)","name":"\#(id)","state":"available","limits":[]\#(more)}"#
  return try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
}

@Test func theAgentMenuListsOnlyTheComputersOwnAgents() throws {
  let package = #","package":{"name":"p","version":"1","installed":true}"#
  let agents = [
    try status("claude-code", package + #","registered":true"#),
    // A harness found on the computer that its owner never added as an agent.
    try status("gemini", package + #","registered":false"#),
    try status("opencode", #","registered":false"#),
    try status("codex", #","registered":true,"disabled":true"#),
    try status("pi", #","registered":true,"hidden":true"#),
    // A host from before it reported registration lists only agents.
    try status("old"),
  ]
  #expect(agents.menuAgents.map(\.id) == ["claude-code", "old"])
}

@Test func pagesListTheAgentsTheOwnerAddedAndDidNotTurnOff() throws {
  let agents = [
    try status("claude-code", #","registered":true"#),
    try status("claude-code~personal", #","registered":true,"disabled":true"#),
    try status("gemini", #","registered":false"#),
    // Hidden from the agent menu only; its plan still shows.
    try status("pi", #","registered":true,"hidden":true"#),
    try status("old"),
  ]
  #expect(agents.listedAgents.map(\.id) == ["claude-code", "pi", "old"])
}

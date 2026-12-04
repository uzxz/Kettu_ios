import Foundation
import Testing

@testable import KettuKit

// A host's projects, their worktrees and importing sessions, in the shapes the host's
// `src/agent-host/validate.ts` checks and `src/shared/git.ts` and `agent-host.ts` write.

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

private let summary: JSONValue = [
  "id": "s1", "agentId": "fake-agent", "projectPath": "/p", "title": nil, "status": "idle",
  "createdAt": 1, "updatedAt": 1,
]

@Suite struct ProjectRequests {
  @Test func startsASessionInANewWorktreeWithOrWithoutABranchName() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    _ = try? await client.createSession(
      agentId: "fake-agent", projectPath: "/p", prompt: [.text("Hi")],
      worktree: NewWorktree(base: "main", branch: "kettu/weekly-summary"))
    _ = try? await client.createSession(
      agentId: "fake-agent", projectPath: "/p", prompt: nil, worktree: NewWorktree(base: "origin/dev", branch: nil))
    _ = try? await client.createSession(agentId: "fake-agent", projectPath: "/p", prompt: nil)
    let params = channel.requests.map(\.params)
    #expect(params[0]["worktree"] == ["base": "main", "branch": "kettu/weekly-summary"])
    #expect(params[1]["worktree"] == ["base": "origin/dev"])
    #expect(params[2]["worktree"] == nil)
  }

  @Test func namesTheBranchInTheTemplatesFrame() {
    #expect(BranchName.named(slug: "weekly-summary", template: "kettu/{slug}") == "kettu/weekly-summary")
    #expect(BranchName.named(slug: "x", template: "{type}/{issue}-{slug}") == "feat/x")
    #expect(BranchName.named(slug: "x", template: "") == "kettu/x")
    #expect(BranchName.named(slug: "release", template: "fixed") == "release")
    #expect(BranchName.named(slug: nil, template: "kettu/{slug}") == nil)
    #expect(BranchName.frame("kettu/{slug}-wip") == ("kettu/", "-wip"))
    #expect(BranchName.isValid("kettu/weekly-summary"))
    for bad in ["kettu/a b", "-x", "a..b", "a/", "a.lock", "HEAD", "a~1", String(repeating: "a", count: 101)] {
      #expect(!BranchName.isValid(bad), "\(bad)")
    }
  }

  @Test func readsTheBranchesWithAnUnbornOneAndRemotes() async throws {
    let list: JSONValue = [
      "branches": [
        ["name": "main", "oid": "d834a4d0", "committedAt": 1_763_000_000_000, "current": true, "worktree": nil],
        ["name": "empty", "oid": nil, "committedAt": nil, "current": false, "worktree": "/p-worktrees/empty"],
      ],
      "remoteBranches": [["name": "origin/main", "oid": "d834a4d0", "committedAt": 1_763_000_000_000]],
      "remotes": [["name": "origin", "url": "git@github.com:o/r.git", "github": ["owner": "o", "repo": "r"]]],
    ]
    let channel = RecordingChannel(["git.branches": list])
    let read = try await HostClient(channel: channel).gitBranches("/p")
    #expect(read.branches.map(\.name) == ["main", "empty"])
    #expect(read.branches[1].oid == nil && read.branches[1].worktree == "/p-worktrees/empty")
    #expect(read.remoteBranches.first?.name == "origin/main")
    #expect(read.remotes.first?.github?.repo == "r")
    #expect(channel.requests.first?.params == ["projectPath": "/p"])
  }

  @Test func readsAndWritesWorktreeSettingsWithNoSetupAsNull() async throws {
    let settings: JSONValue = ["branchTemplate": "kettu/{slug}", "copy": [".env"], "setup": nil, "waitForSetup": true]
    let channel = RecordingChannel(["projects.worktreeSettings": settings])
    let client = HostClient(channel: channel)
    var read = try await client.worktreeSettings("/p")
    #expect(read.setup == nil && read.copy == [".env"] && read.waitForSetup)
    try await client.setWorktreeSettings("/p", read)
    read.setup = "pnpm install"
    try await client.setWorktreeSettings("/p", read)
    #expect(channel.requests[0].params == ["path": "/p"])
    #expect(channel.requests[1].params == ["path": "/p", "settings": settings])
    #expect(channel.requests[2].params["settings"]?["setup"] == "pnpm install")
  }

  @Test func addsAndRemovesProjectsByPath() async throws {
    let project: JSONValue = ["path": "/Users/a/habits-api", "name": "habits-api", "missing": false, "lastOpenedAt": 5]
    let channel = RecordingChannel(["projects.add": project])
    let client = HostClient(channel: channel)
    let added = try await client.addProject("/Users/a/habits-api")
    try await client.removeProject("/Users/a/habits-api")
    #expect(added.name == "habits-api")
    #expect(channel.requests.map(\.method) == ["projects.add", "projects.remove"])
    #expect(channel.requests.map(\.params) == [["path": "/Users/a/habits-api"], ["path": "/Users/a/habits-api"]])
  }

  @Test func updatesProjectIconsAndOmitsUnchangedFields() async throws {
    let updated: JSONValue = [
      "path": "/Users/a/habits-api",
      "name": "habits-api",
      "icon": ["kind": "icon", "value": "rocket", "color": "blue"],
      "missing": false,
      "lastOpenedAt": 5,
    ]
    let channel = RecordingChannel(["projects.update": updated])
    let client = HostClient(channel: channel)

    let saved = try await client.updateProject(
      "/Users/a/habits-api",
      icon: .set(.icon(.rocket, color: .blue)))
    #expect(saved.icon == .icon(.rocket, color: .blue))

    _ = try await client.updateProject("/Users/a/habits-api", icon: .set(.icon(.terminal, color: nil)))
    _ = try await client.updateProject("/Users/a/habits-api", icon: .set(.emoji("🦊")))
    _ = try await client.updateProject("/Users/a/habits-api", icon: .set(nil))
    _ = try await client.updateProject("/Users/a/habits-api", name: .set("API"))

    #expect(channel.requests.map(\.method) == Array(repeating: "projects.update", count: 5))
    #expect(
      channel.requests.map(\.params) == [
        ["path": "/Users/a/habits-api", "icon": ["kind": "icon", "value": "rocket", "color": "blue"]],
        ["path": "/Users/a/habits-api", "icon": ["kind": "icon", "value": "terminal"]],
        ["path": "/Users/a/habits-api", "icon": ["kind": "emoji", "value": "🦊"]],
        ["path": "/Users/a/habits-api", "icon": nil],
        ["path": "/Users/a/habits-api", "name": "API"],
      ])
  }

  @Test func listsAFoldersEntriesWithItsRepositories() throws {
    let json: JSONValue = [
      "folder": "/Users/a/Developer",
      "entries": [
        ["name": "habits-api", "kind": "folder", "executable": false, "repo": true],
        ["name": "notes", "kind": "folder", "executable": false],
      ],
      "exact": ["kind": "folder", "executable": false],
    ]
    let completion: PathCompletion = try json.decode()
    #expect(completion.entries.map(\.repo) == [true, nil])
  }

  @Test func pagesAnAgentsSessionsAndImportsOne() async throws {
    let page: JSONValue = [
      "sessions": [
        [
          "acpSessionId": "a1", "title": "Fix the flaky test", "updatedAt": "2026-11-15T09:12:00.000Z",
          "imported": false,
        ],
        ["acpSessionId": "a2", "title": nil, "updatedAt": nil, "imported": true],
      ],
      "nextCursor": "c2",
    ]
    let channel = RecordingChannel(["agents.listSessions": page, "sessions.import": summary])
    let client = HostClient(channel: channel)
    let first = try await client.importableSessions(agentId: "claude-code", projectPath: "/p")
    _ = try await client.importableSessions(agentId: "claude-code", projectPath: "/p", cursor: "c2")
    _ = try? await client.importSession(agentId: "claude-code", projectPath: "/p", acpSessionId: "a1")
    #expect(first.nextCursor == "c2" && first.sessions[1].imported && first.sessions[1].title == nil)
    #expect(first.sessions[0].updatedTime == 1_794_733_920_000)
    #expect(
      channel.requests.map(\.params) == [
        ["agentId": "claude-code", "projectPath": "/p"],
        ["agentId": "claude-code", "projectPath": "/p", "cursor": "c2"],
        ["agentId": "claude-code", "projectPath": "/p", "acpSessionId": "a1"],
      ])
  }

  @Test func addsTheDefaultAgentsOfTheProgramsFound() async throws {
    let channel = RecordingChannel(["agents.detectedPrograms": ["codex", "pi"]])
    let client = HostClient(channel: channel)
    #expect(try await client.detectedPrograms() == ["codex", "pi"])
    #expect(
      HostSettingsPatch().addAgents(["codex", "pi"]).json == [
        "agents": ["codex": ["enabled": true], "pi": ["enabled": true]]
      ])
  }

  @Test func readsWhetherAPackageIsTheAgentsSDK() throws {
    let decode = { (json: String) in try JSONDecoder().decode(AgentStatus.Package.self, from: Data(json.utf8)) }
    #expect(try decode(#"{"name":"sdk","version":"1","installed":false,"isSdk":true}"#).isSdk == true)
    #expect(try decode(#"{"name":"adapter","version":"1","installed":false}"#).isSdk == nil)
  }
}

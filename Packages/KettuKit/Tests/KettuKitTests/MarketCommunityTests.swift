import Foundation
import Testing

@testable import KettuKit

// The Kettu Marketplace's and Published's requests as the agent host validates them, and their
// answers as `src/shared/market-community.ts` and `market-publish.ts` shape them.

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

private let item: JSONValue = [
  "id": "abcdefgh23", "handle": "lena", "slug": "standup-digest", "name": "Standup digest", "kind": "skill",
  "description": "Turns yesterday's commits into a note", "visibility": "public", "version": "1.4.0", "installs": 212,
  "updatedAt": "2026-11-12T08:00:00.000Z",
]

private let listing: JSONValue = [
  "id": "abcdefgh23", "handle": "noor", "slug": "obsidian", "name": "Obsidian notes", "kind": "mcp-server",
  "description": "Search a vault", "about": "Runs next to the vault.", "visibility": "public", "version": "1.1.0",
  "versions": ["1.0.0", "1.1.0"], "adds": [["label": "servers", "items": ["obsidian"]]], "installs": 9,
  "updatedAt": "2026-11-10T08:00:00.000Z", "mine": false,
]

private let mine: JSONValue = [
  "id": "rrrrrrrrr2", "handle": "amigo", "slug": "release-notes", "name": "Release notes", "kind": "skill",
  "description": "Drafts release notes", "visibility": "public", "current": "1.2.0",
  "versions": [
    [
      "version": "1.2.0", "notes": "Groups notes by area", "status": "live", "bytes": 11000, "files": 3,
      "checks": [["check": "skill", "target": "SKILL.md", "result": "passed"]], "agent": "claude-code",
      "session": "Weekly report as JSON", "publishedAt": "2026-11-13T09:00:00.000Z",
    ],
    [
      "version": "1.0.0", "notes": "", "status": "withdrawn", "bytes": 9000, "files": 2, "checks": [],
      "publishedAt": "2026-10-28T09:00:00.000Z",
    ],
  ],
  "installs": ["total": 38, "week": 6, "days": [0, 1, 2]], "takenDown": nil,
  "createdAt": "2026-10-28T09:00:00.000Z", "updatedAt": "2026-11-13T09:00:00.000Z",
]

private let ask: JSONValue = [
  "action": "publish",
  "item": ["name": "Release notes", "slug": "release-notes", "kind": "skill", "harness": nil, "description": "d"],
  "listingId": "rrrrrrrrr2", "version": "1.3.0", "previous": "1.2.0", "installs": 38, "visibility": "public",
  "notes": "Adds a weekly template.", "adds": [["label": "skills", "items": ["release-notes"]]], "runs": [],
  "manifest": "SKILL.md", "folder": "~/skills/release-notes", "files": [["path": "SKILL.md", "size": 900]],
  "bytes": 900, "changes": [["path": "SKILL.md", "status": "changed", "added": 12, "removed": 3]], "publisher": nil,
]

private func j(_ value: JSONValue) -> JSONValue { value }

@Suite struct MarketCommunityDecoding {
  @Test func readsTheDirectoryAndAListingsStates() throws {
    let page: CommunityDirectory = try j([
      "signedIn": true, "items": [item], "next": "Y3Vyc29y", "yours": [], "error": nil,
    ]).decode()
    #expect(page.signedIn && page.next == "Y3Vyc29y")
    #expect(page.items.first?.installs == 212 && page.items.first?.harness == nil)
    let out: CommunityDirectory = try j([
      "signedIn": false, "items": [], "next": nil, "yours": [], "error": nil,
    ]).decode()
    #expect(!out.signedIn && out.next == nil)

    let bundle: CommunityListing = try j([
      "state": "listed", "listing": listing, "server": nil,
      "bundle": ["from": "upload", "path": "obsidian.mcpb", "size": 4_200_000, "sha256": "ab"],
    ]).decode()
    guard case .listed(let read, let server, let ref) = bundle else { Issue.record("not listed"); return }
    #expect(read.kind == "mcp-server" && read.adds?.first?.items == ["obsidian"] && !read.mine)
    #expect(server == nil && ref == .upload(size: 4_200_000))
    let url: CommunityListing = try j([
      "state": "listed", "listing": listing, "server": nil,
      "bundle": ["from": "url", "url": "https://example.com/o.mcpb", "sha256": "ab"],
    ]).decode()
    if case .listed(_, _, let ref) = url { #expect(ref == .url("https://example.com/o.mcpb")) }
    #expect(try j(["state": "taken-down"]).decode(as: CommunityListing.self) == .takenDown)
    #expect(try j(["state": "gone"]).decode(as: CommunityListing.self) == .gone)
  }

  @Test func readsWhereInstalledItemsStandAndWhatTheyUpdateTo() throws {
    let installed: CommunityInstalled = try j([
      "plugins": [],
      "standings": [
        "a": ["state": "listed", "current": "1.5.0", "versions": ["1.4.0", "1.5.0"]],
        "b": ["state": "unlisted", "current": "1.2.0", "versions": ["1.2.0"]],
        "c": ["state": "taken-down"], "d": ["state": "unknown", "error": "offline"],
      ],
    ]).decode()
    #expect(installed.standings["a"]?.update(from: "1.4.0") == "1.5.0")
    #expect(installed.standings["a"]?.update(from: "1.5.0") == nil)
    // A withdrawn version moves to the current one, even a lower one.
    #expect(installed.standings["b"]?.update(from: "1.3.0") == "1.2.0")
    #expect(installed.standings["b"]?.update(from: "1.2.0") == nil)
    #expect(installed.standings["c"] == .takenDown && installed.standings["c"]?.update(from: "1.0.0") == nil)
    #expect(installed.standings["d"] == .unknown("offline"))
  }

  @Test func ordersVersionsAsTheHostDoes() {
    #expect(MarketVersion.compare("1.10.0", "1.9.0") > 0)
    #expect(MarketVersion.compare("1.0.0-beta.2", "1.0.0") < 0)
    #expect(MarketVersion.compare("1.0.0-beta.10", "1.0.0-beta.2") > 0)
    #expect(MarketVersion.compare("2.0.0", "2.0.0") == 0)
  }

  @Test func namesTheListingOfAKeptItem() {
    #expect(CommunityIds.kept("abcdefgh23") == "kettu:abcdefgh23")
    #expect(CommunityIds.listing(of: "kettu:abcdefgh23") == "abcdefgh23")
    #expect(CommunityIds.listing(of: "kettu:ABC") == nil)
    #expect(CommunityIds.listing(of: "anthropics/skills:pdf") == nil)
  }

  @Test func readsABundlesPlanAndSplitsItsValues() throws {
    let plan: BundlePlan = try j([
      "token": "t1", "name": "Obsidian notes", "version": "1.1.0", "type": "node", "runs": "node server/index.js",
      "inputs": [
        [
          "key": "vault", "title": "Vault folder", "type": "directory", "secret": false, "required": true,
          "multiple": false, "env": nil, "args": true,
        ],
        [
          "key": "max", "title": "Max results", "type": "number", "secret": false, "required": false,
          "multiple": false, "default": "20", "min": 1, "max": 100, "env": nil, "args": true,
        ],
        [
          "key": "token", "title": "Sync token", "type": "string", "secret": true, "required": false,
          "multiple": false, "env": "SYNC_TOKEN", "args": false,
        ],
      ],
      "blocked": nil, "previous": ["vault": "~/Notes"],
    ]).decode()
    #expect(plan.inputs.map(\.type) == ["directory", "number", "string"])
    #expect(plan.inputs[1].default == "20" && plan.inputs[1].max == 100)
    let split = plan.split(["vault": " ~/Notes ", "max": "20", "token": "s3cret"])
    #expect(split.args == ["vault": "~/Notes", "max": "20"])
    #expect(split.env == ["SYNC_TOKEN": "s3cret"])
    let blocked: BundlePlan = try j([
      "token": nil, "name": "n", "version": "1.0.0", "type": "python", "runs": "python main.py", "inputs": [],
      "blocked": "No Python 3 or uv", "previous": nil,
    ]).decode()
    #expect(blocked.token == nil && blocked.blocked == "No Python 3 or uv")
  }

  @Test func readsPublishedWithItsDraftsAndOrigins() throws {
    let published: MarketPublished = try j([
      "account": ["name": "Amigoer", "email": "a@example.com"],
      "mine": [
        "publisher": ["handle": "amigo", "since": "2026-10-01T00:00:00.000Z"], "listings": [mine],
        "storage": ["bytes": 1, "limit": 2],
      ],
      "error": nil,
      "drafts": [
        [
          "id": "d1", "path": "/Users/a/skills/habit", "listingId": "rrrrrrrrr2", "sessionId": nil,
          "sessionTitle": nil, "agentId": nil, "createdAt": 1_762_000_000_000, "error": "Not on npm",
          "problems": [["path": "server.json", "message": "habit-coach-mcp 0.4.0 isn't on npm"]],
          "manifest": [
            "slug": "habit-coach", "name": "Habit coach", "kind": "mcp-server", "description": "d", "version": "0.4.0",
          ],
        ]
      ],
      "origins": ["rrrrrrrrr2": ["path": "/Users/a/skills/release-notes", "sessions": ["1.2.0": "s1"]]],
    ]).decode()
    let listing = try #require(published.mine?.listings.first)
    #expect(listing.current == "1.2.0" && listing.installs.days == [0, 1, 2])
    #expect(listing.versions.map(\.live) == [true, false])
    #expect(listing.versions.first?.checks.first?.target == "SKILL.md")
    #expect(published.refused("rrrrrrrrr2")?.problems.first?.path == "server.json")
    #expect(published.origins["rrrrrrrrr2"]?.sessions["1.2.0"] == "s1")
    let out: MarketPublished = try j([
      "account": nil, "mine": nil, "error": nil, "drafts": [], "origins": [:],
    ]).decode()
    #expect(out.account == nil && out.mine == nil)
  }

  @Test func readsHeldAndRefusedVersionsAndTreatsAnUnknownStateAsNotLive() throws {
    func version(_ number: String, _ status: JSONValue?, refusal: JSONValue? = nil) -> JSONValue {
      var fields: JSONObject = [
        "version": .string(number), "notes": "", "bytes": 1, "files": 1, "checks": [],
        "publishedAt": "2026-11-20T09:00:00.000Z",
      ]
      if let status { fields["status"] = status }
      if let refusal { fields["refusal"] = refusal }
      return .object(fields)
    }
    var listing = mine.objectValue ?? [:]
    listing["versions"] = [
      version("1.1.0", "held"),
      version("1.2.0", "refused", refusal: ["reason": "It reads a secret.", "at": "2026-11-25"]),
      version("1.3.0", "refused", refusal: "no"),
      version("1.4.0", "archived"),
      version("1.5.0", nil),
      // Only a refused version carries a refusal.
      version("1.6.0", "live", refusal: ["reason": "x", "at": "y"]),
    ]
    let read: MineListing = try JSONValue.object(listing).decode()
    #expect(read.versions.map(\.status) == [.held, .refused, .refused, .unknown, .unknown, .live])
    #expect(read.versions.map(\.live) == [false, false, false, false, false, true])
    #expect(
      read.versions.map(\.refusal) == [nil, .init(reason: "It reads a secret.", at: "2026-11-25"), nil, nil, nil, nil])
  }

  @Test func listsTheVersionsThatNeedAReview() throws {
    func listing(_ versions: [(String, String)]) throws -> MineListing {
      var fields = mine.objectValue ?? [:]
      fields["versions"] = .array(
        versions.map { number, status in
          [
            "version": .string(number), "notes": "", "status": .string(status), "bytes": 1, "files": 1,
            "checks": [], "publishedAt": "2026-11-20T09:00:00.000Z",
          ]
        })
      return try JSONValue.object(fields).decode()
    }
    // A version not approved is left out once a later one is live or held.
    #expect(try listing([("1.2.0", "held"), ("1.1.0", "live")]).reviewVersions.map(\.version) == ["1.2.0"])
    #expect(try listing([("1.2.0", "refused"), ("1.1.0", "live")]).reviewVersions.map(\.version) == ["1.2.0"])
    #expect(try listing([("1.2.0", "live"), ("1.1.0", "refused")]).reviewVersions.isEmpty)
    #expect(try listing([("1.2.0", "held"), ("1.1.0", "refused")]).reviewVersions.map(\.version) == ["1.2.0"])
    #expect(try listing([("1.2.0", "unknown"), ("1.1.0", "withdrawn")]).reviewVersions.isEmpty)
  }

  @Test func readsTheVersionAPublishHolds() throws {
    var held = mine.objectValue ?? [:]
    held["held"] = "1.3.0"
    #expect(try JSONValue.object(held).decode(as: PublishResult.self).held == "1.3.0")
    #expect(try mine.decode(as: PublishResult.self).held == nil)
    held["held"] = 7
    let odd = try JSONValue.object(held).decode(as: PublishResult.self)
    #expect(odd.held == nil && odd.listing.id == "rrrrrrrrr2")
  }

  @Test func readsAFolderCheckAsTheSessionsCard() throws {
    let plan: PublishPlan = try j(["ask": ask, "problems": []]).decode()
    let entry = try #require(plan.ask)
    #expect(entry.isNewVersion && entry.version == "1.3.0" && entry.previous == "1.2.0")
    #expect(entry.changes?.first?.added == 12 && entry.suggestedPublisher == nil)
    let nothing: PublishPlan = try j([
      "ask": nil, "problems": [["message": "No SKILL.md, plugin or server.json"]],
    ]).decode()
    #expect(nothing.ask == nil && nothing.problems.count == 1)
  }

  @Test func readsKettusOwnListingsAndAWorkflowsSteps() throws {
    var flow = item.objectValue ?? [:]
    flow["kind"] = "workflow"
    flow["official"] = true
    flow["steps"] = ["Research", "Design", "Build"]
    flow["waits"] = ["Design"]
    let row: CommunityItem = try JSONValue.object(flow).decode()
    #expect(row.official == true && row.steps == ["Research", "Design", "Build"] && row.waits == ["Design"])
    // A host older than these fields leaves them out.
    let old: CommunityItem = try item.decode()
    #expect(old.official == nil && old.steps == nil && old.waits == nil)

    var page = listing.objectValue ?? [:]
    page["official"] = true
    let read: MarketListing = try JSONValue.object(page).decode()
    #expect(read.official == true)
    #expect(try listing.decode(as: MarketListing.self).official == nil)
    var own = mine.objectValue ?? [:]
    own["official"] = false
    #expect(try JSONValue.object(own).decode(as: MineListing.self).official == false)
  }

  @Test func readsACommunityWorkflowsOrigin() throws {
    let origin: WorkflowOrigin = try j([
      "kind": "community", "listingId": "wwwwwwwwww", "version": "1.0.0", "handle": "lena", "slug": "triage",
    ]).decode()
    #expect(origin == .community(listingId: "wwwwwwwwww", version: "1.0.0", handle: "lena", slug: "triage"))
    #expect(try j("community").decode(as: WorkflowSource.self) == .community)
  }
}

@Suite struct MarketCommunityRequests {
  @Test func sendsTheParamsTheHostValidates() async throws {
    let channel = RecordingChannel([
      "market.detectSignIn": ["oauth": ["flow": "device"]],
      "market.community": ["signedIn": true, "items": [], "next": nil, "yours": [], "error": nil],
      "market.bundleCommit": [
        "id": "kettu:abcdefgh23", "title": "Obsidian notes", "publisher": "noor", "official": false,
        "description": "", "version": "1.1.0", "spec": ["type": "stdio", "command": "node", "args": [], "env": []],
      ],
      "market.account": ["account": nil],
      "market.updateListing": mine,
      "market.checkFolder": ["ask": nil, "problems": []],
      "market.publishFolder": mine,
      "market.addSkill": [
        "id": "kettu:abcdefgh23", "name": "standup-digest", "description": "", "source": "kettu", "origin": "o",
        "version": "1.4.0", "agents": "all", "on": true,
      ],
    ])
    let client = HostClient(channel: channel)
    let flow = try await client.detectSignIn(
      url: "https://api.githubcopilot.com/mcp/", headers: [(name: "X-Team", value: "core")])
    #expect(flow == "device")
    _ = try await client.marketCommunity()
    _ = try await client.marketCommunity(query: "notes", kind: "skill", cursor: "Y3Vyc29y", refresh: true)
    _ = try await client.addSkill(.kettu(id: "abcdefgh23"))
    let server = try await client.bundleCommit(token: "t1", values: ["vault": "~/Notes"])
    #expect(server.id == "kettu:abcdefgh23")
    #expect(try await client.marketAccount() == nil)
    _ = try await client.updateListing("rrrrrrrrr2", change: ListingChange(about: "", visibility: .unlisted))
    _ = try await client.checkFolder("/Users/a/skills/release-notes", draftId: "d1")
    _ = try await client.publishFolder("/Users/a/skills/release-notes", visibility: .onlyMe, handle: "amigo")
    try await client.reportCommunity("abcdefgh23", message: "It doesn't work")
    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "market.detectSignIn", "market.community", "market.community", "market.addSkill", "market.bundleCommit",
        "market.account", "market.updateListing", "market.checkFolder", "market.publishFolder",
        "market.reportCommunity",
      ])
    #expect(
      asked[0].params == [
        "url": "https://api.githubcopilot.com/mcp/", "headers": [["name": "X-Team", "value": "core"]],
      ])
    #expect(asked[1].params == [:])
    #expect(asked[2].params == ["q": "notes", "kind": "skill", "cursor": "Y3Vyc29y", "refresh": true])
    #expect(asked[3].params == ["source": ["kind": "kettu", "id": "abcdefgh23"]])
    #expect(asked[4].params == ["token": "t1", "values": ["vault": "~/Notes"]])
    #expect(asked[6].params == ["id": "rrrrrrrrr2", "change": ["about": "", "visibility": "unlisted"]])
    #expect(asked[7].params == ["path": "/Users/a/skills/release-notes", "draftId": "d1"])
    #expect(
      asked[8].params == ["path": "/Users/a/skills/release-notes", "visibility": "private", "handle": "amigo"])
    #expect(asked[9].params == ["id": "abcdefgh23", "message": "It doesn't work"])
  }
}

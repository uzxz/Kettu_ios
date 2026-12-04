import Foundation
import Testing

@testable import KettuKit

// Where comments go and what the phone asks the host to store: source marks as the hosts'
// `src/shared/artifact-source.ts` writes them, the pins `anchors.ts` places, the sessions open
// comments are sent to, and the requests that restore a version, mark threads sent and change a
// published page's access.

private final class RecordingChannel: HostChannel {
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return method == "artifacts.restoreVersion" ? ["version": 8] : .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func thread(
  _ id: String, path: String = "index.html", offset: Int?, missing: Bool = false, resolved: Bool = false
) throws -> CommentThread {
  let json: JSONValue = [
    "id": .string(id),
    "anchor": [
      "version": 7, "path": .string(path), "page": nil, "offset": offset.map(JSONValue.int) ?? .null,
      "tag": "div", "text": "", "missing": .bool(missing),
    ],
    "comments": [["author": ["person": "owner", "session": nil], "createdAt": 1, "body": "Bigger"]],
    "resolvedAt": resolved ? 5 : nil, "sentAt": nil, "sentTo": nil,
  ]
  return try json.decode()
}

private func session(
  _ id: String, project: String = "/p", origin: String = "user", parent: String? = nil, archived: Bool = false,
  updatedAt: Double = 1
) throws -> SessionSummary {
  let json: JSONObject = [
    "id": .string(id), "agentId": "claude-code", "projectPath": .string(project), "scratch": false, "title": nil,
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": .double(updatedAt),
    "parentId": parent.map(JSONValue.string) ?? .null, "origin": .string(origin), "description": nil,
    "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil,
    "archivedAt": archived ? 3 : nil,
  ]
  return try JSONValue.object(json).decode()
}

@Suite struct ArtifactSourceMarks {
  /// Written by the hosts' `markSources` with the mark `mk`.
  private let served: [(String, String)] = [
    (
      #"<!doctype html><html><head><title>A <b> title</title></head><body><h1 class="x">Hi</h1></body></html>"#,
      #"<!doctype html><html data-kettu-src="mk:15"><head data-kettu-src="mk:21"><title data-kettu-src="mk:27">A <b> title</title></head><body data-kettu-src="mk:60"><h1 data-kettu-src="mk:66" class="x">Hi</h1></body></html>"#
    ),
    (
      #"<div data-a=1 data-b = "two words" hidden><img src=a.png><br/></div>"#,
      #"<div data-kettu-src="mk:0" data-a=1 data-b = "two words" hidden><img data-kettu-src="mk:42" src=a.png><br data-kettu-src="mk:57"/></div>"#
    ),
    (
      #"<p>a</p><!-- <span>not</span> --><span>yes</span>"#,
      #"<p data-kettu-src="mk:0">a</p><!-- <span>not</span> --><span data-kettu-src="mk:33">yes</span>"#
    ),
    (
      #"<script>if (a < b) { x = "<div>" }</script><style>p > a { }</style><main>ok</main>"#,
      #"<script data-kettu-src="mk:0">if (a < b) { x = "<div>" }</script><style data-kettu-src="mk:43">p > a { }</style><main data-kettu-src="mk:67">ok</main>"#
    ),
    (
      "<SECTION ID=Top>\u{DC}n\u{EF}c\u{F8}d\u{E9} \u{1F600} <em>x</em></SECTION>",
      "<SECTION data-kettu-src=\"mk:0\" ID=Top>\u{DC}n\u{EF}c\u{F8}d\u{E9} \u{1F600} <em data-kettu-src=\"mk:27\">x</em></SECTION>"
    ),
    (
      #"<textarea><b>raw</b></TEXTAREA ><i>after</i>"#,
      #"<textarea data-kettu-src="mk:0"><b>raw</b></TEXTAREA ><i data-kettu-src="mk:32">after</i>"#
    ),
    (
      #"<p>1 < 2 and <3</p><a href="x>y">link</a>"#,
      #"<p data-kettu-src="mk:0">1 < 2 and <3</p><a data-kettu-src="mk:19" href="x>y">link</a>"#
    ),
    (#"<div unterminated="yes"#, #"<div unterminated="yes"#),
    ("no tags at all", "no tags at all"),
    (
      #"<?xml?><svg viewBox="0 0 1 1"><path d="M0 0"/></svg>"#,
      #"<?xml?><svg data-kettu-src="mk:7" viewBox="0 0 1 1"><path data-kettu-src="mk:30" d="M0 0"/></svg>"#
    ),
  ]

  @Test func marksEveryStartTagAsTheHostsDo() {
    for (html, marked) in served {
      #expect(ArtifactSource.markSources(html, mark: "mk") == marked)
    }
  }

  @Test func countsOffsetsInUTF16Units() {
    let tags = ArtifactSource.startTags("<b>\u{1F600}</b><i>x</i>")
    #expect(tags.map(\.start) == [0, 9])
    #expect(tags.map(\.name) == ["b", "i"])
  }

  @Test func makesAMarkOfEightLettersAndDigits() {
    let mark = ArtifactSource.newMark()
    #expect(mark.count == 8)
    #expect(mark.allSatisfy { $0.isLowercase || $0.isNumber })
  }
}

@Suite struct ArtifactCommentPlaces {
  @Test func pinsOpenThreadsOnTheirElementsOrOnThePage() throws {
    let threads = [
      try thread("a", offset: 2000),
      try thread("b", offset: 1837, resolved: true),
      try thread("c", offset: nil),
      try thread("d", offset: 2163, missing: true),
      try thread("e", path: "other.html", offset: 40),
      try thread("f", offset: 1837),
    ]
    #expect(
      Comments.pins(threads) == [
        CommentPinPlace(number: 1, source: 2000), CommentPinPlace(number: 2, source: nil),
        CommentPinPlace(number: 3, source: nil), CommentPinPlace(number: 4, source: nil),
        CommentPinPlace(number: 5, source: 1837),
      ])
    #expect(Comments.pins(threads, file: "other.html").map(\.source) == [nil, nil, nil, 40, nil])
  }

  @Test func sendsToTheProjectsSessionsChangingItFirstThenItsAuthor() throws {
    let sessions = [
      try session("old", updatedAt: 1),
      try session("recent", updatedAt: 9),
      try session("author", updatedAt: 2),
      try session("editing", updatedAt: 3),
      try session("elsewhere", project: "/q", updatedAt: 10),
      try session("sub", parent: "recent", updatedAt: 11),
      try session("agent", origin: "subagent", updatedAt: 12),
      try session("archived", archived: true, updatedAt: 13),
    ]
    let targets = Comments.sendTargets(sessions, project: "/p", editing: ["editing"], author: "author")
    #expect(targets.map(\.id) == ["editing", "author", "recent", "old"])
    #expect(
      Comments.sendTargets(sessions, project: "/p", editing: [], author: "gone").map(\.id) == [
        "recent", "editing", "author", "old",
      ])
  }
}

@Suite struct ArtifactStoredRequests {
  @Test func restoresAnOlderVersionOnTheOneShown() async throws {
    let channel = RecordingChannel()
    let version = try await HostClient(channel: channel).restoreArtifactVersion("art_1", version: 6, baseVersion: 7)
    #expect(version == 8)
    #expect(channel.requests.map(\.method) == ["artifacts.restoreVersion"])
    #expect(channel.requests[0].params == ["id": "art_1", "version": 6, "baseVersion": 7])
  }

  @Test func marksTheSentThreadsWithTheirSession() async throws {
    let channel = RecordingChannel()
    try await HostClient(channel: channel).markSent("art_1", threadIds: ["thr_1", "thr_2"], sessionId: "s1")
    #expect(channel.requests[0].method == "artifacts.markSent")
    #expect(channel.requests[0].params == ["id": "art_1", "threadIds": ["thr_1", "thr_2"], "sessionId": "s1"])
  }

  @Test func publishesToKettuAtALevelAndToCloudflarePublic() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    _ = try? await client.publish("art_1", version: 7, access: .code)
    _ = try? await client.publish("art_1", version: 7, access: .private, target: .cloudflare)
    #expect(channel.requests.map(\.method) == ["sharing.publish", "sharing.publish"])
    #expect(channel.requests[0].params == ["id": "art_1", "version": 7, "target": "kettu", "access": "code"])
    #expect(channel.requests[1].params == ["id": "art_1", "version": 7, "target": "cloudflare", "access": "public"])
  }

  @Test func changesWhoCanOpenAPageAndItsCode() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    _ = try? await client.setShareAccess("art_1", .code)
    _ = try? await client.newShareCode("art_1")
    #expect(channel.requests.map(\.method) == ["sharing.setAccess", "sharing.newCode"])
    #expect(channel.requests[0].params == ["id": "art_1", "access": "code"])
    #expect(channel.requests[1].params == ["id": "art_1"])
  }
}

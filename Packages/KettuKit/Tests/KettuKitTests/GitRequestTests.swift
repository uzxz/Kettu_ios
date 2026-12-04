import Foundation
import Testing

@testable import KettuKit

// Committing and opening a pull request as the host checks them (`src/agent-host/validate.ts`).

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let status: JSONValue = [
  "projectPath": "/p", "repo": ["root": "/p", "gitDir": "/p/.git"],
  "head": ["branch": "json-flag", "oid": "abc", "detached": false], "upstream": nil,
  "base": ["name": "main", "ahead": 3, "behind": 0],
  "changes": ["staged": 0, "unstaged": 0, "untracked": 0, "conflicted": 0, "insertions": 0, "deletions": 0],
  "operation": nil, "commits": [], "remote": nil, "defaultBranch": "main", "push": nil, "lastFetchedAt": nil,
  "updatedAt": 1, "stale": false,
]

private let pullRequest: JSONValue = [
  "url": "https://github.com/o/r/pull/7", "owner": "o", "repo": "r", "number": 7, "title": "Add --json",
  "state": "open", "head": "json-flag", "base": "main",
  "checks": ["state": "none", "passed": 0, "failed": 0, "pending": 0, "runs": []], "review": nil,
  "mergeable": "unknown", "updatedAt": 1, "author": nil, "createdAt": 1, "mergedAt": nil, "closedAt": nil,
]

private let pull7 = "https://github.com/o/r/pull/7"

@Suite struct GitRequests {
  @Test func commitsOnlyTheFilesNamedAndReadsTheStatusAfter() async throws {
    let channel = RecordingChannel(["git.commitChanges": ["status": status]])
    let client = HostClient(channel: channel)
    let after = try await client.gitCommitChanges("/p", message: "Add --json", paths: ["src/report.js", "a b.md"])
    #expect(after.base?.ahead == 3)
    #expect(channel.requests.map(\.method) == ["git.commitChanges"])
    #expect(
      channel.requests.first?.params
        == ["projectPath": "/p", "message": "Add --json", "paths": ["src/report.js", "a b.md"]])
  }

  @Test func opensAPullRequestWithEveryFieldTheHostRequires() async throws {
    let channel = RecordingChannel(["git.createPullRequest": pullRequest])
    let client = HostClient(channel: channel)
    let pr = try await client.gitCreatePullRequest("/p", title: "Add --json", base: "main")
    #expect(pr.number == 7 && pr.state == .open)
    #expect(
      channel.requests.first?.params
        == ["projectPath": "/p", "title": "Add --json", "body": "", "base": "main", "draft": false])
  }

  @Test func readsACommitsDiffAgainstItsFirstParent() async throws {
    let diff: JSONValue = ["path": "a.js", "oldText": "x", "newText": "y", "binary": false, "tooLarge": false]
    let channel = RecordingChannel(["git.fileDiff": diff])
    let client = HostClient(channel: channel)
    _ = try await client.fileDiff("/p", path: "a.js", oldPath: nil, ref: "a1c9e2f")
    _ = try await client.fileDiff("/p", path: "a.js", oldPath: nil)
    #expect(
      channel.requests.map(\.params) == [
        ["projectPath": "/p", "path": "a.js", "oldPath": nil, "ref": "a1c9e2f"],
        ["projectPath": "/p", "path": "a.js", "oldPath": nil, "ref": nil],
      ])
  }

  @Test func readsACommitWithItsFiles() async throws {
    let commit: JSONValue = [
      "oid": "a1c9e2f", "subject": "Document --json", "body": "", "authorName": "A", "authorEmail": "a@b.c",
      "authoredAt": 1, "files": [["path": "README.md", "status": "modified", "insertions": 4, "deletions": 1]],
    ]
    let channel = RecordingChannel(["git.commit": commit])
    let read = try await HostClient(channel: channel).gitCommit("/p", oid: "a1c9e2f")
    #expect(read.files.map(\.path) == ["README.md"] && read.files.first?.status == .modified)
    #expect(channel.requests.first?.params == ["projectPath": "/p", "oid": "a1c9e2f"])
  }

  @Test func readsAnyPullRequestByItsURLAndTheTools() async throws {
    let tools: JSONValue = [
      "git": ["found": true, "version": "2.50.1"], "gh": ["state": "signed-out", "version": "2.80.0", "account": nil],
    ]
    let channel = RecordingChannel(["git.pullRequest": pullRequest, "git.tools": tools])
    let client = HostClient(channel: channel)
    let pr = try await client.pullRequest(url: "https://github.com/o/r/pull/7")
    #expect(pr.number == 7)
    #expect(channel.requests.first?.params == ["url": "https://github.com/o/r/pull/7"])
    #expect(try await client.gitTools().gh.state == .signedOut)
  }

  @Test func knowsTheReferenceALinkPointsInto() throws {
    let pull = try #require(GitHubReference(link: URL(string: "https://github.com/KettuAI/habit-tracker/pull/212")!))
    #expect(pull.kind == .pull && pull.owner == "KettuAI" && pull.repo == "habit-tracker" && pull.number == 212)
    #expect(pull.url == "https://github.com/KettuAI/habit-tracker/pull/212")
    let issue = try #require(GitHubReference(link: URL(string: "https://www.github.com/o/r/issues/7#issuecomment-1")!))
    #expect(issue.kind == .issue && issue.url == "https://github.com/o/r/issues/7")
    #expect(GitHubReference(link: URL(string: "https://github.com/o/r/pull/7/files?w=1")!)?.url == pull7)
    for other in [
      "http://github.com/o/r/pull/7", "https://example.com/o/r/pull/7", "https://github.com/o/r/pull/x",
      "https://github.com/o/r/pull/0", "https://github.com/o/r/commit/7", "https://github.com:444/o/r/pull/7",
      "https://user@github.com/o/r/pull/7", "https://github.com/-o/r/pull/7", "https://github.com/o/../pull/7",
    ] {
      #expect(GitHubReference(link: URL(string: other)!) == nil)
    }
  }

  @Test func findsTheReferencesWrittenInProse() {
    let own = GitStatus.GitHubRepository(owner: "KettuAI", repo: "Kettu")
    let text = "Fixed in #12 and KettuAI/relay#54; see a/b#3, not abc#4, path/to#5x, &#12; or #0."
    let found = GitHubReference.mentions(in: text, repository: own)
    #expect(found.map { String(text[$0.range]) } == ["#12", "KettuAI/relay#54", "a/b#3"])
    #expect(
      found.map(\.reference.url) == [
        "https://github.com/KettuAI/Kettu/issues/12", "https://github.com/KettuAI/relay/issues/54",
        "https://github.com/a/b/issues/3",
      ])
    #expect(found[0].reference.short(in: own) == "#12" && found[1].reference.short(in: own) == "KettuAI/relay#54")
    // A bare number names nothing without the project's own repository.
    #expect(
      GitHubReference.mentions(in: text, repository: nil).map { String(text[$0.range]) } == [
        "KettuAI/relay#54", "a/b#3",
      ])
  }

  @Test func readsWhatAnIssueAddressTurnedOutToBe() async throws {
    let issue: JSONValue = [
      "url": "https://github.com/o/r/issues/7", "owner": "o", "repo": "r", "number": 7, "title": "Crash",
      "state": "not_planned", "author": ["login": "ada", "name": nil, "bot": false],
      "labels": [["name": "bug", "color": "d73a4a"]], "labelCount": 1, "comments": 3, "createdAt": 1, "closedAt": 2,
      "closedBy": ["url": .string(pull7), "number": 7, "state": "merged"],
    ]
    let channel = RecordingChannel(["git.issue": ["kind": "issue", "issue": issue]])
    let client = HostClient(channel: channel)
    guard case .issue(let read) = try await client.issue(url: "https://github.com/o/r/issues/7") else {
      Issue.record("not an issue")
      return
    }
    #expect(read.state == .notPlanned && read.labels.first?.name == "bug" && read.closedBy?.state == .merged)
    try await client.watchReferences([pull7])
    #expect(channel.requests.last?.params == ["urls": [.string(pull7)]])

    let change = try #require(
      ReferenceChange(json: [
        "type": "git.reference", "url": .string(pull7),
        "found": [
          "kind": "pull", "pullRequest": pullRequest,
        ],
      ]))
    guard case .pull(let pr) = change.found else {
      Issue.record("not a pull request")
      return
    }
    #expect(change.url == pull7 && pr.number == 7)
    #expect(ReferenceChange(json: ["type": "git.pr", "projectPath": "/p", "pr": nil]) == nil)
  }
}

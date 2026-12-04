import Foundation
import Perception
import Testing

@testable import KettuKit

private final class FilesStubChannel: HostChannel, @unchecked Sendable {
  struct State {
    var handler: @Sendable (String, Int) async throws -> [String]
    var requests: [String] = []
  }

  private let state: KettuMutex<State>

  init(handler: @escaping @Sendable (String, Int) async throws -> [String]) {
    state = KettuMutex(State(handler: handler))
  }

  var requests: [String] { state.withLock { $0.requests } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    #expect(method == "files.list")
    let folder = params["projectPath"]?.stringValue ?? ""
    let (handler, callNumber) = state.withLock { state -> (@Sendable (String, Int) async throws -> [String], Int) in
      state.requests.append(folder)
      return (state.handler, state.requests.count)
    }
    let paths = try await handler(folder, callNumber)
    return .object([
      "paths": .array(paths.map(JSONValue.string)),
      "truncated": .bool(false),
    ])
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private final class VirtualClock: @unchecked Sendable {
  private let current: KettuMutex<ContinuousClock.Instant>
  private let recordedSleeps = KettuMutex<[Duration]>([])

  init(start: ContinuousClock.Instant = .now) {
    current = KettuMutex(start)
  }

  var now: ContinuousClock.Instant { current.withLock { $0 } }
  var sleeps: [Duration] { recordedSleeps.withLock { $0 } }

  func advance(by duration: Duration) {
    current.withLock { $0 = $0.advanced(by: duration) }
  }

  func sleep(_ duration: Duration) async throws {
    try Task.checkCancellation()
    recordedSleeps.withLock { $0.append(duration) }
    advance(by: duration)
    await Task.yield()
    try Task.checkCancellation()
  }
}

private func gitChangedEvent(projectPath: String) -> HostUpdate {
  .event(
    .object([
      "type": .string("git.changed"),
      "status": .object([
        "projectPath": .string(projectPath),
        "head": .object(["detached": .bool(false)]),
        "changes": .object([
          "staged": .int(0),
          "unstaged": .int(0),
          "untracked": .int(1),
          "conflicted": .int(0),
          "insertions": .int(0),
          "deletions": .int(0),
        ]),
        "commits": .array([]),
        "updatedAt": .double(1),
        "stale": .bool(false),
      ]),
    ]))
}

@Suite struct MentionFilesTests {
  @Test @MainActor func refreshesEmptyProjectWhenFilesAppearWithoutEndingMention() async {
    let clock = VirtualClock()
    let channel = FilesStubChannel { _, call in
      // First two listings are empty; files appear on the host by the third listing.
      call < 3 ? [] : ["README.md", "Sources/App.swift"]
    }
    let client = HostClient(channel: channel)
    let policy = MentionRefreshPolicy(
      minRetryInterval: .seconds(1),
      queryDebounce: .milliseconds(180),
      emptyRetryDelays: [.seconds(2), .seconds(3), .seconds(5)]
    )
    let files = MentionFiles(policy: policy, now: { clock.now }, sleep: { try await clock.sleep($0) })
    let (updates, continuation) = AsyncStream<HostUpdate>.makeStream()

    let followTask = Task { @MainActor in
      await files.follow(client, folder: "/empty-project", updates: updates)
    }

    // Wait until the automatic retry picks up the files without calling forget().
    for _ in 0..<40 where files.paths?.isEmpty ?? true {
      await Task.yield()
    }

    #expect(files.paths == ["README.md", "Sources/App.swift"])
    #expect(files.folders == ["Sources"])
    #expect(files.rows("read", used: []).map(\.path) == ["README.md"])
    #expect(files.rows("src", used: []).map { ($0.path, $0.folder) }.contains { $0.0 == "Sources" && $0.1 })
    // Retries used backed-off delays and stopped once files appeared.
    #expect(clock.sleeps == [.seconds(2), .seconds(3)])
    #expect(channel.requests.count == 3)

    // After files exist, more yields do not trigger extra polling requests.
    for _ in 0..<10 { await Task.yield() }
    #expect(channel.requests.count == 3)

    continuation.finish()
    await followTask.value
  }

  @Test @MainActor func queryEditRefetchesWhenListIsEmptyAndRespectsThrottle() async {
    let clock = VirtualClock()
    let hostFiles = KettuMutex<[String]>([])
    let channel = FilesStubChannel { _, _ in hostFiles.withLock { $0 } }
    let client = HostClient(channel: channel)
    let policy = MentionRefreshPolicy(
      minRetryInterval: .seconds(1),
      queryDebounce: .milliseconds(180),
      emptyRetryDelays: []
    )
    let files = MentionFiles(policy: policy, now: { clock.now }, sleep: { try await clock.sleep($0) })

    // Initial open on an empty project caches nothing permanently.
    await files.load(client, folder: "/proj")
    #expect(files.paths == [])
    #expect(files.rows("note", used: []).isEmpty)
    #expect(channel.requests.count == 1)

    // Rapid typing immediately after the empty load is throttled by minRetryInterval.
    files.queryChanged(client, folder: "/proj")
    files.queryChanged(client, folder: "/proj")
    for _ in 0..<10 { await Task.yield() }
    #expect(channel.requests.count == 1)

    // Files appear on the host; once the cooldown passes, editing the query refreshes the `@` list.
    hostFiles.withLock { $0 = ["notes.md"] }
    clock.advance(by: .seconds(1))
    files.queryChanged(client, folder: "/proj")
    for _ in 0..<20 where files.paths?.isEmpty ?? true {
      await Task.yield()
    }

    #expect(files.paths == ["notes.md"])
    #expect(files.rows("note", used: []).map(\.path) == ["notes.md"])
    #expect(channel.requests.count == 2)

    // Once files are cached for this active mention, further typing does not hit the host.
    clock.advance(by: .seconds(10))
    files.queryChanged(client, folder: "/proj")
    for _ in 0..<10 { await Task.yield() }
    #expect(channel.requests.count == 2)
  }

  @Test @MainActor func hostUpdatesRefreshImmediatelyForMatchingFolder() async {
    let clock = VirtualClock()
    let hostFiles = KettuMutex<[String]>([])
    let channel = FilesStubChannel { _, _ in hostFiles.withLock { $0 } }
    let client = HostClient(channel: channel)
    let policy = MentionRefreshPolicy(
      minRetryInterval: .seconds(5),
      queryDebounce: .milliseconds(180),
      emptyRetryDelays: []
    )
    let files = MentionFiles(policy: policy, now: { clock.now }, sleep: { try await clock.sleep($0) })
    let (updates, continuation) = AsyncStream<HostUpdate>.makeStream()

    let followTask = Task { @MainActor in
      await files.follow(client, folder: "/proj", updates: updates)
    }

    for _ in 0..<20 where files.paths == nil { await Task.yield() }
    #expect(files.paths == [])
    #expect(channel.requests.count == 1)

    // Unrelated project git change and `.resumed` do not trigger a fetch.
    continuation.yield(gitChangedEvent(projectPath: "/other"))
    continuation.yield(.resumed)
    for _ in 0..<10 { await Task.yield() }
    #expect(channel.requests.count == 1)

    // Matching project git change forces a refresh immediately even within minRetryInterval.
    hostFiles.withLock { $0 = ["index.ts"] }
    continuation.yield(gitChangedEvent(projectPath: "/proj"))
    for _ in 0..<20 where files.paths?.isEmpty ?? true { await Task.yield() }
    #expect(files.paths == ["index.ts"])
    #expect(channel.requests.count == 2)

    // Returning to foreground also refreshes to pick up edits made outside an agent.
    hostFiles.withLock { $0 = ["index.ts", "guide.md"] }
    continuation.yield(.foreground)
    for _ in 0..<20 where files.paths?.count != 2 { await Task.yield() }
    #expect(files.paths == ["index.ts", "guide.md"])
    #expect(channel.requests.count == 3)

    // Reconnecting refreshes as well.
    hostFiles.withLock { $0 = ["index.ts", "guide.md", "extra.md"] }
    continuation.yield(.connected)
    for _ in 0..<20 where files.paths?.count != 3 { await Task.yield() }
    #expect(files.paths == ["index.ts", "guide.md", "extra.md"])
    #expect(channel.requests.count == 4)

    continuation.finish()
    await followTask.value
  }

  @Test @MainActor func unchangedEmptyRetriesDoNotEmitObservationChanges() async {
    let clock = VirtualClock()
    let channel = FilesStubChannel { _, _ in [] }
    let client = HostClient(channel: channel)
    let policy = MentionRefreshPolicy(
      minRetryInterval: .seconds(1),
      queryDebounce: .zero,
      emptyRetryDelays: []
    )
    let files = MentionFiles(policy: policy, now: { clock.now }, sleep: { try await clock.sleep($0) })

    await files.load(client, folder: "/empty")
    #expect(files.paths == [])

    let observedChange = KettuMutex(false)
    withPerceptionTracking {
      _ = files.paths
      _ = files.folders
    } onChange: {
      observedChange.withLock { $0 = true }
    }

    // Re-fetching another empty list must not write `paths`/`folders` or trigger SwiftUI redraws.
    clock.advance(by: .seconds(2))
    await files.load(client, folder: "/empty")
    #expect(channel.requests.count == 2)
    #expect(observedChange.withLock { $0 } == false)
  }

  @Test @MainActor func backsOffWhenProjectStaysTrulyEmptyWithoutTightLoop() async {
    let clock = VirtualClock()
    let channel = FilesStubChannel { _, _ in [] }
    let client = HostClient(channel: channel)
    let policy = MentionRefreshPolicy(
      minRetryInterval: .seconds(1),
      queryDebounce: .milliseconds(180),
      emptyRetryDelays: [.seconds(2), .seconds(3), .seconds(5)]
    )
    let files = MentionFiles(policy: policy, now: { clock.now }, sleep: { try await clock.sleep($0) })
    let (updates, continuation) = AsyncStream<HostUpdate>.makeStream()

    let followTask = Task { @MainActor in
      await files.follow(client, folder: "/still-empty", updates: updates)
    }

    // Wait for 4 retries after the initial load, then cancel as when `@` closes.
    for _ in 0..<100 where channel.requests.count < 5 {
      await Task.yield()
    }
    followTask.cancel()
    continuation.finish()
    await followTask.value

    #expect(Array(clock.sleeps.prefix(4)) == [.seconds(2), .seconds(3), .seconds(5), .seconds(5)])
  }

  @Test @MainActor func recoversFromInitialFailureAndRelistsAfterForgetOrFolderSwitch() async {
    let clock = VirtualClock()
    let channel = FilesStubChannel { folder, call in
      if call == 1 {
        throw HostRequestError(code: "unavailable", message: "offline")
      }
      return folder == "/proj-a" ? ["a.swift"] : ["b.swift"]
    }
    let client = HostClient(channel: channel)
    let policy = MentionRefreshPolicy(
      minRetryInterval: .seconds(1),
      queryDebounce: .zero,
      emptyRetryDelays: []
    )
    let files = MentionFiles(policy: policy, now: { clock.now }, sleep: { try await clock.sleep($0) })

    // First attempt fails; loading remains true and is not locked out.
    await files.load(client, folder: "/proj-a")
    #expect(files.paths == nil)

    // Retry after cooldown succeeds.
    clock.advance(by: .seconds(1))
    await files.load(client, folder: "/proj-a")
    #expect(files.paths == ["a.swift"])

    // Active non-empty mention skips redundant loads.
    clock.advance(by: .seconds(5))
    await files.load(client, folder: "/proj-a")
    #expect(channel.requests.count == 2)

    // Ending `@` and starting a new one re-lists the folder without clearing cached paths to nil.
    files.forget()
    #expect(files.paths == ["a.swift"])
    await files.load(client, folder: "/proj-a")
    #expect(channel.requests.count == 3)

    // Switching to another folder replaces stale paths from the old folder.
    await files.load(client, folder: "/proj-b")
    #expect(files.paths == ["b.swift"])
    #expect(files.rows("a", used: []).isEmpty)
    #expect(files.rows("b", used: []).map(\.path) == ["b.swift"])
  }
}

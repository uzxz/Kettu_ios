import Foundation
import Testing

@testable import KettuKit

// MARK: - Test helpers

private final class VirtualClock: Sendable {
  private let current: KettuMutex<Date>

  init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
    current = KettuMutex(start)
  }

  var now: Date { current.withLock { $0 } }

  func advance(by seconds: TimeInterval) {
    current.withLock { $0 = $0.addingTimeInterval(seconds) }
  }
}

/// Async gate allowing tests to pause an in-flight RPC until concurrent callers have joined, or
/// observe whether the underlying RPC task was cancelled.
private final class AsyncGate: Sendable {
  private struct State {
    var entered = 0
    var released = false
    var cancelled = false
    var waiters: [CheckedContinuation<Void, Never>] = []
    var entryWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
    var cancelWaiters: [CheckedContinuation<Void, Never>] = []
  }

  private let state = KettuMutex(State())

  var wasCancelled: Bool { state.withLock { $0.cancelled } }

  func wait() async throws {
    let alreadyReleased: Bool = state.withLock { state in
      state.entered += 1
      let ready = state.entryWaiters.filter { state.entered >= $0.target }
      state.entryWaiters.removeAll { state.entered >= $0.target }
      for item in ready { item.continuation.resume() }
      return state.released
    }
    if alreadyReleased {
      try Task.checkCancellation()
      return
    }
    try await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let resumeNow = state.withLock { state -> Bool in
          if state.released || state.cancelled { return true }
          state.waiters.append(continuation)
          return false
        }
        if resumeNow { continuation.resume() }
      }
      try Task.checkCancellation()
    } onCancel: {
      let (waiters, cancelWaiters) = state.withLock {
        state -> ([CheckedContinuation<Void, Never>], [CheckedContinuation<Void, Never>]) in
        state.cancelled = true
        let w = state.waiters
        let c = state.cancelWaiters
        state.waiters.removeAll()
        state.cancelWaiters.removeAll()
        return (w, c)
      }
      waiters.forEach { $0.resume() }
      cancelWaiters.forEach { $0.resume() }
    }
  }

  func waitForEntries(_ count: Int) async {
    await withCheckedContinuation { continuation in
      let ready = state.withLock { state -> Bool in
        if state.entered >= count { return true }
        state.entryWaiters.append((count, continuation))
        return false
      }
      if ready { continuation.resume() }
    }
  }

  func waitForCancellation() async {
    await withCheckedContinuation { continuation in
      let already = state.withLock { state -> Bool in
        if state.cancelled { return true }
        state.cancelWaiters.append(continuation)
        return false
      }
      if already { continuation.resume() }
    }
  }

  func release() {
    let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
      state.released = true
      let w = state.waiters
      state.waiters.removeAll()
      return w
    }
    waiters.forEach { $0.resume() }
  }
}

private final class StubArtifactChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) async throws -> JSONValue
  private let recorded = KettuMutex<[(method: String, params: JSONValue)]>([])

  init(_ handler: @escaping @Sendable (String, JSONValue) async throws -> JSONValue) {
    self.handler = handler
  }

  var requests: [(method: String, params: JSONValue)] { recorded.withLock { $0 } }

  func count(of method: String) -> Int {
    recorded.withLock { $0.count { $0.method == method } }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    return try await handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func summaryJSON(_ id: String, title: String = "Report", version: Int = 1, deletedAt: Double? = nil)
  -> JSONValue
{
  [
    "id": .string(id), "title": .string(title), "project": "/p", "scratch": false, "sessionId": "s1",
    "version": .int(version), "pages": 1, "size": 100, "updatedAt": 1000,
    "deletedAt": deletedAt.map(JSONValue.double) ?? .null, "editing": [],
  ]
}

private func contentJSON(title: String = "Report", version: Int = 1, html: String = "<p>ok</p>") -> JSONValue {
  [
    "title": .string(title), "version": .int(version), "html": .string(html),
    "files": [["path": "index.html", "size": .int(html.utf8.count), "type": "text/html"]],
  ]
}

// MARK: - File caching & coalescing

@Suite struct ArtifactFileCaching {
  @Test func coalescesConcurrentAndRepeatedFileFetchesIntoOneRPC() async throws {
    let gate = AsyncGate()
    let payload = Data(repeating: 0xAB, count: 4096)
    let channel = StubArtifactChannel { method, params in
      #expect(method == "artifacts.file")
      #expect(params == ["id": "art_1", "version": 2, "path": "assets/hero.png"])
      try await gate.wait()
      return ["bytes": .bytes(payload)]
    }
    let client = HostClient(channel: channel)

    let concurrent = try await withThrowingTaskGroup(of: Data.self) { group in
      for _ in 0..<8 {
        group.addTask { try await client.artifactFile("art_1", version: 2, path: "assets/hero.png") }
      }
      await gate.waitForEntries(1)
      // Give the other tasks a brief window to join the in-flight request before releasing.
      try await Task.sleep(for: .milliseconds(25))
      gate.release()
      var results: [Data] = []
      for try await data in group { results.append(data) }
      return results
    }

    #expect(concurrent.count == 8)
    #expect(concurrent.allSatisfy { $0 == payload })
    #expect(channel.count(of: "artifacts.file") == 1)

    // Subsequent sequential reads must hit the memory cache without another RPC.
    let again = try await client.artifactFile("art_1", version: 2, path: "assets/hero.png")
    #expect(again == payload)
    #expect(channel.count(of: "artifacts.file") == 1)
  }

  @Test func separatesVersionsArtifactsAndPathsInCache() async throws {
    let channel = StubArtifactChannel { _, params in
      let id = params["id"]?.stringValue ?? ""
      let version = params["version"]?.intValue ?? 0
      let path = params["path"]?.stringValue ?? ""
      return ["bytes": .bytes(Data("\(id):v\(version):\(path)".utf8))]
    }
    let client = HostClient(channel: channel)

    let v1 = try await client.artifactFile("art_1", version: 1, path: "img.png")
    let v2 = try await client.artifactFile("art_1", version: 2, path: "img.png")
    let otherArtifact = try await client.artifactFile("art_2", version: 1, path: "img.png")
    let otherPath = try await client.artifactFile("art_1", version: 1, path: "style.css")

    #expect(String(decoding: v1, as: UTF8.self) == "art_1:v1:img.png")
    #expect(String(decoding: v2, as: UTF8.self) == "art_1:v2:img.png")
    #expect(String(decoding: otherArtifact, as: UTF8.self) == "art_2:v1:img.png")
    #expect(String(decoding: otherPath, as: UTF8.self) == "art_1:v1:style.css")
    #expect(channel.count(of: "artifacts.file") == 4)

    // Re-fetching each returns its exact cached bytes with zero additional RPCs.
    #expect(try await client.artifactFile("art_1", version: 1, path: "img.png") == v1)
    #expect(try await client.artifactFile("art_1", version: 2, path: "img.png") == v2)
    #expect(try await client.artifactFile("art_2", version: 1, path: "img.png") == otherArtifact)
    #expect(try await client.artifactFile("art_1", version: 1, path: "style.css") == otherPath)
    #expect(channel.count(of: "artifacts.file") == 4)
  }

  @Test func cachesVersionedContentAndInvalidatesOnRename() async throws {
    let versionedReads = KettuMutex(0)
    let channel = StubArtifactChannel { method, params in
      switch method {
      case "artifacts.read":
        let id = params["id"]?.stringValue ?? ""
        let version = params["version"]?.intValue ?? 3
        let count = versionedReads.withLock {
          $0 += 1
          return $0
        }
        return contentJSON(title: "\(id)-read-\(count)", version: version)
      case "artifacts.rename":
        return .null
      default:
        return .null
      }
    }
    let client = HostClient(channel: channel)

    // Reading latest populates the immutable version cache too.
    let latest = try await client.readArtifact("art_1")
    #expect(latest.version == 3)
    let sameVersion = try await client.readArtifact("art_1", version: 3)
    #expect(sameVersion == latest)
    #expect(channel.count(of: "artifacts.read") == 1)

    // Reading a second artifact caches independently.
    let other = try await client.readArtifact("art_2", version: 1)
    #expect(channel.count(of: "artifacts.read") == 2)

    // Renaming art_1 invalidates art_1's cached content but leaves art_2 untouched.
    try await client.renameArtifact("art_1", title: "New Title")
    let afterRename = try await client.readArtifact("art_1", version: 3)
    #expect(afterRename.title != latest.title)
    #expect(try await client.readArtifact("art_2", version: 1) == other)
    #expect(channel.count(of: "artifacts.read") == 3)
  }
}

// MARK: - List deduplication, TTL & invalidation

@Suite struct ArtifactListCaching {
  @Test func coalescesConcurrentListsAndServesFreshCacheAcrossSessionSwitches() async throws {
    let clock = VirtualClock()
    let gate = AsyncGate()
    let channel = StubArtifactChannel { method, params in
      #expect(method == "artifacts.list")
      let deleted = params["deleted"]?.boolValue == true
      if !deleted { try await gate.wait() }
      return deleted ? [summaryJSON("del_1", deletedAt: 500)] : [summaryJSON("art_1", version: 4)]
    }
    let cache = ArtifactCache(limits: .init(listFreshness: 30), now: { clock.now })
    let client = HostClient(channel: channel, artifactCache: cache)

    // Five concurrent callers (e.g. PanelSummary + ThreadArtifactCards) issue one live RPC.
    let lists = try await withThrowingTaskGroup(of: [ArtifactSummary].self) { group in
      for _ in 0..<5 { group.addTask { try await client.artifacts() } }
      await gate.waitForEntries(1)
      try await Task.sleep(for: .milliseconds(25))
      gate.release()
      var results: [[ArtifactSummary]] = []
      for try await list in group { results.append(list) }
      return results
    }

    #expect(lists.count == 5)
    #expect(lists.allSatisfy { $0.map(\.id) == ["art_1"] })
    #expect(channel.count(of: "artifacts.list") == 1)

    // Switching sessions within the freshness window reuses the cached live list.
    clock.advance(by: 29)
    #expect(try await client.artifacts().map(\.id) == ["art_1"])
    #expect(channel.count(of: "artifacts.list") == 1)

    // Deleted list is cached independently from the live list.
    #expect(try await client.artifacts(deleted: true).map(\.id) == ["del_1"])
    #expect(try await client.artifacts(deleted: true).map(\.id) == ["del_1"])
    #expect(channel.count(of: "artifacts.list") == 2)

    // Past the freshness window, the next read refreshes from the host.
    clock.advance(by: 2)
    #expect(try await client.artifacts().map(\.id) == ["art_1"])
    #expect(channel.count(of: "artifacts.list") == 3)
  }

  @Test func invalidationPreventsStaleInFlightListFromPoisoningFreshCache() async throws {
    let clock = VirtualClock()
    let firstGate = AsyncGate()
    let callNumber = KettuMutex(0)
    let channel = StubArtifactChannel { _, _ in
      let n = callNumber.withLock {
        $0 += 1
        return $0
      }
      if n == 1 {
        try await firstGate.wait()
        return [summaryJSON("old_1", version: 1)]
      }
      return [summaryJSON("fresh_2", version: 2)]
    }
    let cache = ArtifactCache(limits: .init(listFreshness: 60), now: { clock.now })
    let client = HostClient(channel: channel, artifactCache: cache)

    // Start first list fetch and hold it in flight.
    let firstTask = Task { try await client.artifacts() }
    await firstGate.waitForEntries(1)

    // Host emits `artifacts.changed` while the first RPC is still in flight.
    client.invalidateArtifactLists()

    // New caller after invalidation starts a fresh RPC and gets the new data.
    let fresh = try await client.artifacts()
    #expect(fresh.map(\.id) == ["fresh_2"])
    #expect(channel.count(of: "artifacts.list") == 2)

    // Now the stale first RPC completes; its result must NOT overwrite the fresher cache.
    firstGate.release()
    let stale = try await firstTask.value
    #expect(stale.map(\.id) == ["old_1"])

    let cached = try await client.artifacts()
    #expect(cached.map(\.id) == ["fresh_2"])
    #expect(channel.count(of: "artifacts.list") == 2)
  }

  @Test func mutationsAndForceRefreshInvalidateListCache() async throws {
    let clock = VirtualClock()
    let generation = KettuMutex(1)
    let channel = StubArtifactChannel { method, _ in
      switch method {
      case "artifacts.list":
        let g = generation.withLock { $0 }
        return [summaryJSON("art_\(g)", version: g)]
      case "artifacts.delete", "artifacts.undelete":
        generation.withLock { $0 += 1 }
        return .null
      case "artifacts.restoreVersion":
        generation.withLock { $0 += 1 }
        return ["version": 5]
      default:
        return .null
      }
    }
    let cache = ArtifactCache(limits: .init(listFreshness: 60), now: { clock.now })
    let client = HostClient(channel: channel, artifactCache: cache)

    #expect(try await client.artifacts().map(\.id) == ["art_1"])
    #expect(channel.count(of: "artifacts.list") == 1)

    try await client.deleteArtifact("art_1")
    #expect(try await client.artifacts().map(\.id) == ["art_2"])
    #expect(channel.count(of: "artifacts.list") == 2)

    try await client.undeleteArtifact("art_1")
    #expect(try await client.artifacts().map(\.id) == ["art_3"])
    #expect(channel.count(of: "artifacts.list") == 3)

    _ = try await client.restoreArtifactVersion("art_1", version: 1, baseVersion: 4)
    #expect(try await client.artifacts().map(\.id) == ["art_4"])
    #expect(channel.count(of: "artifacts.list") == 4)

    // Explicit forceRefresh bypasses a still-fresh cache.
    _ = try await client.artifacts(forceRefresh: true)
    #expect(channel.count(of: "artifacts.list") == 5)
  }
}

// MARK: - Cancellation & error handling

@Suite struct ArtifactCacheCancellationAndErrors {
  @Test func cancellingOneCoalescedCallerDoesNotCancelPeerOrUnderlyingRPC() async throws {
    let gate = AsyncGate()
    let payload = Data("shared-bytes".utf8)
    let channel = StubArtifactChannel { _, _ in
      try await gate.wait()
      return ["bytes": .bytes(payload)]
    }
    let client = HostClient(channel: channel)

    let first = Task { try await client.artifactFile("art_1", version: 1, path: "a.png") }
    await gate.waitForEntries(1)
    let second = Task { try await client.artifactFile("art_1", version: 1, path: "a.png") }
    try await Task.sleep(for: .milliseconds(25))

    // Cancel the first caller while the second is still awaiting the same flight.
    first.cancel()
    await #expect(throws: CancellationError.self) { _ = try await first.value }
    #expect(!gate.wasCancelled)

    // Releasing the RPC delivers the payload to the surviving caller and populates the cache.
    gate.release()
    #expect(try await second.value == payload)
    #expect(channel.count(of: "artifacts.file") == 1)
    #expect(try await client.artifactFile("art_1", version: 1, path: "a.png") == payload)
    #expect(channel.count(of: "artifacts.file") == 1)
  }

  @Test func cancellingAllWaitersCancelsUnderlyingRPCAndAllowsRetry() async throws {
    let firstGate = AsyncGate()
    let attempts = KettuMutex(0)
    let payload = Data("recovered".utf8)
    let channel = StubArtifactChannel { _, _ in
      let n = attempts.withLock {
        $0 += 1
        return $0
      }
      if n == 1 { try await firstGate.wait() }
      return ["bytes": .bytes(payload)]
    }
    let client = HostClient(channel: channel)

    let caller = Task { try await client.artifactFile("art_1", version: 1, path: "slow.png") }
    await firstGate.waitForEntries(1)
    caller.cancel()

    await #expect(throws: CancellationError.self) { _ = try await caller.value }
    await firstGate.waitForCancellation()
    #expect(firstGate.wasCancelled)

    // A new caller starts a fresh RPC and succeeds.
    #expect(try await client.artifactFile("art_1", version: 1, path: "slow.png") == payload)
    #expect(channel.count(of: "artifacts.file") == 2)
  }

  @Test func neverCachesFailures() async throws {
    let attempts = KettuMutex(0)
    let channel = StubArtifactChannel { method, _ in
      let n = attempts.withLock {
        $0 += 1
        return $0
      }
      if n == 1 { throw HostRequestError(code: "failed", message: "offline") }
      if method == "artifacts.file" { return ["bytes": .bytes(Data("ok".utf8))] }
      return [summaryJSON("art_1")]
    }
    let client = HostClient(channel: channel)

    await #expect(throws: HostRequestError.self) {
      _ = try await client.artifactFile("art_1", version: 1, path: "x.png")
    }
    #expect(try await client.artifactFile("art_1", version: 1, path: "x.png") == Data("ok".utf8))
    #expect(channel.count(of: "artifacts.file") == 2)
  }
}

// MARK: - Memory & disk bounds

@Suite struct ArtifactCacheEviction {
  @Test func evictsLeastRecentlyUsedFilesWhenExceedingMemoryByteAndCountLimits() async throws {
    let channel = StubArtifactChannel { _, params in
      let path = params["path"]?.stringValue ?? ""
      switch path {
      case "huge": return ["bytes": .bytes(Data(repeating: 9, count: 12))]
      default: return ["bytes": .bytes(Data(repeating: 1, count: 4))]
      }
    }
    let cache = ArtifactCache(limits: .init(maxMemoryFileBytes: 10, maxMemoryFileCount: 10))
    let client = HostClient(channel: channel, artifactCache: cache)

    _ = try await client.artifactFile("a", version: 1, path: "first")
    _ = try await client.artifactFile("a", version: 1, path: "second")
    #expect(cache.memoryFileBytes == 8)
    #expect(cache.memoryFileCount == 2)

    // Touch "first" so "second" becomes the least recently used entry.
    _ = try await client.artifactFile("a", version: 1, path: "first")
    #expect(channel.count(of: "artifacts.file") == 2)

    // Adding "third" (4B -> 12B > 10B) evicts "second" and keeps "first" and "third".
    _ = try await client.artifactFile("a", version: 1, path: "third")
    #expect(cache.memoryFileBytes == 8)
    #expect(cache.memoryFileCount == 2)
    #expect(channel.count(of: "artifacts.file") == 3)

    // "first" and "third" are still cached; "second" must be fetched again.
    _ = try await client.artifactFile("a", version: 1, path: "first")
    _ = try await client.artifactFile("a", version: 1, path: "third")
    #expect(channel.count(of: "artifacts.file") == 3)
    _ = try await client.artifactFile("a", version: 1, path: "second")
    #expect(channel.count(of: "artifacts.file") == 4)

    // An oversized single file (> 10B) is returned cleanly without breaking cache bounds.
    let huge = try await client.artifactFile("a", version: 1, path: "huge")
    #expect(huge.count == 12)
    #expect(cache.memoryFileBytes <= 10)
  }

  @Test func respectsMemoryItemCountLimit() async throws {
    let channel = StubArtifactChannel { _, _ in ["bytes": .bytes(Data("x".utf8))] }
    let cache = ArtifactCache(limits: .init(maxMemoryFileBytes: 1024, maxMemoryFileCount: 2))
    let client = HostClient(channel: channel, artifactCache: cache)

    _ = try await client.artifactFile("a", version: 1, path: "1")
    _ = try await client.artifactFile("a", version: 1, path: "2")
    _ = try await client.artifactFile("a", version: 1, path: "3")
    #expect(cache.memoryFileCount == 2)
    #expect(channel.count(of: "artifacts.file") == 3)

    // "2" and "3" stay cached; "1" was evicted.
    _ = try await client.artifactFile("a", version: 1, path: "2")
    _ = try await client.artifactFile("a", version: 1, path: "3")
    #expect(channel.count(of: "artifacts.file") == 3)
    _ = try await client.artifactFile("a", version: 1, path: "1")
    #expect(channel.count(of: "artifacts.file") == 4)
  }

  @Test func persistsImmutableFilesOnDiskEvictsByDiskLimitAndClearsCleanly() async throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "artifact-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }

    let clock = VirtualClock()
    let channel = StubArtifactChannel { _, params in
      let path = params["path"]?.stringValue ?? ""
      return ["bytes": .bytes(Data("\(path)-12345".prefix(6).utf8))]
    }
    let diskFolder = ArtifactCache.diskFolder(for: "host-1", under: root)
    let limits = ArtifactCache.Limits(maxMemoryFileBytes: 1024, maxDiskFileBytes: 12)
    let firstCache = ArtifactCache(limits: limits, diskFolder: diskFolder, now: { clock.now })
    let firstClient = HostClient(channel: channel, artifactCache: firstCache)

    // Store two 6-byte files (total 12B == disk limit).
    let a = try await firstClient.artifactFile("art_1", version: 1, path: "a")
    firstCache.flushDiskNow()
    clock.advance(by: 10)
    let b = try await firstClient.artifactFile("art_1", version: 1, path: "b")
    firstCache.flushDiskNow()
    #expect(channel.count(of: "artifacts.file") == 2)

    // Drop memory (simulating memory warning or app relaunch) and read "a" from disk with 0 RPCs.
    firstCache.clearMemory()
    clock.advance(by: 10)
    let aFromDisk = try await firstClient.artifactFile("art_1", version: 1, path: "a")
    firstCache.flushDiskNow()
    #expect(aFromDisk == a)
    #expect(channel.count(of: "artifacts.file") == 2)

    // Write "c" (6B): disk limit is 12B, so oldest on disk ("b", touched at t+10) is evicted while
    // "a" (touched at t+20) and "c" (t+30) remain.
    clock.advance(by: 10)
    let c = try await firstClient.artifactFile("art_1", version: 1, path: "c")
    firstCache.flushDiskNow()
    #expect(channel.count(of: "artifacts.file") == 3)

    // A brand-new cache instance pointing at the same disk folder reads "a" and "c" without RPCs,
    // while evicted "b" must be fetched again.
    let secondCache = ArtifactCache(limits: limits, diskFolder: diskFolder, now: { clock.now })
    let secondClient = HostClient(channel: channel, artifactCache: secondCache)
    #expect(try await secondClient.artifactFile("art_1", version: 1, path: "a") == a)
    #expect(try await secondClient.artifactFile("art_1", version: 1, path: "c") == c)
    #expect(channel.count(of: "artifacts.file") == 3)
    #expect(try await secondClient.artifactFile("art_1", version: 1, path: "b") == b)
    #expect(channel.count(of: "artifacts.file") == 4)

    // clearAllAndWait removes both memory and disk copies.
    secondCache.clearAllAndWait()
    #expect(!FileManager.default.fileExists(atPath: diskFolder.path))
    #expect(try await secondClient.artifactFile("art_1", version: 1, path: "a") == a)
    #expect(channel.count(of: "artifacts.file") == 5)
  }
}

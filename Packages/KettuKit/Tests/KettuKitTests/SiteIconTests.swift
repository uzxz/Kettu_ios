import Foundation
import Testing

@testable import KettuKit

// The same links the hosts' own rule is tested with.
struct SiteIconTests {
  @Test func sendsOnlyTheHostOfAPublicSite() {
    let cases = [
      "https://expo.dev/blog/device-hub?ref=x#top": "expo.dev",
      "http://docs.expo.dev:8080/": "docs.expo.dev",
      "https://Example.COM./a": "example.com",
    ]
    for (link, site) in cases {
      let url = SiteIcon.serviceURL(for: URL(string: link)!)
      #expect(url?.absoluteString == "https://www.google.com/s2/favicons?domain=\(site)&sz=64", "\(link)")
    }
  }

  @Test func returnsOnlyTheHostForABareRegistrableDomain() {
    let cases = [
      "https://expo.dev/blog/device-hub?ref=x#top": ["expo.dev"],
      "https://Example.COM./a": ["example.com"],
      "https://context7.com/": ["context7.com"],
      "https://example.co.uk/docs": ["example.co.uk"],
      "https://example.com.cn/mcp": ["example.com.cn"],
      "https://example.org.uk/": ["example.org.uk"],
      "https://example.com.au/": ["example.com.au"],
      "https://example.co.jp/": ["example.co.jp"],
    ]
    for (link, expected) in cases {
      let url = URL(string: link)!
      #expect(SiteIcon.sites(of: url) == expected, "\(link)")
      #expect(
        SiteIcon.serviceURLs(for: url).map(\.absoluteString)
          == expected.map { "https://www.google.com/s2/favicons?domain=\($0)&sz=64" },
        "\(link)")
    }
  }

  @Test func addsTheRegistrableDomainAfterASubdomain() {
    let cases: [(String, [String])] = [
      ("https://mcp.context7.com/mcp", ["mcp.context7.com", "context7.com"]),
      ("https://api.githubcopilot.com/mcp/", ["api.githubcopilot.com", "githubcopilot.com"]),
      ("https://mcp.linear.app/sse", ["mcp.linear.app", "linear.app"]),
      ("https://mcp.notion.com/mcp", ["mcp.notion.com", "notion.com"]),
      ("http://docs.expo.dev:8080/", ["docs.expo.dev", "expo.dev"]),
      ("https://MCP.Context7.COM./mcp", ["mcp.context7.com", "context7.com"]),
      ("https://mcp.api.example.co.uk/v1", ["mcp.api.example.co.uk", "example.co.uk"]),
      ("https://mcp.example.org.uk/sse", ["mcp.example.org.uk", "example.org.uk"]),
      ("https://mcp.example.com.cn/mcp", ["mcp.example.com.cn", "example.com.cn"]),
      ("https://a.b.example.com.au/mcp", ["a.b.example.com.au", "example.com.au"]),
      ("https://mcp.example.co.jp/mcp", ["mcp.example.co.jp", "example.co.jp"]),
    ]
    for (link, expected) in cases {
      let url = URL(string: link)!
      #expect(SiteIcon.sites(of: url) == expected, "\(link)")
      #expect(
        SiteIcon.serviceURLs(for: url).map(\.absoluteString)
          == expected.map { "https://www.google.com/s2/favicons?domain=\($0)&sz=64" },
        "\(link)")
    }
  }

  @Test func sendsNothingForAnAddressALocalNameBareSuffixOrCredentials() {
    for link in [
      "https://8.8.8.8/",
      "http://127.0.0.1:8080/mcp",
      "https://[2001:db8::1]/",
      "http://localhost:3000/",
      "http://app.localhost/",
      "http://printer.local/",
      "http://printer.home.arpa/",
      "https://jira.corp/browse/X-1",
      "https://wiki.internal/",
      "http://intranet/",
      "https://co.uk/",
      "https://com.cn/",
      "https://org.uk/",
      "https://com.au/",
      "https://user:secret@expo.dev/",
      "https://user@expo.dev/",
      "https://user:secret@mcp.context7.com/",
    ] {
      let url = URL(string: link)!
      #expect(SiteIcon.site(of: url) == nil, "\(link)")
      #expect(SiteIcon.serviceURL(for: url) == nil, "\(link)")
      #expect(SiteIcon.serviceURLs(for: url).isEmpty, "\(link)")
    }
  }

  @Test func sendsNothingForOtherSchemes() {
    for link in ["file:///etc/hosts", "ftp://expo.dev/", "javascript:alert(1)", "mailto:i@expo.dev"] {
      let url = URL(string: link)!
      #expect(SiteIcon.serviceURL(for: url) == nil, "\(link)")
      #expect(SiteIcon.serviceURLs(for: url).isEmpty, "\(link)")
    }
  }
}

private let samplePNG = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
private let altPNG = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0b])

private final class SiteIconTestClock: Sendable {
  private let current: KettuMutex<Date>

  init(_ start: Date = Date(timeIntervalSince1970: 1_795_737_600)) {
    self.current = KettuMutex(start)
  }

  var now: Date { current.withLock { $0 } }

  func advance(by seconds: TimeInterval) {
    current.withLock { $0 = $0.addingTimeInterval(seconds) }
  }
}

private final class SiteIconCallLog: Sendable {
  private let urls = KettuMutex<[String]>([])

  func append(_ url: URL) {
    urls.withLock { $0.append(url.absoluteString) }
  }

  var recorded: [String] { urls.withLock { $0 } }
}

private actor SiteIconGate {
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var opened = false

  func wait() async {
    if opened { return }
    await withCheckedContinuation { waiters.append($0) }
  }

  func open() {
    opened = true
    let pending = waiters
    waiters.removeAll()
    for waiter in pending { waiter.resume() }
  }
}

private final class SiteIconStubURLProtocol: URLProtocol, @unchecked Sendable {
  enum ResponsePlan: Sendable {
    case http(status: Int, mimeType: String, body: Data)
    case transportError
  }

  static let handler = KettuMutex<(@Sendable (URL) -> ResponsePlan)?>(nil)

  override class func canInit(with request: URLRequest) -> Bool { true }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let plan = Self.handler.withLock({ $0?(url) }) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    switch plan {
    case .http(let status, let mimeType, let body):
      let response = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": mimeType])!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: body)
      client?.urlProtocolDidFinishLoading(self)
    case .transportError:
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
  }

  override func stopLoading() {}
}

private func siteIconScratchFolder() throws -> URL {
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "site-icons-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

@Suite struct SiteIconStoreTests {
  @Test func fallsBackToRegistrableDomainWhenSubdomainAnswersMissing() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      return url.absoluteString.contains("domain=context7.com&") ? .icon(samplePNG) : .missing
    }

    let first = await store.load(for: URL(string: "https://mcp.context7.com/mcp")!)
    #expect(first == samplePNG)
    #expect(
      log.recorded == [
        "https://www.google.com/s2/favicons?domain=mcp.context7.com&sz=64",
        "https://www.google.com/s2/favicons?domain=context7.com&sz=64",
      ])

    // Subsequent loads for the same host hit caches without contacting Google again.
    let second = await store.load(for: URL(string: "https://mcp.context7.com/other")!)
    #expect(second == samplePNG)
    #expect(log.recorded.count == 2)
  }

  @Test func fallsBackAcrossMultiPartPublicSuffixes() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      if url.absoluteString.contains("domain=example.co.uk&")
        || url.absoluteString.contains("domain=example.com.cn&")
      {
        return .icon(samplePNG)
      }
      return .missing
    }

    let uk = await store.load(for: URL(string: "https://mcp.api.example.co.uk/sse")!)
    let cn = await store.load(for: URL(string: "https://mcp.example.com.cn/mcp")!)
    #expect(uk == samplePNG)
    #expect(cn == samplePNG)
    #expect(
      log.recorded == [
        "https://www.google.com/s2/favicons?domain=mcp.api.example.co.uk&sz=64",
        "https://www.google.com/s2/favicons?domain=example.co.uk&sz=64",
        "https://www.google.com/s2/favicons?domain=mcp.example.com.cn&sz=64",
        "https://www.google.com/s2/favicons?domain=example.com.cn&sz=64",
      ])
  }

  @Test func returnsSubdomainIconWithoutRequestingRegistrableDomain() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      return .icon(altPNG)
    }

    let data = await store.load(for: URL(string: "https://api.githubcopilot.com/mcp")!)
    #expect(data == altPNG)
    #expect(log.recorded == ["https://www.google.com/s2/favicons?domain=api.githubcopilot.com&sz=64"])
  }

  @Test func doesNotRepeatRequestForBareRegistrableDomainWhenMissing() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      return .missing
    }

    let data = await store.load(for: URL(string: "https://context7.com/")!)
    #expect(data == nil)
    #expect(log.recorded == ["https://www.google.com/s2/favicons?domain=context7.com&sz=64"])
  }

  @Test func returnsNilAndCachesMissWhenBothSubdomainAndRegistrableDomainFail() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = SiteIconTestClock()
    let log = SiteIconCallLog()
    let rootAvailable = KettuMutex(false)
    let store = SiteIconStore(folder: folder, now: { clock.now }) { url in
      log.append(url)
      if rootAvailable.withLock({ $0 }) && url.absoluteString.contains("domain=noicon.com&") {
        return .icon(samplePNG)
      }
      return .missing
    }

    #expect(await store.load(for: URL(string: "https://mcp.noicon.com/mcp")!) == nil)
    #expect(
      log.recorded == [
        "https://www.google.com/s2/favicons?domain=mcp.noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=noicon.com&sz=64",
      ])

    // Re-asking during the negative cache TTL sends no requests.
    clock.advance(by: 3_600)
    #expect(await store.load(for: URL(string: "https://mcp.noicon.com/mcp")!) == nil)
    #expect(log.recorded.count == 2)

    // Another subdomain tries only itself and skips the negatively cached registrable domain.
    #expect(await store.load(for: URL(string: "https://api.noicon.com/mcp")!) == nil)
    #expect(
      log.recorded == [
        "https://www.google.com/s2/favicons?domain=mcp.noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=api.noicon.com&sz=64",
      ])

    // Once the 1-day negative cache expires, the registrable domain is retried and succeeds.
    rootAvailable.withLock { $0 = true }
    clock.advance(by: SiteIconStore.noneKeptFor)
    #expect(await store.load(for: URL(string: "https://mcp.noicon.com/mcp")!) == samplePNG)
    #expect(
      log.recorded == [
        "https://www.google.com/s2/favicons?domain=mcp.noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=api.noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=mcp.noicon.com&sz=64",
        "https://www.google.com/s2/favicons?domain=noicon.com&sz=64",
      ])
  }

  @Test func backsOffTransientNetworkFailuresWithoutWritingEmptyCacheFiles() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = SiteIconTestClock()
    let log = SiteIconCallLog()
    let online = KettuMutex(false)
    let store = SiteIconStore(folder: folder, now: { clock.now }) { url in
      log.append(url)
      if !online.withLock({ $0 }) { return .unreachable }
      return url.absoluteString.contains("domain=flaky.com&") ? .icon(samplePNG) : .missing
    }

    #expect(await store.load(for: URL(string: "https://mcp.flaky.com/mcp")!) == nil)
    #expect(log.recorded.count == 2)
    // Transient errors must not write 1-day empty sentinel files to disk.
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "mcp.flaky.com").path))
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "flaky.com").path))

    // Within the initial 30s backoff, no requests are sent.
    clock.advance(by: 10)
    #expect(await store.load(for: URL(string: "https://mcp.flaky.com/mcp")!) == nil)
    #expect(log.recorded.count == 2)

    // After 30s, retries run and succeed once online.
    online.withLock { $0 = true }
    clock.advance(by: 25)
    #expect(await store.load(for: URL(string: "https://mcp.flaky.com/mcp")!) == samplePNG)
    #expect(log.recorded.count == 4)
  }

  @Test func reusesFetchedRegistrableDomainAcrossSubdomains() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      return url.absoluteString.contains("domain=githubcopilot.com&") ? .icon(samplePNG) : .missing
    }

    #expect(await store.load(for: URL(string: "https://api.githubcopilot.com/mcp")!) == samplePNG)
    #expect(await store.load(for: URL(string: "https://mcp.githubcopilot.com/mcp")!) == samplePNG)
    #expect(
      log.recorded == [
        "https://www.google.com/s2/favicons?domain=api.githubcopilot.com&sz=64",
        "https://www.google.com/s2/favicons?domain=githubcopilot.com&sz=64",
        "https://www.google.com/s2/favicons?domain=mcp.githubcopilot.com&sz=64",
      ])
  }

  @Test func deduplicatesConcurrentFallbacksToTheSameRegistrableDomain() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let gate = SiteIconGate()
    let rootEntered = SiteIconGate()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      if url.absoluteString.contains("domain=linear.app&") {
        await rootEntered.open()
        await gate.wait()
        return .icon(samplePNG)
      }
      return .missing
    }

    async let first = store.load(for: URL(string: "https://mcp.linear.app/sse")!)
    async let second = store.load(for: URL(string: "https://api.linear.app/sse")!)
    await rootEntered.wait()
    // Give the sibling subdomain a moment to observe and join the in-flight fallback.
    try await Task.sleep(for: .milliseconds(20))
    await gate.open()
    let (a, b) = await (first, second)

    #expect(a == samplePNG)
    #expect(b == samplePNG)
    let rootCalls = log.recorded.filter { $0.contains("domain=linear.app&") }
    #expect(rootCalls.count == 1)
  }

  @Test func fallsBackWhenPreExistingSubdomainDiskCacheHasEmptyMissSentinel() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = SiteIconTestClock()

    // Simulate a pre-upgrade disk cache where the subdomain 404 was persisted as an empty file.
    let subFile = folder.appending(path: "mcp.notion.com")
    try Data().write(to: subFile)
    try FileManager.default.setAttributes([.modificationDate: clock.now], ofItemAtPath: subFile.path)

    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder, now: { clock.now }) { url in
      log.append(url)
      return url.absoluteString.contains("domain=notion.com&") ? .icon(samplePNG) : .missing
    }

    // Subdomain miss comes from disk without requesting Google; fallback fetches notion.com.
    #expect(await store.load(for: URL(string: "https://mcp.notion.com/mcp")!) == samplePNG)
    #expect(log.recorded == ["https://www.google.com/s2/favicons?domain=notion.com&sz=64"])

    // A fresh store instance reads both files from disk without making any network requests.
    let secondLog = SiteIconCallLog()
    let freshStore = SiteIconStore(folder: folder, now: { clock.now }) { url in
      secondLog.append(url)
      return .missing
    }
    #expect(await freshStore.load(for: URL(string: "https://mcp.notion.com/mcp")!) == samplePNG)
    #expect(secondLog.recorded.isEmpty)
  }

  @Test func skipsIPAddressesAndLocalhostWithoutMakingAnyRequest() async throws {
    let folder = try siteIconScratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = SiteIconCallLog()
    let store = SiteIconStore(folder: folder) { url in
      log.append(url)
      return .icon(samplePNG)
    }

    for link in [
      "http://localhost:3000/mcp",
      "http://127.0.0.1:8080/mcp",
      "https://8.8.8.8/mcp",
      "https://[2001:db8::1]/mcp",
      "https://co.uk/",
    ] {
      #expect(await store.load(for: URL(string: link)!) == nil, "\(link)")
    }
    #expect(log.recorded.isEmpty)
  }

  @Test func forgetsCachedMissesAndBackoffOnClear() async throws {
    let clock = SiteIconTestClock()
    let log = SiteIconCallLog()
    let available = KettuMutex(false)
    let store = SiteIconStore(folder: nil, now: { clock.now }) { url in
      log.append(url)
      if available.withLock({ $0 }) && url.absoluteString.contains("domain=notion.com&") {
        return .icon(samplePNG)
      }
      return .missing
    }

    #expect(await store.load(for: URL(string: "https://mcp.notion.com/mcp")!) == nil)
    #expect(log.recorded.count == 2)

    await store.clear()
    available.withLock { $0 = true }
    #expect(await store.load(for: URL(string: "https://mcp.notion.com/mcp")!) == samplePNG)
    #expect(log.recorded.count == 4)
  }

  @Test func urlSessionFetcherClassifiesHttpImageResponsesAndTransportErrors() async {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SiteIconStubURLProtocol.self]
    let session = URLSession(configuration: config)
    let fetcher = SiteIconStore.urlSessionFetcher(session: session, maxBytes: 16, validate: { $0 == samplePNG })

    SiteIconStubURLProtocol.handler.withLock {
      $0 = { url in
        if url.absoluteString.contains("domain=ok.example&") {
          return .http(status: 200, mimeType: "image/png", body: samplePNG)
        }
        if url.absoluteString.contains("domain=notfound.example&") {
          return .http(status: 404, mimeType: "image/png", body: samplePNG)
        }
        if url.absoluteString.contains("domain=text.example&") {
          return .http(status: 200, mimeType: "text/html", body: samplePNG)
        }
        if url.absoluteString.contains("domain=big.example&") {
          return .http(status: 200, mimeType: "image/png", body: Data(repeating: 1, count: 32))
        }
        if url.absoluteString.contains("domain=bad.example&") {
          return .http(status: 200, mimeType: "image/png", body: altPNG)
        }
        return .transportError
      }
    }
    defer { SiteIconStubURLProtocol.handler.withLock { $0 = nil } }

    #expect(
      await fetcher(URL(string: "https://www.google.com/s2/favicons?domain=ok.example&sz=64")!) == .icon(samplePNG))
    #expect(
      await fetcher(URL(string: "https://www.google.com/s2/favicons?domain=notfound.example&sz=64")!) == .missing)
    #expect(await fetcher(URL(string: "https://www.google.com/s2/favicons?domain=text.example&sz=64")!) == .missing)
    #expect(await fetcher(URL(string: "https://www.google.com/s2/favicons?domain=big.example&sz=64")!) == .missing)
    #expect(await fetcher(URL(string: "https://www.google.com/s2/favicons?domain=bad.example&sz=64")!) == .missing)
    #expect(
      await fetcher(URL(string: "https://www.google.com/s2/favicons?domain=offline.example&sz=64")!) == .unreachable)
  }
}

import Foundation
import Testing

@testable import KettuKit

private final class BrowserTabsStubChannel: HostChannel, @unchecked Sendable {
  struct State {
    var handler: @Sendable (String, JSONValue, Int) async throws -> JSONValue
    var calls: [(method: String, params: JSONValue)] = []
  }

  private let state: KettuMutex<State>

  init(handler: @escaping @Sendable (String, JSONValue, Int) async throws -> JSONValue) {
    state = KettuMutex(State(handler: handler))
  }

  var calls: [(method: String, params: JSONValue)] {
    state.withLock { $0.calls }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    let (handler, callNumber) = state.withLock { state in
      state.calls.append((method, params))
      return (state.handler, state.calls.count)
    }
    return try await handler(method, params, callNumber)
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let sampleTabJSON: JSONValue = [
  "id": "t1",
  "url": "https://example.com/docs?q=1#top",
  "title": "Docs",
  "active": true,
  "by": "agent",
  "allowed": true,
]

private let userTabJSON: JSONValue = [
  "id": "tab:user-42_abc",
  "url": "http://localhost:5173/app",
  "title": "Preview App",
  "active": false,
  "by": "user",
  "allowed": false,
]

@Suite struct SessionBrowserTabsTests {
  @Test func decodesTabsNormalizesFieldsAndFormatsMentions() throws {
    let agentTab: SessionBrowserTab = try sampleTabJSON.decode()
    #expect(agentTab.id == "t1")
    #expect(agentTab.url == "https://example.com/docs?q=1#top")
    #expect(agentTab.title == "Docs")
    #expect(agentTab.active == true)
    #expect(agentTab.by == .agent)
    #expect(agentTab.allowed == true)
    #expect(agentTab.displayName == "Docs")
    #expect(agentTab.shortAddress == "example.com/docs?q=1#top")
    #expect(agentTab.subtitle == "example.com/docs?q=1#top")
    #expect(agentTab.mention == "page:t1")
    #expect(agentTab.mentionToken == "@page:t1")
    #expect(agentTab.ref == .page(tabId: "t1", name: "Docs"))
    #expect(agentTab.webURL?.absoluteString == "https://example.com/docs?q=1#top")

    let userTab: SessionBrowserTab = try userTabJSON.decode()
    #expect(userTab.by == .user)
    #expect(userTab.allowed == false)
    #expect(userTab.shortId == "user42ab")
    #expect(userTab.mention == "page:user42ab")
    #expect(userTab.mentionToken == "@page:user42ab")
    #expect(userTab.shortAddress == "localhost:5173/app")
    #expect(userTab.subtitle == "localhost:5173/app")

    // Empty title and bare root slash normalize cleanly; unknown opener decodes leniently.
    let untitledJSON: JSONValue = [
      "id": "t-blank",
      "url": "https://kettu.sh/",
      "title": "",
      "active": false,
      "by": "automation",
      "allowed": true,
    ]
    let untitled: SessionBrowserTab = try untitledJSON.decode()
    #expect(untitled.title == nil)
    #expect(untitled.displayName == "https://kettu.sh/")
    #expect(untitled.shortAddress == "kettu.sh")
    #expect(untitled.subtitle == "kettu.sh")
    #expect(untitled.by == .other)

    // Tab with neither title nor url falls back to its id and has no subtitle or webURL.
    let bareJSON: JSONValue = [
      "id": "t-new",
      "url": nil,
      "title": nil,
      "active": false,
      "by": "user",
      "allowed": false,
    ]
    let bare: SessionBrowserTab = try bareJSON.decode()
    #expect(bare.displayName == "t-new")
    #expect(bare.shortAddress == nil)
    #expect(bare.subtitle == nil)
    #expect(bare.webURL == nil)

    // IPv6 host keeps brackets and non-default port; default ports omit `:443` / `:80`.
    #expect(SessionBrowserTab.formatAddress("http://[::1]:5173/app") == "[::1]:5173/app")
    #expect(SessionBrowserTab.formatAddress("https://example.com:443/") == "example.com")
    #expect(SessionBrowserTab.formatAddress("javascript:alert(1)") == nil)
  }

  @Test func matchesComposerQueriesByTitleUrlTokenAndKeywords() throws {
    let tab: SessionBrowserTab = try userTabJSON.decode()
    #expect(tab.matches(""))
    #expect(tab.matches("  "))
    #expect(tab.matches("preview"))
    #expect(tab.matches("5173"))
    #expect(tab.matches("page:user42ab"))
    #expect(tab.matches("browser"))
    #expect(tab.matches("tab"))
    #expect(!tab.matches("nomatch"))
  }

  @Test func decodesBrowserTabsEventsAndSkipsMalformedItems() {
    let validEvent: JSONValue = [
      "type": "browser.tabs",
      "sessionId": "s1",
      "tabs": [
        sampleTabJSON,
        ["id": "", "url": nil, "title": nil, "active": false, "by": "agent", "allowed": true],
        ["bad": true],
        userTabJSON,
      ],
    ]
    let parsed = SessionBrowserTab.event(validEvent)
    #expect(parsed?.sessionId == "s1")
    #expect(parsed?.tabs.map(\.id) == ["t1", "tab:user-42_abc"])

    let clearEvent: JSONValue = ["type": "browser.tabs", "sessionId": "s1", "tabs": []]
    let cleared = SessionBrowserTab.event(clearEvent)
    #expect(cleared?.sessionId == "s1")
    #expect(cleared?.tabs.isEmpty == true)

    #expect(SessionBrowserTab.event(["type": "session.viewers", "sessionId": "s1", "viewers": []]) == nil)
    #expect(SessionBrowserTab.event(["type": "browser.tabs", "sessionId": "", "tabs": []]) == nil)
  }

  @Test @MainActor func loadsViaRpcAndHandlesLiveEventsAndCleanup() async throws {
    let channel = BrowserTabsStubChannel { method, params, _ in
      #expect(method == "browser.tabs")
      #expect(params["sessionId"]?.stringValue == "s1")
      return ["tabs": [sampleTabJSON]]
    }
    let client = HostClient(channel: channel)
    let store = SessionBrowserTabs()

    let loaded = await store.load("s1", using: client)
    #expect(loaded.map(\.id) == ["t1"])
    #expect(store.tabs(for: "s1").map(\.id) == ["t1"])
    #expect(channel.calls.count == 1)

    // `ensureLoaded` does not re-query once synced on the current connection.
    await store.ensureLoaded("s1", using: client)
    #expect(channel.calls.count == 1)

    // Live `browser.tabs` event replaces tabs for that session; empty list clears it.
    #expect(store.handleEvent(["type": "browser.tabs", "sessionId": "s1", "tabs": [userTabJSON]]) == true)
    #expect(store.tabs(for: "s1").map(\.id) == ["tab:user-42_abc"])
    #expect(store.matching("5173", for: "s1").map(\.id) == ["tab:user-42_abc"])

    #expect(store.handleEvent(["type": "browser.tabs", "sessionId": "s1", "tabs": []]) == true)
    #expect(store.tabs(for: "s1").isEmpty)
    #expect(store.bySession["s1"] == nil)

    // Session removal clears only that session.
    #expect(store.handleEvent(["type": "browser.tabs", "sessionId": "s1", "tabs": [sampleTabJSON]]) == true)
    #expect(store.handleEvent(["type": "browser.tabs", "sessionId": "s2", "tabs": [userTabJSON]]) == true)
    store.forget("s1")
    #expect(store.tabs(for: "s1").isEmpty)
    #expect(store.tabs(for: "s2").map(\.id) == ["tab:user-42_abc"])

    // Disconnect clears every session.
    store.clear()
    #expect(store.bySession.isEmpty)
  }

  @Test @MainActor func degradesGracefullyOnOlderHostUntilReconnect() async {
    let shouldFail = KettuMutex(true)
    let channel = BrowserTabsStubChannel { _, _, _ in
      if shouldFail.withLock({ $0 }) {
        throw HostRequestError(code: "unknown_method", message: "Unknown method: browser.tabs")
      }
      return ["tabs": [sampleTabJSON]]
    }
    let client = HostClient(channel: channel)
    let store = SessionBrowserTabs()

    #expect(await store.load("s-old", using: client).isEmpty)
    #expect(channel.calls.count == 1)

    // Subsequent calls on the same connection skip hitting the older host again.
    #expect(await store.load("s-old", using: client).isEmpty)
    await store.ensureLoaded("s-other", using: client)
    #expect(channel.calls.count == 1)

    // Clearing state on reconnect re-enables `browser.tabs` (e.g. after a host upgrade).
    shouldFail.withLock { $0 = false }
    store.clear()
    let refreshed = await store.load("s-old", using: client)
    #expect(refreshed.map(\.id) == ["t1"])
    #expect(channel.calls.count == 2)
  }

  @Test @MainActor func coalescesConcurrentLoadsAndDoesNotClobberNewerLiveEvents() async {
    let gate = AsyncStream<Void>.makeStream()
    let channel = BrowserTabsStubChannel { _, _, _ in
      for await _ in gate.stream { break }
      return ["tabs": [sampleTabJSON]]
    }
    let client = HostClient(channel: channel)
    let store = SessionBrowserTabs()

    async let first = store.load("s1", using: client)
    async let second = store.load("s1", using: client)

    // Wait briefly until the single RPC is registered, then deliver a newer live event clearing tabs.
    while channel.calls.isEmpty {
      await Task.yield()
    }
    #expect(channel.calls.count == 1)
    #expect(store.handleEvent(["type": "browser.tabs", "sessionId": "s1", "tabs": []]) == true)

    gate.continuation.yield(())
    gate.continuation.finish()

    let (resultA, resultB) = await (first, second)
    #expect(channel.calls.count == 1)
    #expect(resultA.isEmpty)
    #expect(resultB.isEmpty)
    #expect(store.tabs(for: "s1").isEmpty)
  }

  @Test @MainActor func transientErrorsKeepExistingTabsAndDoNotMarkHostUnsupported() async {
    let channel = BrowserTabsStubChannel { _, _, call in
      if call == 1 {
        throw HostRequestError(code: "timeout", message: "Timed out")
      }
      return ["tabs": [userTabJSON]]
    }
    let client = HostClient(channel: channel)
    let store = SessionBrowserTabs()

    #expect(store.handleEvent(["type": "browser.tabs", "sessionId": "s1", "tabs": [sampleTabJSON]]) == true)
    let afterFailure = await store.load("s1", using: client)
    #expect(afterFailure.map(\.id) == ["t1"])
    #expect(store.tabs(for: "s1").map(\.id) == ["t1"])

    let afterRecovery = await store.load("s1", using: client)
    #expect(afterRecovery.map(\.id) == ["tab:user-42_abc"])
    #expect(channel.calls.count == 2)
  }
}

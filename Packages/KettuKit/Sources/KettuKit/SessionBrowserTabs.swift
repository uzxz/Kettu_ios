import Foundation
import Perception

/// A session's browser tab reported by a desktop window to the owning agent host so paired
/// devices can list and reference it.
public struct SessionBrowserTab: Codable, Hashable, Sendable, Identifiable {
  /// Who opened the tab: the session's agent or the user.
  public enum Opener: String, Codable, Hashable, Sendable {
    case agent
    case user
    /// A value a newer host may report.
    case other

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .other)
    }
  }

  public var id: String
  public var url: String?
  public var title: String?
  /// Whether this tab is currently selected in the desktop browser pane.
  public var active: Bool
  /// Who opened the tab: the agent or the user.
  public var by: Opener
  /// For a user-opened tab, whether the session's agent is allowed to use it.
  public var allowed: Bool

  public init(
    id: String,
    url: String? = nil,
    title: String? = nil,
    active: Bool = false,
    by: Opener = .agent,
    allowed: Bool = true
  ) {
    self.id = id
    self.url = url
    self.title = title
    self.active = active
    self.by = by
    self.allowed = allowed
  }

  enum CodingKeys: String, CodingKey {
    case id, url, title, active, by, allowed
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let id = try container.decode(String.self, forKey: .id)
    guard !id.isEmpty else {
      throw DecodingError.dataCorruptedError(
        forKey: .id, in: container, debugDescription: "Browser tab id must not be empty.")
    }
    let rawUrl = try container.decodeIfPresent(String.self, forKey: .url)
    let rawTitle = try container.decodeIfPresent(String.self, forKey: .title)
    self.id = id
    self.url = rawUrl.flatMap { $0.isEmpty ? nil : $0 }
    self.title = rawTitle.flatMap { $0.isEmpty ? nil : $0 }
    self.active = try container.decode(Bool.self, forKey: .active)
    self.by = try container.decode(Opener.self, forKey: .by)
    self.allowed = try container.decode(Bool.self, forKey: .allowed)
  }

  /// Primary label shown for the tab: non-empty title, else URL, else its id.
  public var displayName: String {
    if let title, !title.isEmpty { return title }
    if let url, !url.isEmpty { return url }
    return id
  }

  /// Parsed HTTP/HTTPS URL when `url` is a valid web address.
  public var webURL: URL? {
    guard let url, !url.isEmpty,
      let components = URLComponents(string: url),
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = components.percentEncodedHost, !host.isEmpty,
      let parsed = URL(string: url)
    else { return nil }
    return parsed
  }

  /// Compact address without scheme (e.g. "localhost:5173/app").
  public var shortAddress: String? {
    guard let url, !url.isEmpty else { return nil }
    return Self.formatAddress(url)
  }

  /// Secondary line shown beside or under `displayName` when it adds information beyond the title.
  public var subtitle: String? {
    guard let address = shortAddress ?? url, !address.isEmpty, address != displayName else { return nil }
    return address
  }

  /// Short alphanumeric identifier segment used in `@page:<shortId>` tokens.
  public var shortId: String {
    Self.shortId(for: id)
  }

  /// Mention word without its leading `@`, e.g. `page:t1`.
  public var mention: String {
    "page:\(shortId)"
  }

  /// Full mention token inserted into a prompt, e.g. `@page:t1`.
  public var mentionToken: String {
    "@\(mention)"
  }

  /// Prompt reference carried alongside `mentionToken` so the host shares the tab with the agent.
  public var ref: ContentRef {
    .page(tabId: id, name: displayName)
  }

  /// Whether this tab matches a composer `@` mention query by title, URL, mention token, or keywords.
  public func matches(_ query: String) -> Bool {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return true }
    let haystack = "\(displayName)\n\(url ?? "")\n\(mention)\npage browser tab".lowercased()
    return haystack.contains(needle)
  }

  /// Extracts the compact surface token identifier: substring after the last `:`, ASCII
  /// alphanumerics only, up to 8 characters.
  public static func shortId(for id: String) -> String {
    let tail: Substring
    if let colon = id.lastIndex(of: ":") {
      tail = id[id.index(after: colon)...]
    } else {
      tail = id[...]
    }
    return String(tail.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
  }

  /// Formats an HTTP/HTTPS URL without its scheme and without a bare trailing `/`.
  public static func formatAddress(_ raw: String) -> String? {
    guard let components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let rawHost = components.percentEncodedHost, !rawHost.isEmpty
    else { return nil }
    let host = rawHost.contains(":") && !rawHost.hasPrefix("[") ? "[\(rawHost)]" : rawHost
    var authority = host
    if let port = components.port {
      let defaultPort = (scheme == "http" && port == 80) || (scheme == "https" && port == 443)
      if !defaultPort { authority += ":\(port)" }
    }
    let path = components.percentEncodedPath
    let query = components.percentEncodedQuery.map { "?\($0)" } ?? ""
    let fragment = components.percentEncodedFragment.map { "#\($0)" } ?? ""
    let rest = "\(path)\(query)\(fragment)"
    if rest.isEmpty || rest == "/" {
      return authority
    }
    return authority + rest
  }

  /// Decodes a `browser.tabs` watched-session event, or returns nil for any other event.
  public static func event(_ json: JSONValue) -> (sessionId: String, tabs: [SessionBrowserTab])? {
    guard json["type"]?.stringValue == "browser.tabs",
      let sessionId = json["sessionId"]?.stringValue, !sessionId.isEmpty,
      case .array(let list) = json["tabs"]
    else { return nil }
    let tabs = list.compactMap { try? $0.decode(as: SessionBrowserTab.self) }
    return (sessionId, tabs)
  }
}

extension HostClient {
  /// Lists a session's open browser tabs reported to the host by a desktop window.
  /// Older hosts that do not implement `browser.tabs` throw `HostRequestError` with
  /// `code == "unknown_method"`.
  public func browserTabs(_ sessionId: String) async throws -> [SessionBrowserTab] {
    let result = try await channel.request("browser.tabs", ["sessionId": .string(sessionId)])
    guard case .array(let list) = result["tabs"] else { return [] }
    return list.compactMap { try? $0.decode(as: SessionBrowserTab.self) }
  }
}

/// Tracks reported desktop browser tabs per session for one host connection:
/// applies live `browser.tabs` watched-session events, coalesces on-demand `browser.tabs` RPC
/// reads, gracefully falls back to an empty list on older hosts (`unknown_method`), and clears
/// state on disconnect, reconnect, or session removal.
@Perceptible
@MainActor
public final class SessionBrowserTabs {
  private struct InFlightLoad {
    let token: UInt64
    let task: Task<[SessionBrowserTab], Never>
  }

  /// Reported browser tabs keyed by session id; empty sessions are omitted.
  public private(set) var bySession: [String: [SessionBrowserTab]] = [:]

  /// Sessions that have already been synced from the host during the current connection.
  @PerceptionIgnored private var synced: Set<String> = []
  /// Whether the host answered `browser.tabs` with `unknown_method` on the current connection.
  @PerceptionIgnored private var unsupported = false
  /// Monotonic connection generation invalidating responses from a prior connection.
  @PerceptionIgnored private var connectionGeneration: UInt64 = 0
  /// Monotonic request identifier for cleaning up `inFlight` entries safely.
  @PerceptionIgnored private var nextRequestToken: UInt64 = 0
  /// Concurrent `browser.tabs` reads per session, deduplicated.
  @PerceptionIgnored private var inFlight: [String: InFlightLoad] = [:]
  /// Per-session revision bumped on live events or `forget` so stale RPC answers never overwrite
  /// newer live `browser.tabs` events that arrived while the RPC was in flight.
  @PerceptionIgnored private var sessionRevision: [String: UInt64] = [:]

  public init() {}

  /// Current reported browser tabs for `sessionId`.
  public func tabs(for sessionId: String) -> [SessionBrowserTab] {
    bySession[sessionId] ?? []
  }

  /// Matching tabs for a composer `@` mention query.
  public func matching(_ query: String, for sessionId: String) -> [SessionBrowserTab] {
    tabs(for: sessionId).filter { $0.matches(query) }
  }

  /// Applies a session's reported tabs from a live `browser.tabs` event.
  public func receive(_ tabs: [SessionBrowserTab], for sessionId: String) {
    sessionRevision[sessionId, default: 0] &+= 1
    apply(tabs, for: sessionId)
  }

  /// Applies a raw host event JSON when it is `browser.tabs`; returns true if handled.
  @discardableResult
  public func handleEvent(_ json: JSONValue) -> Bool {
    guard let (sessionId, tabs) = SessionBrowserTab.event(json) else { return false }
    receive(tabs, for: sessionId)
    return true
  }

  /// Drops cached tabs for a removed session.
  public func forget(_ sessionId: String) {
    sessionRevision[sessionId, default: 0] &+= 1
    synced.remove(sessionId)
    inFlight.removeValue(forKey: sessionId)?.task.cancel()
    if bySession[sessionId] != nil {
      bySession.removeValue(forKey: sessionId)
    }
  }

  /// Clears cached tabs and connection-scoped sync/unsupported markers after a disconnect or reconnect.
  public func clear() {
    connectionGeneration &+= 1
    unsupported = false
    synced.removeAll()
    sessionRevision.removeAll()
    let pending = inFlight.values
    inFlight.removeAll()
    for entry in pending { entry.task.cancel() }
    if !bySession.isEmpty {
      bySession = [:]
    }
  }

  /// Loads `sessionId`'s reported tabs once per connection when not yet synced.
  public func ensureLoaded(_ sessionId: String, using client: HostClient) async {
    guard !unsupported, !synced.contains(sessionId) else { return }
    _ = await load(sessionId, using: client)
  }

  /// Fetches `sessionId`'s current reported tabs from the host, coalescing concurrent reads.
  /// Gracefully returns an empty list when talking to an older host without `browser.tabs`.
  @discardableResult
  public func load(_ sessionId: String, using client: HostClient) async -> [SessionBrowserTab] {
    guard !unsupported else { return [] }
    if let existing = inFlight[sessionId] {
      return await existing.task.value
    }
    let generation = connectionGeneration
    let revisionAtStart = sessionRevision[sessionId, default: 0]
    nextRequestToken &+= 1
    let token = nextRequestToken
    let task = Task { @MainActor [weak self] () -> [SessionBrowserTab] in
      guard let self else { return [] }
      do {
        let fetched = try await client.browserTabs(sessionId)
        guard !Task.isCancelled, self.connectionGeneration == generation else { return [] }
        if self.sessionRevision[sessionId, default: 0] == revisionAtStart {
          self.apply(fetched, for: sessionId)
          return fetched
        }
        return self.tabs(for: sessionId)
      } catch let error as HostRequestError where error.unknownMethod {
        guard !Task.isCancelled, self.connectionGeneration == generation else { return [] }
        self.unsupported = true
        self.apply([], for: sessionId)
        return []
      } catch {
        guard !Task.isCancelled, self.connectionGeneration == generation else { return [] }
        return self.tabs(for: sessionId)
      }
    }
    inFlight[sessionId] = InFlightLoad(token: token, task: task)
    let result = await task.value
    if connectionGeneration == generation, inFlight[sessionId]?.token == token {
      inFlight.removeValue(forKey: sessionId)
    }
    return result
  }

  private func apply(_ tabs: [SessionBrowserTab], for sessionId: String) {
    synced.insert(sessionId)
    if tabs.isEmpty {
      if bySession[sessionId] != nil {
        bySession.removeValue(forKey: sessionId)
      }
      return
    }
    if bySession[sessionId] != tabs {
      bySession[sessionId] = tabs
    }
  }
}

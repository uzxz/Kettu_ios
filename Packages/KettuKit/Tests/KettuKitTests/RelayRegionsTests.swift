import CryptoKit
import Foundation
import Security
import Testing

@testable import KettuKit

/// The region list, channel, report and relay token vectors of the hosts' `relay-vectors.json`.
struct RegionVectors: Decodable {
  struct Key: Decodable {
    var id: String
    var publicKey: String
  }
  struct Region: Decodable {
    var id: String
    var name: String
    var url: String
    var pin: String?
    var state: String
  }
  struct Payload: Decodable {
    var serial: Int
    var regions: [Region]
  }
  struct Rules: Decodable {
    var signed: JSONValue
    var kept: [String]
  }
  struct Refused: Decodable {
    var unknownKey: JSONValue
    var tampered: JSONValue
    var badSignature: JSONValue
  }
  struct Regions: Decodable {
    var key: Key
    var main: String
    var signed: JSONValue
    var list: Payload
    var lowerSerial: JSONValue
    var regionRules: Rules
    var refused: Refused
  }
  struct Messages: Decodable {
    var valid: [JSONValue]
    var invalid: [JSONValue]
  }
  struct Channel: Decodable {
    var feature: String
    var regions: Messages
    var prefer: Messages
  }
  struct Report: Decodable {
    var rtts: [Int]
    var body: JSONValue
  }
  struct Token: Decodable {
    var answer: JSONValue
  }
  var regions: Regions
  var channel: Channel
  var report: Report
  var relayToken: Token

  static let file: RegionVectors? = try? JSONDecoder().decode(RegionVectors.self, from: resource("relay-vectors"))

  var keys: [String: String] { [regions.key.id: regions.key.publicKey] }
  var signed: SignedRegionList { SignedRegionList(json: regions.signed)! }
}

@Suite struct RegionLists {
  @Test func verifiesTheSignedList() throws {
    let file = try #require(RegionVectors.file)
    let list = try #require(RelayRegions.verify(file.signed, main: file.regions.main, keys: file.keys))
    #expect(list.serial == file.regions.list.serial)
    #expect(list.regions.map(\.id) == file.regions.list.regions.map(\.id))
    #expect(list.regions.map(\.name) == file.regions.list.regions.map(\.name))
    #expect(list.regions.map(\.origin) == file.regions.list.regions.map(\.url))
    #expect(list.regions.map(\.pin) == file.regions.list.regions.map(\.pin))
    #expect(list.regions.map(\.state.rawValue) == file.regions.list.regions.map(\.state))
    // The built-in keys did not sign it.
    #expect(RelayRegions.verify(file.signed, main: file.regions.main) == nil)
  }

  @Test func refusesAListOfAnUnknownKeyOrWithABadSignature() throws {
    let file = try #require(RegionVectors.file)
    for refused in [file.regions.refused.unknownKey, file.regions.refused.tampered, file.regions.refused.badSignature] {
      let signed = try #require(SignedRegionList(json: refused))
      #expect(RelayRegions.verify(signed, main: file.regions.main, keys: file.keys) == nil)
    }
    #expect(SignedRegionList(json: ["key": "t1", "payload": "!", "signature": "x"]) == nil)
  }

  @Test func keepsOnlyTheRegionsTheRulesAllow() throws {
    let file = try #require(RegionVectors.file)
    let signed = try #require(SignedRegionList(json: file.regions.regionRules.signed))
    let list = try #require(RelayRegions.verify(signed, main: file.regions.main, keys: file.keys))
    #expect(list.regions.map(\.id) == file.regions.regionRules.kept)
  }

  @Test func takesDevelopmentKeysOnlyForAnotherRelay() throws {
    let file = try #require(RegionVectors.file)
    let extra = "t1=\(file.regions.key.publicKey),bad=xyz"
    #expect(
      RelayRegions.keys(main: "http://relay.kettu.localhost:8798", extra: extra)["t1"] == file.regions.key.publicKey)
    #expect(RelayRegions.keys(main: "http://relay.kettu.localhost:8798", extra: extra)["bad"] == nil)
    #expect(RelayRegions.keys(main: Relay.main, extra: extra) == RelayRegions.keys)
    #expect(RelayRegions.keys(main: "https://RELAY.kettu.sh.", extra: extra)["t1"] == nil)
  }

  @Test func readsTheChannelMessages() throws {
    let file = try #require(RegionVectors.file)
    #expect(file.channel.feature == RelayRegions.channelFeature)
    for valid in file.channel.regions.valid { #expect(RelayRegionsMessage(json: valid) != nil) }
    for invalid in file.channel.regions.invalid { #expect(RelayRegionsMessage(json: invalid) == nil) }
    let first = try #require(RelayRegionsMessage(json: file.channel.regions.valid[0]))
    #expect(first.regions.map(\.id) == ["main", "hk-1", "sh-1"])
    #expect(first.regions.map(\.rtt) == [182, 41, nil])
    let prefer = file.channel.prefer.valid[0]
    guard case .array(let listed)? = prefer["regions"] else {
      Issue.record("No regions")
      return
    }
    let ids = listed.compactMap(\.stringValue)
    #expect(RelayRegions.preferMessage(ids, list: try #require(SignedRegionList(json: prefer["list"]))) == prefer)
  }

  @Test func ranksTheHostsRegionsByTheWholePath() throws {
    let file = try #require(RegionVectors.file)
    let list = try #require(RelayRegions.verify(file.signed, main: file.regions.main, keys: file.keys))
    let message = try #require(RelayRegionsMessage(json: file.channel.regions.valid[0]))
    let legs = message.regions.map { HostLegRegion(region: list.region(id: $0.id)!, hostRtt: $0.rtt) }
    let device = ["main": 20, "hk-1": 30, "sh-1": 10]
    // hk-1 71 ms, main 202 ms; sh-1's host leg is not known yet.
    #expect(RelayRegions.rank(legs) { device[$0.id] }.map(\.id) == ["hk-1", "main", "sh-1"])
    // Without this device's leg the host's order stands.
    #expect(RelayRegions.rank(legs) { _ in nil }.map(\.id) == ["main", "hk-1", "sh-1"])
    // The fastest two active regions by this device's own leg: Tokyo is only probed.
    #expect(
      RelayRegions.fastest(list) { ["tyo-2": 1, "sh-1": 10, "main": 20, "hk-1": 30][$0.id] } == ["sh-1", "main"])
  }

  @Test func reportsTheDayBeforeByNearestRank() throws {
    let file = try #require(RegionVectors.file)
    let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 12)))
    var stats = RelayStats()
    for rtt in file.report.rtts { stats.sample("hk-1", rtt: rtt, at: day) }
    for _ in 0..<12 { stats.connected("hk-1", ok: true, at: day) }
    stats.connected("hk-1", ok: false, at: day)
    for _ in 0..<3 { stats.connected("sh-1", ok: false, at: day) }
    #expect(stats.due(at: day) == nil)
    let next = day.addingTimeInterval(86_400)
    guard case .object(var body)? = stats.due(at: next), case .object(var expected) = file.report.body else {
      Issue.record("No report")
      return
    }
    #expect(body.removeValue(forKey: "app") == "ios")
    expected["app"] = nil
    #expect(body == expected)
    stats.sent("2026-11-14", at: next)
    #expect(stats.due(at: next) == nil)
    // A day not reported by the day after is dropped.
    stats.sample("hk-1", rtt: 40, at: next)
    #expect(stats.due(at: next.addingTimeInterval(3 * 86_400)) == nil)
  }

  @Test func readsTheRelayTokenTheAccountServiceGives() async throws {
    let file = try #require(RegionVectors.file)
    let answer = try JSONEncoder().encode(file.relayToken.answer)
    let asked = KettuMutex<URLRequest?>(nil)
    let service = AccountService(
      base: URL(string: "https://www.kettu.test")!,
      fetch: { request in
        asked.withLock { $0 = request }
        return (answer, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      })
    let token = try await service.relayToken("access")
    #expect(token.token == file.relayToken.answer["token"]?.stringValue)
    #expect(token.expiresAt == Date(timeIntervalSince1970: 1_763_203_600))
    let request = try #require(asked.withLock { $0 })
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://www.kettu.test/api/v1/relay/token")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
  }
}

@Suite struct RegionPins {
  /// A P-256 certificate as an IP node makes its own, and its pin.
  private let ecCertificate =
    "MIIBajCCARCgAwIBAgIUR3RirNKb8ET5p1v7elbqSOSLWgswCgYIKoZIzj0EAwIwGzEZMBcGA1UEAwwQS2V0dHUgcmVsYXkgbm9k"
    + "ZTAeFw0yNjExMTUxMzMyMjdaFw00NjExMTAxMzMyMjdaMBsxGTAXBgNVBAMMEEtldHR1IHJlbGF5IG5vZGUwWTATBgcqhkjOPQIB"
    + "BggqhkjOPQMBBwNCAARX0VNkxJgtWEAwoIKYOEgkloHEPegWLm6qUhQQ4wdod2WHy1R7pzC0ilg3AnaE6+1KsilHkuqxFI0r5SHf"
    + "m6KBozIwMDAdBgNVHQ4EFgQUMqk2ZVzwN0EiWNbOPm/PFyk6ysYwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNIADBFAiB4"
    + "kD2/XrI1+Az4VEmcG4DFrXZeW8URRA81GcNFDCmAAgIhAMNsTCY4W2pR8FZuGbaOBUzmPSJakreh5wyCUdL2JhXf"
  private let ecPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
  /// An RSA certificate, and its pin.
  private let rsaCertificate =
    "MIIC9jCCAd6gAwIBAgIUEz71UCcGg1zGDb3afZrlkOPn1LowDQYJKoZIhvcNAQELBQAwGzEZMBcGA1UEAwwQS2V0dHUgcmVsYXkg"
    + "bm9kZTAeFw0yNjExMTUxMzMyMzNaFw00NjExMTAxMzMyMzNaMBsxGTAXBgNVBAMMEEtldHR1IHJlbGF5IG5vZGUwggEiMA0GCSqG"
    + "SIb3DQEBAQUAA4IBDwAwggEKAoIBAQCx3u5STx961oxw2vQnL9jKO60NfFJ0J4CMnOmEjk3LZVWFZBxFK5D48V5DvYXiMkMDnMtz"
    + "hMuia5JvsVJYF0ROPCxkAKl5oSSZTnBz04wYwtIlOTkVVyTFTkCeI7xwYaG8uKD5rPoWMB08dR915mQ+Ztk0xikbfZeAtrBH5YYS"
    + "YBccsYQCBh7q5x/SiCSwOHAowBrP0mSP07hl05xp5XI1c6H9b0X37oiWkQorevF4ewN5X0xcuwWrqOAhO52ElbxjQsDYsfIVOyFd"
    + "o09TBOhhqcev8VNceH0LF6ofvd5HJL/aN2YRwVxp6PYbIvlCb3JPJlBRD9J3sBlNJRbPzzMRAgMBAAGjMjAwMB0GA1UdDgQWBBS3"
    + "it80u4UL0Rgcgp7+D8xiyh3vKDAPBgNVHRMBAf8EBTADAQH/MA0GCSqGSIb3DQEBCwUAA4IBAQCAKvjmaNZNpzDdd7vhqttbDoWj"
    + "KZSLKVqpkwTbvi7KujO+N9v4fPMEJCjYqhVy4am3feXdjfnzc7naS1Ym7rsDID/TvoW6//DezspMjBaRgw5s6Sd0WHf8zMLdJiXs"
    + "VdlOZKmlTJzcZBKFfKvf4SQWigQD/0G0dK2aIcTbJivhUGgGb7RKSnlbQPG3eJfWenZP5fZTto1suAFOjiS2X4/GgABcr/PT8fSL"
    + "GBc63bZQll2FYdu5NC//i6eYOl2mlgEYC9yh3hY47+zsm4LOQRBPsS57Z35rQYcs1AbxUp2cALo4c9HCIU23ORU8RpkQ+Kp5ZAIl"
    + "PrA+FpRkzaRiFOe5"
  private let rsaPin = "ICX3hxxskjDXTtoUMWa_cpF12ZYZG1yUoNKLnFcqsfY"

  private func certificate(_ base64: String) throws -> SecCertificate {
    let der = try #require(Data(base64Encoded: base64))
    return try #require(SecCertificateCreateWithData(nil, der as CFData))
  }

  private func trust(_ certificate: SecCertificate) throws -> SecTrust {
    var trust: SecTrust?
    #expect(SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, nil), &trust) == errSecSuccess)
    return try #require(trust)
  }

  @Test func pinsTheCertificatesPublicKey() throws {
    let ec = try #require(Data(base64Encoded: ecCertificate))
    let rsa = try #require(Data(base64Encoded: rsaCertificate))
    #expect(RelayPin.pin(certificate: ec) == ecPin)
    #expect(RelayPin.pin(certificate: rsa) == rsaPin)
    #expect(RelayPin.pin(certificate: Data([0x30, 0x03, 0x02, 0x01])) == nil)
    #expect(RelayPin.pin(certificate: Data()) == nil)
  }

  @Test func takesOnlyTheServerWithThePinnedKey() throws {
    let ec = try trust(try certificate(ecCertificate))
    #expect(RelayPin.matches(ec, pin: ecPin))
    #expect(!RelayPin.matches(ec, pin: rsaPin))
    #expect(!RelayPin.matches(try trust(try certificate(rsaCertificate)), pin: ecPin))
  }

  @Test func parsesPinnedTargetsForIPv4AndIPv6() {
    let v4 = RelayPin.pinnedTarget(origin: "https://203.0.113.7:24443")
    #expect(v4?.host == "203.0.113.7")
    #expect(v4?.port.rawValue == 24443)
    #expect(v4?.hostHeader == "203.0.113.7:24443")

    let v6 = RelayPin.pinnedTarget(origin: "https://[2001:db8::1]:8443")
    #expect(v6?.host == "2001:db8::1")
    #expect(v6?.port.rawValue == 8443)
    #expect(v6?.hostHeader == "[2001:db8::1]:8443")

    // 非 https 协议不允许使用裸 IP 指纹直连。
    #expect(RelayPin.pinnedTarget(origin: "http://203.0.113.7:24443") == nil)
    #expect(RelayPin.pinnedTarget(origin: "not-a-url") == nil)
  }

  @Test func parsesHTTPResponseHeadsForKeepAlivePing() {
    let incomplete = Data("HTTP/1.1 204 No Content\r\nCache-Control: no-store\r\n".utf8)
    #expect(parsePinnedHTTPResponseHead(incomplete) == nil)

    let noContent = Data("HTTP/1.1 204 No Content\r\nCache-Control: no-store\r\n\r\n".utf8)
    #expect(
      parsePinnedHTTPResponseHead(noContent)
        == PinnedHTTPResponseHead(statusCode: 204, contentLength: 0, bodyStartOffset: noContent.count))

    let withBody = Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello".utf8)
    let head = parsePinnedHTTPResponseHead(withBody)
    #expect(head?.statusCode == 200)
    #expect(head?.contentLength == 5)
    #expect(head?.bodyStartOffset == withBody.count - 5)

    let unavailable = Data("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n".utf8)
    #expect(parsePinnedHTTPResponseHead(unavailable)?.statusCode == 503)
  }

  @Test func mapsNWWebSocketCloseCodesIncludingRelayCustomCodes() {
    #expect(NWRelaySocket.rawCloseCode(.protocolCode(.normalClosure)) == 1000)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4401)) == 4401)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4403)) == 4403)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4404)) == 4404)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4409)) == 4409)
    #expect(NWRelaySocket.rawCloseCode(.applicationCode(4429)) == 4429)
  }

  @Test func parsesLocalizedRegionNamesAndFallsBackByLanguage() throws {
    let pin = try #require(RegionVectors.file?.regions.list.regions.first { $0.pin != nil }?.pin)
    let raw = """
      {
        "v": 1,
        "serial": 9,
        "issuedAt": 1000,
        "regions": [
          {
            "id": "sh-1",
            "name": "Shanghai",
            "names": { "en": "Shanghai", "zh-CN": "上海" },
            "url": "https://203.0.113.7:7443",
            "pin": "\(pin)",
            "state": "active"
          },
          {
            "id": "bad-1",
            "name": "Bad",
            "names": { "bad_locale": "非法" },
            "url": "https://hk-1.relay.kettu.sh",
            "state": "active"
          }
        ]
      }
      """
    let payload = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    let parsed = try #require(RelayRegions.list(payload, main: Relay.main))
    #expect(parsed.regions.count == 1)
    let sh = try #require(parsed.region(id: "sh-1"))
    #expect(sh.localizedName(for: "zh-Hans") == "上海")
    #expect(sh.localizedName(for: "zh-CN") == "上海")
    #expect(sh.localizedName(for: "zh-Hant-TW") == "上海")
    #expect(sh.localizedName(for: "en-US") == "Shanghai")
    #expect(sh.localizedName(for: "ja-JP") == "Shanghai")
  }

  @Test func parsesFullHTTPHeadsAndChunkedBodiesForPinnedRequests() {
    let chunkedHead = Data(
      "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nETag: \"v1\"\r\n\r\n".utf8)
    let parsedChunked = parsePinnedHTTPFullHead(chunkedHead)
    #expect(parsedChunked?.statusCode == 200)
    #expect(parsedChunked?.isChunked == true)
    #expect(parsedChunked?.contentLength == nil)
    #expect(parsedChunked?.headers["etag"] == "\"v1\"")

    let lengthHead = Data("HTTP/1.1 200 OK\r\nContent-Length: 12\r\n\r\n{\"hosts\":[]}".utf8)
    let parsedLength = parsePinnedHTTPFullHead(lengthHead)
    #expect(parsedLength?.statusCode == 200)
    #expect(parsedLength?.isChunked == false)
    #expect(parsedLength?.contentLength == 12)

    let notModified = Data("HTTP/1.1 304 Not Modified\r\nETag: \"v1\"\r\n\r\n".utf8)
    let parsed304 = parsePinnedHTTPFullHead(notModified)
    #expect(parsed304?.statusCode == 304)
    #expect(parsed304?.contentLength == 0)

    let validChunked = Data("5;ext=1\r\nhello\r\n6\r\n world\r\n0\r\nX-Trailer: ok\r\n\r\n".utf8)
    #expect(decodePinnedChunkedBody(validChunked, maxBytes: 1024) == .complete(Data("hello world".utf8)))
    #expect(decodePinnedChunkedBody(Data("5\r\nhel".utf8), maxBytes: 1024) == .incomplete)
    #expect(decodePinnedChunkedBody(Data("zz\r\nhello\r\n0\r\n\r\n".utf8), maxBytes: 1024) == .invalid)
    #expect(decodePinnedChunkedBody(Data("5\r\nhelloXX0\r\n\r\n".utf8), maxBytes: 1024) == .invalid)
    #expect(decodePinnedChunkedBody(Data("a\r\n0123456789\r\n0\r\n\r\n".utf8), maxBytes: 5) == .invalid)
  }
}

/// A main relay and its regions in the same process, as the service reaches them.
private final class FakeRegionRelays: Sendable {
  struct State {
    var features = ["hosts", "regions", "relay-tokens", "drain", "reports"]
    var list: JSONValue
    var etag = "\"42\""
    /// This device's round trip to each region, by origin; one missing does not answer.
    var pings: [String: Int] = [:]
    var reports: [(token: String?, body: JSONValue)] = []
    var listReads = 0
    var exchanges = 0
    var exchangeFails = false
    var relayTokenLife: TimeInterval = 3600
  }

  let state: KettuMutex<State>
  let clock = KettuMutex(Date(timeIntervalSince1970: 1_763_200_000))
  let file: RegionVectors

  init(_ file: RegionVectors) {
    self.file = file
    state = KettuMutex(State(list: file.regions.signed))
  }

  func service(
    access: String? = "access", timing: RelayRegionService.Timing = RelayRegionService.Timing(), file url: URL? = nil
  ) -> RelayRegionService {
    let main = file.regions.main
    return RelayRegionService(
      main: main, keys: file.keys, file: url,
      accessToken: { _ in access },
      exchange: { [self] in
        try state.withLock { state in
          state.exchanges += 1
          if state.exchangeFails { throw URLError(.notConnectedToInternet) }
          return RelayToken(
            token: "kr1.\(state.exchanges)", expiresAt: clock.withLock { $0 }.addingTimeInterval(state.relayTokenLife))
        }
      },
      fetch: { [self] request in
        let url = request.url!
        let answer = { (status: Int, body: JSONValue?, headers: [String: String]) in
          (
            try body.map { try JSONEncoder().encode($0) } ?? Data(),
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
          )
        }
        switch url.path() {
        case Relay.infoPath:
          let features = state.withLock { $0.features }
          return try answer(
            200, ["relay": "kettu", "protocol": 1, "regions": [], "features": .array(features.map(JSONValue.string))],
            [:])
        case Relay.regionsPath:
          let (list, etag) = state.withLock { state in
            state.listReads += 1
            return (state.list, state.etag)
          }
          if request.value(forHTTPHeaderField: "If-None-Match") == etag { return try answer(304, nil, [:]) }
          return try answer(200, list, ["ETag": etag])
        case Relay.reportsPath:
          let body = try JSONDecoder().decode(JSONValue.self, from: request.httpBody ?? Data())
          state.withLock { $0.reports.append((request.value(forHTTPHeaderField: "Authorization"), body)) }
          return try answer(204, nil, [:])
        default:
          return try answer(404, nil, [:])
        }
      },
      ping: { [self] endpoint in state.withLock { $0.pings[endpoint.origin] } },
      timing: timing, now: { [self] in clock.withLock { $0 } })
  }

  func origin(_ id: String) -> String { file.regions.list.regions.first { $0.id == id }!.url }
}

@Suite struct RegionService {
  /// A service that read the list, timed its regions and holds a relay token.
  private func running(
    _ relays: FakeRegionRelays, file: URL? = nil, timing: RelayRegionService.Timing = RelayRegionService.Timing()
  ) async throws -> RelayRegionService {
    relays.state.withLock { state in
      state.pings = [
        relays.origin("main"): 20, relays.origin("hk-1"): 30, relays.origin("sh-1"): 10, relays.origin("tyo-2"): 1,
      ]
    }
    let service = relays.service(timing: timing, file: file)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 4 }
    return service
  }

  @Test func readsTheListTimesItsRegionsAndKeepsIt() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let url = FileManager.default.temporaryDirectory.appending(path: "kettu-regions-\(UUID()).json")
    let service = try await running(relays, file: url)
    let snapshot = await service.snapshot
    #expect(snapshot.serial == 42)
    // Probe regions are timed but not shown.
    #expect(snapshot.regions.map(\.id) == ["hk-1", "sh-1", "main"])
    #expect(snapshot.names[relays.origin("sh-1")] == "Shanghai")
    #expect(snapshot.names[relays.origin("main")] == nil)
    #expect(await service.name(relays.origin("hk-1")) == "Hong Kong")
    // What was kept is verified again on the next launch.
    #expect(await relays.service(file: url).snapshot.serial == 42)
  }

  @Test func refusesALowerSerialFromTheMainRelayAndFromAHost() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    var timing = RelayRegionService.Timing()
    timing.retryGap = 0
    relays.state.withLock { $0.pings = [relays.origin("hk-1"): 30] }
    let service = relays.service(timing: timing)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.serial == 42 }
    relays.state.withLock { state in
      state.list = file.regions.lowerSerial
      state.etag = "\"41\""
    }
    // A read under way when a region fails is not repeated.
    try await waitFor {
      await service.failed()
      return relays.state.withLock { $0.listReads } >= 2
    }
    try await Task.sleep(for: .milliseconds(50))
    #expect(await service.snapshot.serial == 42)
    // A host forwarding the older list is not taken either: its regions resolve against this
    // device's own list alone.
    let host = JSONValue.object([
      "type": "relay.regions", "list": file.regions.lowerSerial, "regions": [["id": "hk-1", "rtt": 5]],
    ])
    _ = await service.token(refused: nil)
    await service.hostRegions("host", message: host)
    #expect(await service.ranked("host")?.map(\.id) == ["hk-1"])
    #expect(await service.snapshot.serial == 42)
  }

  @Test func ranksAHostsRegionsAndTellsItTheFastest() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    #expect(await service.ranked("host") == nil)
    await service.hostRegions("host", message: file.channel.regions.valid[0])
    #expect(await service.ranked("host")?.map(\.id) == ["hk-1", "main", "sh-1"])
    #expect(await service.ranked("host")?.last?.pin != nil)
    let prefer = try #require(await service.preferMessage())
    #expect(prefer["regions"] == ["sh-1", "main"])
    #expect(prefer["list"] == file.regions.signed)
    // A region that drains is tried last for a while.
    await service.drained(relays.origin("hk-1"))
    #expect(await service.ranked("host")?.map(\.id) == ["main", "sh-1", "hk-1"])
    relays.clock.withLock { $0 += 3 * 60 }
    #expect(await service.ranked("host")?.first?.id == "hk-1")
  }

  @Test func givesTheRelaysARelayTokenRenewedBeforeItLapses() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = relays.service()
    await service.setActive(true)
    #expect(await service.token(refused: nil) == "kr1.1")
    #expect(await service.preferMessage() == nil)
    #expect(await service.token(refused: nil) == "kr1.1")
    #expect(await service.allowed([file.regions.main, "https://hk-1.relay.kettu.sh"]).count == 2)
    // Under ten minutes left, a new one.
    relays.clock.withLock { $0 += 51 * 60 }
    #expect(await service.token(refused: nil) == "kr1.2")
    // One a relay refused is replaced once.
    #expect(await service.token(refused: "kr1.2") == "kr1.3")
    // Without one to be had, the access token, which only the main relay gets.
    relays.state.withLock { $0.exchangeFails = true }
    relays.clock.withLock { $0 += 2 * 60 * 60 }
    #expect(await service.token(refused: nil) == "access")
    #expect(await service.allowed([file.regions.main, "https://hk-1.relay.kettu.sh"]) == [file.regions.main])
    #expect(await service.preferMessage() == nil)
  }

  @Test func givesTheAccessTokenWhereTheRelaysTakeNoOther() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    relays.state.withLock { $0.features = ["hosts"] }
    let service = relays.service()
    await service.setActive(true)
    #expect(await service.token(refused: nil) == "access")
    #expect(await service.allowed([file.regions.main, "https://hk-1.relay.kettu.sh"]).count == 2)
    #expect(relays.state.withLock { $0.exchanges } == 0)
    await service.setActive(false)
    #expect(await relays.service(access: nil).token(refused: nil) == nil)
  }

  @Test func reportsTheDayBeforeWithTheRelayToken() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    var timing = RelayRegionService.Timing()
    timing.firstReport = 0
    let service = try await running(relays, timing: timing)
    await service.dialed(relays.origin("hk-1"), .joined)
    await service.dialed(relays.origin("sh-1"), .unreachable)
    try await Task.sleep(for: .milliseconds(50))
    #expect(relays.state.withLock { $0.reports.isEmpty })
    // Back in front the next day, it sends the day before with a fresh relay token.
    await service.setForeground(false)
    relays.clock.withLock { $0 += 86_400 }
    await service.setForeground(true)
    try await waitFor { relays.state.withLock { !$0.reports.isEmpty } }
    let (token, body) = try #require(relays.state.withLock { $0.reports.first })
    #expect(token == "Bearer kr1.2")
    #expect(body["app"] == "ios")
    guard case .array(let regions)? = body["regions"] else {
      Issue.record("No regions")
      return
    }
    #expect(regions.compactMap { $0["id"]?.stringValue }.sorted() == ["hk-1", "main", "sh-1", "tyo-2"])
    #expect(regions.first { $0["id"] == "sh-1" }?["failures"] == 1)
    #expect(regions.first { $0["id"] == "hk-1" }?["connects"] == 1)
  }

  @Test func retriesFailedRegionTimingAfterShortCooldownInsteadOfFullInterval() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    // 初始仅 main 有响应，sh-1 测速失败返回 nil。
    relays.state.withLock { $0.pings = [relays.origin("main"): 200] }
    var timing = RelayRegionService.Timing()
    timing.measureEvery = 4 * 60 * 60
    timing.retryMeasure = 5 * 60
    let service = relays.service(timing: timing)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips[relays.origin("main")] == 200 }
    #expect(await service.snapshot.roundTrips[relays.origin("sh-1")] == nil)

    // 6 分钟后（大于 retryMeasure 但远小于 measureEvery），sh-1 恢复可达，回前台应立刻重测并得到延迟，而 main 不重测。
    relays.state.withLock {
      $0.pings[relays.origin("sh-1")] = 25
      $0.pings[relays.origin("main")] = 999
    }
    await service.setForeground(false)
    relays.clock.withLock { $0 += 6 * 60 }
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips[relays.origin("sh-1")] == 25 }
    #expect(await service.snapshot.roundTrips[relays.origin("main")] == 200)
  }

  @Test func omitsMainFromPreferMessageWhenMainIsPreferred() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    // Make main faster than hk-1 so naive RelayRegions.fastest would include "main".
    relays.state.withLock { state in
      state.pings = [
        relays.origin("sh-1"): 10,
        relays.origin("main"): 20,
        relays.origin("hk-1"): 30,
        relays.origin("tyo-2"): 1,
      ]
    }
    let service = relays.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 4 }

    await service.setPreference(.official(id: "main"))
    let prefer = try #require(await service.preferMessage())
    guard case .array(let selected) = prefer["regions"] else {
      Issue.record("Expected regions array")
      return
    }
    let ids = selected.compactMap(\.stringValue)
    #expect(!ids.contains("main"))
    #expect(ids == ["sh-1", "hk-1"])
  }

  @Test func fallsBackToVerifiedPinnedRegionalMirrorsWhenMainRegionsFetchFails() async throws {
    let signingKey = Curve25519.Signing.PrivateKey()
    let wrongKey = Curve25519.Signing.PrivateKey()
    let keys = ["k1": signingKey.publicKey.rawRepresentation.base64URL]
    let main = "https://relay.kettu.test"
    let shOrigin = "https://203.0.113.7:7443"
    let shPin = "7Qz6PEGkgW7AcobLNBV0C_MRWkTuvLVc_91gw6MpokI"
    let hkOrigin = "https://hk-1.relay.kettu.test"
    let probeOrigin = "https://tyo-2.relay.kettu.test"

    func signList(serial: Int, with key: Curve25519.Signing.PrivateKey, extraRegion: Bool = false) throws -> Data {
      var regions: [JSONValue] = [
        ["id": "sh-1", "name": "Shanghai", "url": .string(shOrigin), "pin": .string(shPin), "state": "active"],
        ["id": "hk-1", "name": "Hong Kong", "url": .string(hkOrigin), "state": "active"],
        ["id": "tyo-2", "name": "Tokyo", "url": .string(probeOrigin), "state": "probe"],
        ["id": "main", "name": "Main", "url": .string(main), "state": "active"],
      ]
      if extraRegion {
        regions.append(["id": "sg-1", "name": "Singapore", "url": "https://sg-1.relay.kettu.test", "state": "active"])
      }
      let payloadObj: JSONValue = [
        "v": 1,
        "serial": .int(serial),
        "issuedAt": 1_763_200_000,
        "regions": .array(regions),
      ]
      let payload = try JSONEncoder().encode(payloadObj).base64URL
      let sig = try key.signature(for: Data((RelayRegions.context + payload).utf8)).base64URL
      let signed: JSONValue = ["key": "k1", "payload": .string(payload), "signature": .string(sig)]
      return try JSONEncoder().encode(signed)
    }

    let list42 = try signList(serial: 42, with: signingKey)
    let tampered43 = try signList(serial: 43, with: wrongKey)
    let list44 = try signList(serial: 44, with: signingKey, extraRegion: true)

    let mainDown = KettuMutex(false)
    let mirrorCalls = KettuMutex<[(origin: String, pin: String?)]>([])
    let fileURL = FileManager.default.temporaryDirectory.appending(path: "kettu-mirror-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: fileURL) }

    var timing = RelayRegionService.Timing()
    timing.retryGap = 0

    let makeService = {
      RelayRegionService(
        main: main,
        keys: keys,
        file: fileURL,
        accessToken: { _ in "access" },
        exchange: { RelayToken(token: "kr1.1", expiresAt: Date().addingTimeInterval(3600)) },
        pinnedFetch: { endpoint, request in
          let url = request.url!
          if url.path == Relay.infoPath {
            if mainDown.withLock({ $0 }) { throw URLError(.cannotConnectToHost) }
            let info = Data(
              #"{"relay":"kettu","protocol":1,"regions":[],"features":["hosts","regions","relay-tokens"]}"#.utf8)
            return (info, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
          }
          if url.path == Relay.regionsPath {
            if endpoint.origin == main {
              if mainDown.withLock({ $0 }) { throw URLError(.cannotConnectToHost) }
              return (
                list42, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"42\""])!
              )
            }
            mirrorCalls.withLock { $0.append((endpoint.origin, endpoint.pin)) }
            if endpoint.origin == shOrigin {
              // First mirror serves tampered signature; must be rejected and fallback continues.
              return (tampered43, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if endpoint.origin == hkOrigin {
              return (list44, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
          }
          return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        },
        ping: { endpoint in
          [shOrigin: 15, hkOrigin: 35, main: 200, probeOrigin: 5][endpoint.origin]
        },
        timing: timing)
    }

    // Seed disk cache with serial 42 while main is online.
    let initial = makeService()
    await initial.setActive(true)
    await initial.setForeground(true)
    try await waitFor { await initial.snapshot.serial == 42 }

    // Cold launch while main is completely blocked: cached verified list still allows token exchange
    // and regional mirror fallback (pinned bare-IP tried first with its SPKI pin, bad sig rejected,
    // hk-1 accepted with serial 44, probe region tyo-2 never queried as mirror).
    mainDown.withLock { $0 = true }
    let cold = makeService()
    await cold.setActive(true)
    await cold.setForeground(true)
    try await waitFor { await cold.snapshot.serial == 44 }

    let calls = mirrorCalls.withLock { $0 }
    #expect(calls.contains { $0.origin == shOrigin && $0.pin == shPin })
    #expect(calls.contains { $0.origin == hkOrigin && $0.pin == nil })
    #expect(!calls.contains { $0.origin == probeOrigin })
    #expect(await cold.snapshot.regions.contains { $0.id == "sg-1" })
  }

  @Test func stopsProbingOwnRelayAfterHostRemoval() async throws {
    let file = try #require(RegionVectors.file)
    let ownOrigin = "https://removed-own.example.com"
    let probed = KettuMutex<[String]>([])
    let service = RelayRegionService(
      main: file.regions.main,
      keys: file.keys,
      file: nil,
      accessToken: { _ in nil },
      exchange: { throw URLError(.userAuthenticationRequired) },
      ping: { endpoint in
        probed.withLock { $0.append(endpoint.origin) }
        return 14
      })
    await service.setForeground(true)
    let ownMsg = try #require(
      RelayOwnMessage(
        json: ["type": "relay.own", "own": ["url": .string(ownOrigin), "rtt": 4]], main: file.regions.main))
    await service.hostOwnRelay("host-1", message: ownMsg)
    await service.registerOwnRelays([OwnRelayEndpoint(url: ownOrigin)])
    #expect(await service.snapshot.ownRoundTrips[ownOrigin] == 14)

    probed.withLock { $0.removeAll() }
    await service.removeHost("host-1")
    await service.registerOwnRelays([])
    await service.measureAll()

    #expect(await service.snapshot.ownRoundTrips[ownOrigin] == nil)
    #expect(probed.withLock { $0 }.isEmpty)
  }

  @Test func buildsDiscoveryEndpointsFastestFirstAndGatesPinnedNodesOnRelayToken() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    let endpoints = await service.discoveryEndpoints()
    // sh-1 (10ms, pinned) < main (20ms) < hk-1 (30ms); tyo-2 is probe so excluded.
    #expect(endpoints.map(\.origin) == [relays.origin("sh-1"), relays.origin("main"), relays.origin("hk-1")])
    #expect(endpoints[0].pin != nil)
    #expect(endpoints[0].pin == file.regions.list.regions.first { $0.id == "sh-1" }?.pin)

    // Without a relay token (signed out / deactivated), discovery falls back to main only.
    await service.setActive(false)
    let mainOnly = await service.discoveryEndpoints()
    #expect(mainOnly == [RelayEndpoint(origin: file.regions.main)])
  }

  @Test func scopesPreferredOriginPerHostAndSupportsPerHostRoutePreference() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let service = try await running(relays)
    let main = file.regions.main
    let ownA = OwnRelayEndpoint(url: "https://own-a.example.com")
    let hostAId = Relay.hostId(publicKey: Data(repeating: 11, count: 32))
    let hostBId = Relay.hostId(publicKey: Data(repeating: 12, count: 32))
    await service.hostRegions(hostAId, message: file.channel.regions.valid[0])
    await service.hostRegions(hostBId, message: file.channel.regions.valid[0])

    let dualHost = HostRelay(id: hostAId, urls: [main], own: ownA)
    let officialOnlyHost = HostRelay(id: hostBId, urls: [main])

    // Global own preference applies ONLY to hostA; hostB gets nil so it stays on automatic optimization.
    await service.setPreference(.own(origin: ownA.url))
    #expect(await service.preferredOrigin(for: hostAId, hostRelay: dualHost, includeOfficial: true) == ownA.url)
    #expect(await service.preferredOrigin(for: hostBId, hostRelay: officialOnlyHost, includeOfficial: true) == nil)

    // Per-host routePreference `.own` prioritizes own on dualHost even under `.automatic` global preference.
    await service.setPreference(.automatic)
    #expect(
      await service.preferredOrigin(
        for: hostAId, hostRelay: dualHost, includeOfficial: true, routePreference: .own) == ownA.url)
    let ownEndpoints = await service.rankedEndpoints(
      for: hostAId, hostRelay: dualHost, includeOfficial: true, routePreference: .own)
    #expect(ownEndpoints.first == RelayEndpoint(origin: ownA.url, pin: nil, sendsToken: false))

    // Per-host routePreference `.official` prioritizes official ahead of own even if own has lower RTT.
    await service.registerOwnRelays([ownA])
    let officialEndpoints = await service.rankedEndpoints(
      for: hostAId, hostRelay: dualHost, includeOfficial: true, excluding: nil, routePreference: .official)
    #expect(officialEndpoints.first?.sendsToken == true)
    let compareEndpoints = await service.rankedEndpoints(
      for: hostAId, hostRelay: dualHost, includeOfficial: true, excluding: main, routePreference: .official)
    #expect(compareEndpoints.allSatisfy { $0.sendsToken })
  }
}

@Suite struct RegionChannels {
  @Test func tellsTheHostItsFastestAndConnectsThroughTheHostsRegionsByTheWholePath() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    regions.state.withLock { state in
      state.pings = [
        regions.origin("main"): 20, regions.origin("hk-1"): 30, regions.origin("sh-1"): 10,
      ]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let main = file.regions.main
    let setup = await Setup(addresses: [])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 3, count: 32)), urls: [main])
    let relays = FakeRelays()
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature])
    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main, token: { await service.token(refused: $0) }, regions: service, open: relays.open)
    access.stagger = .milliseconds(50)
    let channel = RemoteChannel(
      host: known, client: ClientInfo(version: "1.2.3", platform: "ios"), deviceKey: { [setup] in setup.device },
      store: setup.store, relay: access, timing: fastTiming)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches == [.relay(origin: main, region: nil)])
    #expect(
      await setup.host.hellos.first?["features"]
        == ["image-refs", "tool-digests", "tool-output-append", "response-stream", "relay-regions"])
    try await waitFor { await !setup.host.prefers.isEmpty }
    #expect(await setup.host.prefers.first?["regions"] == ["sh-1", "main"])

    // The host says where it is signed in; the next connection goes by the whole path, a pinned
    // region through its pin.
    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.map(\.id) == ["hk-1", "main", "sh-1"] }
    relays.set(.down, for: regions.origin("hk-1"))
    relays.set(.down, for: main)
    await setup.host.drop()
    try await recorder.until { $0.reaches.count == 2 && $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: regions.origin("sh-1"), region: "Shanghai"))
    let pinned = try #require(relays.opened.last)
    #expect(pinned.absoluteString.hasPrefix("wss://203.0.113.7:7443/"))
    #expect(relays.pins[pinned] == file.regions.list.regions.first { $0.id == "sh-1" }?.pin)

    // A region that drains is left, and tried last for a while.
    relays.set(.up, for: main)
    relays.sockets.last?.drain()
    try await recorder.until { $0.reaches.count == 3 && $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: main, region: nil))
    #expect(try await channel.request("echo", 7) == 7)
    await channel.stop()
  }

  @Test func ranksOwnRelaysRespectsPreferenceAndProbesOwnRelaysWhileOfficialIsOff() async throws {
    let file = try #require(RegionVectors.file)
    let relays = FakeRegionRelays(file)
    let ownOrigin = "https://own.relay.example"
    let ownEndpoint = OwnRelayEndpoint(url: ownOrigin)
    relays.state.withLock { state in
      state.pings = [
        relays.origin("main"): 60,
        relays.origin("hk-1"): 30,
        relays.origin("sh-1"): 20,
        ownOrigin: 12,
      ]
    }
    let service = relays.service()
    await service.setForeground(true)
    // Official relay is off (active == false), yet own relay still gets probed without touching official stats.
    await service.registerOwnRelays([ownEndpoint])
    await service.measureAll()
    #expect(await service.snapshot.ownRoundTrips[ownOrigin] == 12)
    #expect(await service.snapshot.roundTrips.isEmpty)

    await service.setActive(true)
    try await waitFor { await service.snapshot.roundTrips.count >= 3 }
    let main = file.regions.main
    let hostId = Relay.hostId(publicKey: Data(repeating: 9, count: 32))
    await service.hostRegions(hostId, message: file.channel.regions.valid[0])
    let ownMsg = try #require(
      RelayOwnMessage(json: ["type": "relay.own", "own": ["url": .string(ownOrigin), "rtt": 5]], main: main))
    await service.hostOwnRelay(hostId, message: ownMsg)

    let dualHost = HostRelay(id: hostId, urls: [main, relays.origin("sh-1")], own: ownEndpoint)
    let officialOnlyHost = HostRelay(id: hostId, urls: [main, relays.origin("sh-1")])

    // Automatic picks own relay first when its combined RTT (12 + 5 = 17) beats official regions.
    let autoRanked = await service.rankedEndpoints(for: hostId, hostRelay: dualHost, includeOfficial: true)
    #expect(autoRanked.first == RelayEndpoint(origin: ownOrigin, pin: nil, sendsToken: false))

    // Manual official selection puts selected official region first in rankedEndpoints and preferMessage.
    await service.setPreference(.official(id: "hk-1"))
    let hkRanked = await service.rankedEndpoints(for: hostId, hostRelay: dualHost, includeOfficial: true)
    #expect(hkRanked.first?.origin == relays.origin("hk-1"))
    let prefer = try #require(await service.preferMessage())
    guard case .array(let regions) = prefer["regions"] else {
      Issue.record("Expected regions array in relay.prefer")
      return
    }
    #expect(regions.first?.stringValue == "hk-1")
    #expect(
      await service.matchesPreference(.relay(origin: relays.origin("hk-1"), region: "Hong Kong"), hostRelay: dualHost))

    // Manual own relay prioritizes own on configured host, while unconfigured host falls back to official.
    await service.setPreference(.own(origin: ownOrigin))
    let ownRanked = await service.rankedEndpoints(for: hostId, hostRelay: dualHost, includeOfficial: true)
    #expect(ownRanked.first == RelayEndpoint(origin: ownOrigin, pin: nil, sendsToken: false))
    let fallbackRanked = await service.rankedEndpoints(for: hostId, hostRelay: officialOnlyHost, includeOfficial: true)
    #expect(fallbackRanked.first?.sendsToken == true)
  }

  @Test func disconnectsBareIPOfficialRegionWhenToggleTurnsOffAndCountsItsStats() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let shOrigin = regions.origin("sh-1")
    let main = file.regions.main
    regions.state.withLock { state in
      state.pings = [main: 200, regions.origin("hk-1"): 150, shOrigin: 10]
    }
    var serviceTiming = RelayRegionService.Timing()
    serviceTiming.firstReport = 0
    let service = regions.service(timing: serviceTiming)
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
    let directUp = KettuMutex(false)
    let relayOn = KettuMutex(true)
    let setup = await Setup(addresses: [loopback])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 21, count: 32)), urls: [main])
    let relays = FakeRelays()
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.listen(at: [loopback])
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature])

    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      allowed: { relayOn.withLock { $0 } },
      open: relays.open)
    access.stagger = .milliseconds(50)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { address in
        guard address == loopback, directUp.withLock({ $0 }) else { throw TransportError.closed }
        return await setup.host.connect()
      })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }

    // Move onto bare-IP official region sh-1.
    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.contains { $0.id == "sh-1" } == true }
    relays.set(.down, for: main)
    relays.set(.down, for: regions.origin("hk-1"))
    await setup.host.drop()
    try await recorder.until { $0.reaches.last == .relay(origin: shOrigin, region: "Shanghai") }

    // Verify bare-IP official region connect was counted in daily stats (not skipped as own relay).
    await service.setForeground(false)
    regions.clock.withLock { $0 += 86_400 }
    await service.setForeground(true)
    try await waitFor { regions.state.withLock { !$0.reports.isEmpty } }
    let report = try #require(regions.state.withLock { $0.reports.first?.body })
    guard case .array(let reportedRegions)? = report["regions"] else {
      Issue.record("Expected reported regions")
      return
    }
    #expect(reportedRegions.first { $0["id"] == "sh-1" }?["connects"] == 1)

    // Turning OFF official Kettu relay MUST disconnect the bare-IP official region session.
    directUp.withLock { $0 = true }
    relayOn.withLock { $0 = false }
    await channel.relayChanged()
    try await recorder.until { $0.reaches.last == .direct(loopback) && $0.states.last == .connected }
    #expect(relays.sockets.allSatisfy { $0.isClosed })
    await channel.stop()
  }

  @Test func doesNotFreezeUnrelatedHostOrChurnStandbyOnGlobalPreferenceChange() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let hkOrigin = regions.origin("hk-1")
    regions.state.withLock { state in
      state.pings = [main: 200, hkOrigin: 15, regions.origin("sh-1"): 100]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let loopback = DirectAddress(host: "127.0.0.1", port: 47123)
    let directUp = KettuMutex(false)
    let setup = await Setup(addresses: [loopback])
    let hostRelay = HostRelay(id: Relay.hostId(publicKey: Data(repeating: 22, count: 32)), urls: [main])
    let relays = FakeRelays()
    // Give the initial main relay connection higher RTT so hk-1 is clearly faster once compared.
    relays.latency.withLock { $0 = .milliseconds(80) }
    relays.online(hostRelay.id, host: setup.host)
    relays.accept("kr1.1")
    await setup.host.useRelay(hostRelay)
    await setup.host.listen(at: [loopback])
    await setup.host.speak(3)
    await setup.host.offer(features: [RelayRegions.channelFeature, standbyFeature])

    var known = setup.known
    known.relay = hostRelay
    var access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    access.stagger = .milliseconds(30)

    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { address in
        guard address == loopback, directUp.withLock({ $0 }) else { throw TransportError.closed }
        return await setup.host.connect()
      })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: main, region: nil))

    // Feed host regions and set an unrelated global own-relay preference belonging to ANOTHER host.
    try await setup.host.send(file.channel.regions.valid[0])
    try await waitFor { await service.ranked(setup.known.id)?.first?.id == "hk-1" }
    await service.setPreference(.own(origin: "https://unrelated-host-own.example.com"))

    // Lower relay latency to 20ms so hk-1 is clearly faster than main (80ms) while still slower
    // than direct LAN (~1ms); the unrelated host must NOT be frozen and must switch to hk-1.
    relays.latency.withLock { $0 = .milliseconds(20) }
    await channel.comparePaths()
    try await recorder.until { $0.reaches.last == .relay(origin: hkOrigin, region: "Hong Kong") }

    // Move to direct LAN so hk-1 becomes standby.
    directUp.withLock { $0 = true }
    await channel.comparePaths()
    try await recorder.until { $0.reaches.last == .direct(loopback) }
    try await waitFor { await channel.hasStandby }
    let socketsBefore = relays.sockets.count

    // Changing global preference to `.automatic` or another host's own relay must NOT churn standby.
    await service.setPreference(.automatic)
    try await Task.sleep(for: .milliseconds(80))
    #expect(relays.sockets.count == socketsBefore)
    #expect(await channel.hasStandby)

    await service.setPreference(.own(origin: "https://another-unrelated-own.example.com"))
    try await Task.sleep(for: .milliseconds(80))
    #expect(relays.sockets.count == socketsBefore)
    #expect(await channel.hasStandby)

    // Changing global preference to `.official(id: "main")` (matches THIS host & differs from hk-1 standby)
    // MUST rotate standby to main!
    await service.setPreference(.official(id: "main"))
    try await waitFor { relays.sockets.count > socketsBefore }
    #expect(relays.opened.last?.host() == URL(string: main)?.host())
    await channel.stop()
  }

  @Test func pairsV4DualRelaySignedOutViaOwnAndSignedInRacingPinnedOfficialRegions() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let shOrigin = regions.origin("sh-1")
    let shPin = try #require(file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    // Use an own-relay address distinct from sh-1's test vector IP (`203.0.113.7:7443`).
    let customOwn = "https://198.51.100.9:7443"

    // Part A: Signed out with v4 dual-relay pairing code -> connects via own relay with token == nil and ownPin.
    let setupA = await Setup(addresses: [])
    let secretA = Data(repeating: 0x31, count: 32)
    await setupA.host.open(code: secretA)
    let relayIdA = Relay.hostId(publicKey: setupA.host.key.publicKey)
    let dualA = HostRelay(id: relayIdA, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    let codeA = PairingCode(hostKey: setupA.host.key.publicKey, secret: secretA, addresses: [], relay: dualA)
    #expect(codeA.version == PairingCode.dualRelayVersion)

    let relaysA = FakeRelays()
    relaysA.own(customOwn)
    relaysA.online(relayIdA, host: setupA.host)
    let accessA = RemoteChannel.RelayAccess(
      main: main,
      token: { _ in nil },
      allowed: { false },
      open: relaysA.open)
    let channelA = RemoteChannel(
      pairing: codeA,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setupA] in setupA.device },
      store: setupA.store,
      relay: accessA,
      timing: fastTiming)
    let pairedA = try await channelA.pair()
    #expect(pairedA.relay == dualA)
    #expect(relaysA.connects.map(\.origin) == [customOwn])
    #expect(relaysA.connects.allSatisfy { $0.token == nil })
    #expect(relaysA.pins.values.allSatisfy { $0 == ownPin })
    await channelA.stop()

    // Part B: Signed in with cached verified region list -> races fastest active official regions
    // (including bare-IP pinned sh-1) alongside relay.urls even when main and own are blocked/silent.
    regions.state.withLock { state in
      state.pings = [shOrigin: 12, regions.origin("hk-1"): 40, main: 250]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 3 }

    let setupB = await Setup(addresses: [])
    let secretB = Data(repeating: 0x32, count: 32)
    await setupB.host.open(code: secretB)
    let relayIdB = Relay.hostId(publicKey: setupB.host.key.publicKey)
    let dualB = HostRelay(id: relayIdB, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    let codeB = PairingCode(hostKey: setupB.host.key.publicKey, secret: secretB, addresses: [], relay: dualB)

    let relaysB = FakeRelays()
    relaysB.own(customOwn)
    relaysB.online(relayIdB, host: setupB.host)
    relaysB.accept("kr1.1")
    relaysB.set(.silent, for: main)
    relaysB.set(.down, for: customOwn)
    relaysB.set(.down, for: regions.origin("hk-1"))

    let accessB = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relaysB.open)
    let channelB = RemoteChannel(
      pairing: codeB,
      device: PairingDevice(name: "iPhone", model: "iPhone"),
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setupB] in setupB.device },
      store: setupB.store,
      relay: accessB,
      timing: fastTiming)
    let pairedB = try await channelB.pair()
    #expect(pairedB.lastRelay == shOrigin)
    let shURL = try #require(relaysB.opened.first { $0.absoluteString.hasPrefix("wss://203.0.113.7:7443/") })
    #expect(relaysB.pins[shURL] == shPin)
    // Own relay never received the Kettu token even during mixed pairing race.
    #expect(relaysB.connects.filter { $0.origin == customOwn }.allSatisfy { $0.token == nil })
    await channelB.stop()
  }

  @Test func autoHealsOfflinePairedHostFromSameAccountDiscovery() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let shOrigin = regions.origin("sh-1")
    let shPin = try #require(file.regions.list.regions.first { $0.id == "sh-1" }?.pin)
    regions.state.withLock { state in
      state.pings = [shOrigin: 15, main: 200]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 2 }

    // Previously paired direct-only host (relay == nil) whose LAN address is unreachable.
    let setup = await Setup(addresses: [DirectAddress(host: "10.0.0.99", port: 47123)])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let hostRelay = HostRelay(id: relayId, urls: [main])
    await setup.host.useRelay(hostRelay)

    let relays = FakeRelays()
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")
    relays.set(.down, for: main)

    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: setup.known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming,
      connect: { _ in throw TransportError.closed })
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .unreachable }

    // Mismatched publicKey must be ignored.
    let wrongHost = AccountHost(
      relayId: relayId,
      publicKey: Data(repeating: 0xff, count: 32),
      name: "Other",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    #expect(await channel.healDiscoveredRelay(from: wrongHost, main: main) == false)

    // Matching publicKey discovered on pinned bare-IP sh-1 heals relay metadata and connects via sh-1!
    let discovered = AccountHost(
      relayId: relayId,
      publicKey: setup.host.key.publicKey,
      name: "Studio",
      platform: "darwin",
      relays: [shOrigin],
      relayEndpoints: [RelayEndpoint(origin: shOrigin, pin: shPin)])
    #expect(await channel.healDiscoveredRelay(from: discovered, main: main) == true)

    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: shOrigin, region: "Shanghai"))
    #expect(setup.store.hosts.first?.relay?.id == relayId)
    let shURL = try #require(relays.opened.first { $0.absoluteString.hasPrefix("wss://203.0.113.7:7443/") })
    #expect(relays.pins[shURL] == shPin)

    // Once connected, healDiscoveredRelay is a no-op and returns false.
    #expect(await channel.healDiscoveredRelay(from: discovered, main: main) == false)
    await channel.stop()
  }

  @Test func switchesDualRelayHostWithPerHostRoutePreference() async throws {
    let file = try #require(RegionVectors.file)
    let regions = FakeRegionRelays(file)
    let main = file.regions.main
    let customOwn = "https://198.51.100.9:7443"
    regions.state.withLock { state in
      state.pings = [main: 30, regions.origin("hk-1"): 60, customOwn: 40]
    }
    let service = regions.service()
    await service.setActive(true)
    await service.setForeground(true)
    try await waitFor { await service.snapshot.roundTrips.count == 2 }

    let setup = await Setup(addresses: [])
    let relayId = Relay.hostId(publicKey: setup.host.key.publicKey)
    let dual = HostRelay(id: relayId, urls: [main], own: OwnRelayEndpoint(url: customOwn, pin: ownPin))
    await setup.host.useRelay(dual)
    await setup.host.speak(3)

    let relays = FakeRelays()
    relays.own(customOwn)
    relays.online(relayId, host: setup.host)
    relays.accept("kr1.1")

    var known = setup.known
    known.relay = dual
    let access = RemoteChannel.RelayAccess(
      main: main,
      token: { await service.token(refused: $0) },
      regions: service,
      open: relays.open)
    let channel = RemoteChannel(
      host: known,
      client: ClientInfo(version: "1.2.3", platform: "ios"),
      deviceKey: { [setup] in setup.device },
      store: setup.store,
      relay: access,
      timing: fastTiming)
    let recorder = Recorder(channel.messages())
    try await recorder.until { $0.states.last == .connected }
    #expect(recorder.reaches.last == .relay(origin: main, region: nil))

    // Switch per-host preference to `.own`: persists and moves session to customOwn.
    await channel.setRelayRoutePreference(.own)
    try await recorder.until { $0.reaches.last == .relay(origin: customOwn, region: nil) }
    #expect(setup.store.hosts.first?.relayRoutePreference == .own)

    // Switch per-host preference to `.official`: persists and moves session back to official relay.
    await channel.setRelayRoutePreference(.official)
    try await recorder.until { $0.reaches.last == .relay(origin: main, region: nil) }
    #expect(setup.store.hosts.first?.relayRoutePreference == .official)
    await channel.stop()
  }
}

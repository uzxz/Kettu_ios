import Foundation
import Testing

@testable import KettuKit

// The composer's calls as the host validates them (`src/shared/agent-host.ts`).

private final class RecordingChannel: HostChannel {
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct ComposerRequests {
  @Test func switchAgentSendsTheChosenModelAndSummarizeOnlyWhenSet() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.switchAgent("s1", agentId: "codex", content: [.text("Go on")])
    try await client.switchAgent(
      "s1", agentId: "codex", content: [.text("Go on")], options: ["model": .string("gpt-5.5")], summarize: true)
    let plain = channel.requests[0]
    #expect(plain.method == "sessions.switchAgent")
    #expect(plain.params["agentId"] == "codex")
    #expect(plain.params["options"] == nil)
    #expect(plain.params["summarize"] == nil)
    let full = channel.requests[1].params
    #expect(full["options"] == ["model": "gpt-5.5"])
    #expect(full["summarize"] == true)
    #expect(full["content"] == [["type": "text", "text": "Go on"]])
  }

  @Test func sendNowAndResumeNameTheSessionAndItem() async throws {
    let channel = RecordingChannel()
    let client = HostClient(channel: channel)
    try await client.sendNow("s1", itemId: "q2")
    try await client.resumeQueue("s1")
    #expect(channel.requests[0].method == "sessions.sendNow")
    #expect(channel.requests[0].params == ["sessionId": "s1", "itemId": "q2"])
    #expect(channel.requests[1].method == "sessions.resumeQueue")
    #expect(channel.requests[1].params == ["sessionId": "s1"])
  }
}

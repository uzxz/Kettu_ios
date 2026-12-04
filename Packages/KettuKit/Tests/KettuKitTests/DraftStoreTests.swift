import Foundation
import Testing

@testable import KettuKit

// What a session's draft keeps on disk, and when it goes.

private func scratch() throws -> URL {
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "drafts-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

private func picture(_ id: String) -> KettuKit.Attachment {
  KettuKit.Attachment(
    id: id, type: "image", name: "Image 1", uri: nil, mimeType: "image/png", size: 2048, sent: nil,
    thumb: "data:image/jpeg;base64,AAAA", blob: nil)
}

private let draft = SessionDraft(
  text: "Look at @report.ts and @terminal:1a2b3c4d",
  items: [
    .init(attachment: picture("att-1")),
    .init(
      attachment: KettuKit.Attachment(
        id: "att-2", type: "file", name: "report.ts", uri: nil, mimeType: "text/plain", size: 120, sent: nil,
        thumb: nil, blob: nil), mention: "@report.ts"),
  ],
  surfaces: [.init(token: "@terminal:1a2b3c4d", ref: .terminal(id: "term:1a2b3c4d", name: "pnpm dev"))])

@Suite struct SessionDrafts {
  @Test func aSavedDraftReadsBackBeforeAndAfterItIsWritten() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    store.save(draft, for: "s1", on: "host-a")
    #expect(store.draft("s1", on: "host-a") == draft)
    store.flushNow()
    // A new store reads what the last one wrote, as the app does after a restart.
    let again = DraftStore(folder: root, delay: 60)
    #expect(again.draft("s1", on: "host-a") == draft)
    #expect(again.draft("s1", on: "host-b") == nil)
    #expect(again.draft("s2", on: "host-a") == nil)
  }

  @Test func anEmptiedOrSentDraftLeavesNoFile() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    store.save(draft, for: "s1", on: "host-a")
    store.save(SessionDraft(text: "Kept"), for: "s2", on: "host-a")
    store.flushNow()
    store.save(SessionDraft(text: ""), for: "s1", on: "host-a")
    store.remove("s2", on: "host-a")
    #expect(store.draft("s1", on: "host-a") == nil)
    store.flushNow()
    #expect(DraftStore(folder: root, delay: 60).draft("s1", on: "host-a") == nil)
    #expect(DraftStore(folder: root, delay: 60).draft("s2", on: "host-a") == nil)
    let left = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" }
    #expect(left?.isEmpty == true)
  }

  @Test func removingAHostDropsItsDraftsAndWhatWaitsToBeWritten() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    store.save(draft, for: "s1", on: "host-a")
    store.save(draft, for: "s1", on: "host-b")
    store.flushNow()
    // A save still waiting goes with the rest.
    store.save(draft, for: "s2", on: "host-a")
    store.remove(host: "host-a")
    store.flushNow()
    let again = DraftStore(folder: root, delay: 60)
    #expect(again.draft("s1", on: "host-a") == nil)
    #expect(again.draft("s2", on: "host-a") == nil)
    #expect(again.draft("s1", on: "host-b") == draft)
  }

  @Test func messagesHeldWhileOfflineOutliveARestart() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    let held = SessionDraft.Held(
      text: "And the tests", comments: [.init(passage: "It builds", note: "Does it?")],
      items: [.init(attachment: picture("att-3"))],
      surfaces: [.init(token: "@terminal:9f8e7d6c", ref: .terminal(id: "term:9f8e7d6c", name: "zsh"))])
    // Held messages alone keep the file, with nothing in the box.
    store.save(SessionDraft(text: "", held: [SessionDraft.Held(text: "First"), held]), for: "s1", on: "host-a")
    store.flushNow()
    let saved = try #require(DraftStore(folder: root, delay: 60).draft("s1", on: "host-a"))
    #expect(saved.text.isEmpty)
    #expect(saved.held == [SessionDraft.Held(text: "First"), held])
    store.save(SessionDraft(text: ""), for: "s1", on: "host-a")
    store.flushNow()
    #expect(DraftStore(folder: root, delay: 60).draft("s1", on: "host-a") == nil)
  }

  @Test func aDraftSavedBeforeMessagesWereHeldReadsWithNone() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    store.save(SessionDraft(text: "Old"), for: "s1", on: "host-a")
    store.flushNow()
    let file = try #require(
      FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.first { $0.pathExtension == "json" })
    try Data(#"{"version":1,"content":{"text":"Old","items":[],"surfaces":[]}}"#.utf8).write(to: file)
    #expect(DraftStore(folder: root, delay: 60).draft("s1", on: "host-a") == SessionDraft(text: "Old"))
  }

  @Test func newSessionsDraftOutlivesARestartWithItsHost() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    #expect(store.newSessionDraft() == nil)
    store.saveNewSession(draft, on: "host-a")
    #expect(store.newSessionDraft()?.draft == draft)
    store.flushNow()
    let again = try #require(DraftStore(folder: root, delay: 60).newSessionDraft())
    #expect(again.draft == draft)
    #expect(again.hostId == "host-a")
    // Text written while no computer is connected belongs to none.
    store.saveNewSession(SessionDraft(text: "Offline"), on: nil)
    store.flushNow()
    let offline = try #require(DraftStore(folder: root, delay: 60).newSessionDraft())
    #expect(offline.draft == SessionDraft(text: "Offline"))
    #expect(offline.hostId == nil)
    // Sent or emptied, it leaves no file; a session's draft is apart from it.
    store.save(draft, for: "s1", on: "host-a")
    store.saveNewSession(SessionDraft(text: ""), on: "host-a")
    store.flushNow()
    #expect(DraftStore(folder: root, delay: 60).newSessionDraft() == nil)
    #expect(DraftStore(folder: root, delay: 60).draft("s1", on: "host-a") == draft)
  }

  @Test func removingItsHostLeavesNewSessionsTextAlone() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    store.saveNewSession(draft, on: "host-a")
    store.flushNow()
    store.remove(host: "host-b")
    #expect(DraftStore(folder: root, delay: 60).newSessionDraft()?.draft == draft)
    store.remove(host: "host-a")
    let written = try #require(DraftStore(folder: root, delay: 60).newSessionDraft())
    #expect(written.draft == SessionDraft(text: draft.text))
    #expect(written.hostId == nil)
    // A save still waiting loses them too, and a draft with no text goes.
    store.saveNewSession(draft, on: "host-b")
    store.remove(host: "host-b")
    #expect(store.newSessionDraft()?.draft == SessionDraft(text: draft.text))
    store.flushNow()
    #expect(DraftStore(folder: root, delay: 60).newSessionDraft()?.draft == SessionDraft(text: draft.text))
    store.saveNewSession(SessionDraft(text: "", items: draft.items), on: "host-c")
    store.flushNow()
    store.remove(host: "host-c")
    #expect(DraftStore(folder: root, delay: 60).newSessionDraft() == nil)
  }

  @Test func filesAreNamedByHashAndAnUnreadableOneReadsAsNone() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DraftStore(folder: root, delay: 60)
    store.save(draft, for: "../s1", on: "host/a")
    store.flushNow()
    let files =
      FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" } ?? []
    #expect(files.count == 1)
    let file = try #require(files.first)
    #expect(file.lastPathComponent.count == 32 + ".json".count)
    #expect(
      file.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
    try Data("not json".utf8).write(to: file)
    #expect(DraftStore(folder: root, delay: 60).draft("../s1", on: "host/a") == nil)
  }
}

@Suite struct HeldAttachments {
  private final class Answering: HostChannel {
    let answer: JSONValue
    private let calls = KettuMutex<[(String, JSONValue)]>([])

    var asked: (String, JSONValue)? { calls.withLock { $0.last } }

    init(_ answer: JSONValue) { self.answer = answer }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      calls.withLock { $0.append((method, params)) }
      return answer
    }

    func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
  }

  @Test func asksTheHostWhichItStillHolds() async throws {
    let channel = Answering(["att-1"])
    let held = try await HostClient(channel: channel).heldAttachments(["att-1", "att-2"])
    #expect(held == ["att-1"])
    #expect(channel.asked?.0 == "attachments.held")
    #expect(channel.asked?.1 == ["ids": ["att-1", "att-2"]])
  }
}

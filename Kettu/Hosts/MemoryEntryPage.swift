import KettuKit
import SwiftUI

/// A memory entry, read as a short document: its layer, title, summary, who wrote it and when, the
/// session that wrote it while the host still has it, and its text as the thread renders a reply.
/// Edit turns the page into its form; with no entry it is the form that adds one.
struct MemoryEntryPage: View {
  let host: HostModel
  /// The session the page was opened from, which its link goes back to instead of opening again.
  var fromSession: String?
  @State private var scope: MemoryScope
  /// Nil while adding.
  @State private var id: String?
  @State private var editing: Bool
  @State private var removing = false
  @State private var failure: String?
  @State private var openSession: SessionRef?
  @Environment(\.dismiss) private var dismiss

  init(host: HostModel, scope: MemoryScope, id: String?, fromSession: String? = nil) {
    self.host = host
    self.fromSession = fromSession
    _scope = State(initialValue: scope)
    _id = State(initialValue: id)
    _editing = State(initialValue: id == nil)
  }

  private var memory: HostMemory { HostMemory.of(host) }
  private var connected: Bool { host.state.isConnected }
  private var entry: MemoryEntry? {
    guard let id else { return nil }
    return memory.entries(scope)?.first { $0.id == id }
  }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if editing {
          MemoryEditor(host: host, scope: scope, id: id, entry: entry) { saved in
            id = saved.id
            editing = false
          } cancel: {
            if id == nil { dismiss() } else { editing = false }
          }
        } else if let entry {
          document(entry)
        } else {
          missing
        }
      }
      .task { await memory.follow() }
      .task(id: scope) { await memory.want(scope) }
      .kettuNavigationDestination(item: $openSession) { ref in
        WithPerceptionTracking {
          SessionScreen(model: host.session(ref.sessionId))
        }
      }
      .failureAlert($failure)
    }
  }

  // MARK: Reading

  private func document(_ entry: MemoryEntry) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        layerTag
        Text(verbatim: entry.title)
          .font(Typography.scaled(22, .semibold, relativeTo: .title2))
          .textSelection(.enabled)
          .padding(.top, 10)
        if !entry.description.isEmpty {
          Text(verbatim: entry.description)
            .font(Typography.scaled(15.5, relativeTo: .callout))
            .foregroundStyle(Palette.ink2)
            .textSelection(.enabled)
            .padding(.top, 6)
        }
        byline(entry).padding(.top, 12)
        sessionLink(entry).padding(.top, 6)
        text(entry).padding(.top, 20)
      }
      .padding(.horizontal, 20)
      .padding(.top, 8)
      .padding(.bottom, 40)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(Palette.desk.ignoresSafeArea())
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Edit") { editing = true }.disabled(!connected)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          // Moving is the user's own consent, which a global write needs.
          if let project = scope.project {
            Section {
              Button("Move to global", icon: .globe) { move(entry, from: project) }
            }
          }
          Section {
            Button("Delete\u{2026}", icon: .trash, role: .destructive) { removing = true }
              .destructiveMenuIcon()
          }
        } label: {
          Label("More", icon: .more)
        }
        .disabled(!connected)
      }
    }
    .alert("Delete \u{201C}\(entry.title)\u{201D}?", isPresented: $removing) {
      Button("Delete", role: .destructive) { remove(entry) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("It is removed from Kettu\u{2019}s memory, and agents are not handed it again.")
    }
  }

  /// Which layer the entry is in: its project's name, or Global.
  private var layerTag: some View {
    KindTag(
      scope.project.map { Text(verbatim: host.projectName($0)) } ?? Text("Global"),
      icon: scope.project == nil ? .globe : .folder)
  }

  /// Who wrote it last and when: "Claude Code · Written 30 minutes ago".
  private func byline(_ entry: MemoryEntry) -> some View {
    let when = Date(timeIntervalSince1970: entry.updatedAt / 1000).formatted(.relative(presentation: .named))
    return HStack(spacing: 6) {
      if let agentId = entry.source.agentId {
        AgentMark(agentId, size: 13)
      } else {
        Image(icon: .user).font(Typography.icon(14))
      }
      Text(verbatim: MemoryText.writer(entry, on: host)).fontWeight(.medium).foregroundStyle(Palette.ink2)
      Text(verbatim: "·")
      entry.changedSinceWritten ? Text("Changed \(when)") : Text("Written \(when)")
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
    .accessibilityElement(children: .combine)
  }

  /// The session that wrote the entry, while the host still has it.
  @ViewBuilder private func sessionLink(_ entry: MemoryEntry) -> some View {
    if let sessionId = entry.source.sessionId, let summary = host.summaries[sessionId] {
      let title = summary.title ?? String(localized: "New session")
      Button {
        if sessionId == fromSession {
          dismiss()
        } else {
          openSession = SessionRef(hostId: host.id, sessionId: sessionId)
        }
      } label: {
        HStack(spacing: 4) {
          Image(icon: .sessions)
          Text(verbatim: title).lineLimit(1)
          Image(icon: .chevronRight).font(Typography.icon(13))
        }
        .font(Typography.facts)
      }
      .buttonStyle(.plain)
      .foregroundStyle(Palette.primaryInk)
      .accessibilityLabel(Text("Go to the session that wrote it: \(title)"))
    }
  }

  private func text(_ entry: MemoryEntry) -> some View {
    Group {
      if entry.body.isEmpty {
        Text("Only the title and summary.").foregroundStyle(.secondary)
      } else {
        MarkdownText(markdown: entry.body, projectPath: scope.project)
      }
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hairlineCard()
  }

  /// In place of an entry that is not there: still being read, unreadable, or gone, as after an
  /// undone write or a delete.
  @ViewBuilder private var missing: some View {
    if let error = memory.layerError(scope) ?? (memory.entries(scope) == nil ? memory.error : nil) {
      KettuContentUnavailableView {
        Label("Something went wrong", icon: .alert)
      } description: {
        Text("Memory could not be read: \(error)")
      } actions: {
        Button("Try again") { Task { await memory.readLayer(scope) } }
      }
    } else if memory.entries(scope) == nil {
      if connected {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        KettuContentUnavailableView("Opens once \(host.displayName) is online.", image: .unavailable)
      }
    } else {
      KettuContentUnavailableView("This memory entry is no longer here.", image: .brain)
    }
  }

  // MARK: Changes

  private func move(_ entry: MemoryEntry, from project: String) {
    Task {
      do {
        let moved = try await memory.moveToGlobal(project: project, id: entry.id)
        scope = .global
        id = moved.id
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }

  private func remove(_ entry: MemoryEntry) {
    Task {
      do {
        try await memory.remove(scope, id: entry.id)
        dismiss()
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}

/// An entry written on its own page: the title and summary as fields, the text as its Markdown
/// source. The host refuses a write that looks like it holds a secret, and the alert says why.
private struct MemoryEditor: View {
  let host: HostModel
  let scope: MemoryScope
  /// Nil adds a new entry.
  let id: String?
  let saved: (MemoryEntry) -> Void
  let cancel: () -> Void
  private let initial: MemoryDraft?
  @State private var title: String
  @State private var summary: String
  @State private var content: String
  @State private var busy = false
  @State private var failure: String?
  @FocusState private var titleFocused: Bool

  init(
    host: HostModel, scope: MemoryScope, id: String?, entry: MemoryEntry?,
    saved: @escaping (MemoryEntry) -> Void, cancel: @escaping () -> Void
  ) {
    self.host = host
    self.scope = scope
    self.id = id
    self.saved = saved
    self.cancel = cancel
    initial = entry.map { MemoryDraft(title: $0.title, description: $0.description, body: $0.body) }
    _title = State(initialValue: entry?.title ?? "")
    _summary = State(initialValue: entry?.description ?? "")
    _content = State(initialValue: entry?.body ?? "")
  }

  private var draft: MemoryDraft { MemoryDraft(title: title, description: summary, body: content) }
  private var ready: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft != initial && !busy
      && host.state.isConnected
  }

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section("Title") {
          TextField("A short name, such as \u{201C}Prefers pnpm\u{201D}", text: $title)
            .focused($titleFocused)
        }
        Section("Summary") {
          TextField("One line, which agents see in the memory list", text: $summary, axis: .vertical)
            .lineLimit(1...3)
        }
        Section {
          TextField("Write in Markdown. One thing per entry, with why.", text: $content, axis: .vertical)
            .font(Typography.mono(14, relativeTo: .body))
            .lineLimit(6...)
        } header: {
          HStack {
            Text("Content")
            Spacer()
            Text(verbatim: "Markdown").textCase(nil).font(.caption)
          }
        } footer: {
          Text("One thing per entry, with why. Memory never keeps keys or passwords.")
        }
      }
      .navigationTitle(id == nil ? Text("Add memory") : Text("Edit memory"))
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", icon: .close, action: cancel)
        }
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            ProgressView()
          } else {
            Button("Save", icon: .check, action: save)
              .disabled(!ready)
          }
        }
      }
      .kettuOnChange(of: title) { _, new in
        if new.count > MemoryDraft.titleChars { title = String(new.prefix(MemoryDraft.titleChars)) }
      }
      .kettuOnChange(of: summary) { _, new in
        // The summary is one line in the index agents read, so a pasted break becomes a space.
        var line = new.replacing(/\s*\n\s*/, with: " ")
        if line.count > MemoryDraft.descriptionChars { line = String(line.prefix(MemoryDraft.descriptionChars)) }
        if line != new { summary = line }
      }
      .kettuOnChange(of: content) { _, new in
        if new.count > MemoryDraft.bodyChars { content = String(new.prefix(MemoryDraft.bodyChars)) }
      }
      .onAppear { if id == nil { titleFocused = true } }
      .failureAlert($failure, title: "Couldn't save it")
    }
  }

  private func save() {
    busy = true
    Task {
      do {
        saved(try await HostMemory.of(host).save(scope, id: id, draft: draft))
      } catch {
        failure = MemoryText.failure(error)
      }
      busy = false
    }
  }
}

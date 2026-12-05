import KettuKit
import SwiftUI

/// The document a round of a task handed in, read and reviewed over the task's page: the words
/// commented on marked with their comment's number and its card under them, the version compared
/// with the one before, and while it waits for the person's review, Send back and Approve on a
/// glass bar with the comments that go back and an optional note. A handed-in page that is not a
/// document opens in the artifact viewer, with the same bar.
struct TaskDocumentScreen: View {
  @State private var model: TaskPageModel
  @State private var artifact: ArtifactViewerModel?
  @State private var loaded: Loaded?
  @State private var failure: String?
  @State private var showingComments = false
  @State private var comparing = false
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  let roundId: String

  init(host: HostModel, taskId: String, roundId: String) {
    _model = State(initialValue: TaskPageModel(host: host, taskId: taskId))
    self.roundId = roundId
  }

  /// The version's Markdown, nil for a page that is not a document.
  struct Loaded: Equatable {
    let version: Int
    let markdown: String?
  }

  private var round: RoundView? { model.view?.rounds.first { $0.id == roundId } }

  private var reviewing: Bool {
    model.view?.needs.contains { if case .review(_, let id) = $0 { id == roundId } else { false } } == true
  }

  /// The open threads, numbered in the order the comments sheet numbers them.
  private var threads: [CommentThread] { (artifact?.threads ?? []).filter { !$0.isResolved } }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let view = model.view, let round, let document = round.document {
          page(view, round, document)
        } else if model.removed {
          KettuContentUnavailableView("This task is gone", image: .flowchart)
        } else if let failure = model.failure ?? failure {
          KettuContentUnavailableView(
            "Couldn't open this document", image: .alert, description: Text(failure))
        } else if model.view != nil {
          KettuContentUnavailableView("No document", image: .doc)
        } else {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .kettuToolbarVisibility(.hidden, for: .tabBar)
      .task { await model.start() }
      .task(id: round?.document) {
        guard let document = round?.document else { return }
        let viewer = ArtifactViewerModel(host: model.host, id: document.artifactId)
        artifact = viewer
        async let reading: Void = read(document, viewer.handler)
        async let following: Void = viewer.start()
        _ = await (reading, following)
      }
      .onDisappear { artifact?.stop() }
      .alert(
        "Something went wrong",
        isPresented: Binding(get: { model.actionError != nil }, set: { _ in model.actionError = nil })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.actionError ?? "")
      }
    }
  }

  private func read(_ document: HandedDocument, _ files: ArtifactSchemeHandler) async {
    do {
      loaded = Loaded(version: document.version, markdown: try await TaskDocumentText.markdown(files, document.version))
      failure = nil
    } catch {
      failure = error.localizedDescription
    }
  }

  @ViewBuilder
  private func page(_ view: TaskView, _ round: RoundView, _ document: HandedDocument) -> some View {
    let step = TaskWords.step(view, round.stepId)
    let subtitle =
      reviewing
      ? String(localized: "Version \(document.version) · waiting for your review")
      : String(localized: "Version \(document.version)")
    Group {
      if let loaded, loaded.version == document.version, let files = artifact?.handler {
        if let markdown = loaded.markdown {
          TaskDocumentBody(
            markdown: markdown, title: document.title,
            byline: [
              view.title, String(localized: "Version \(document.version)"),
              round.by.map {
                model.host.agentName($0.agentId)
              },
            ].compactMap(\.self).joined(separator: " · "),
            threads: threads, version: document.version, files: files, host: model.host
          )
          .kettuNavigationTitle(Text(verbatim: step), subtitle: subtitle)
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            if document.version > 1 {
              ToolbarItem(placement: .topBarTrailing) {
                Button {
                  comparing = true
                } label: {
                  Image(icon: .history)
                }
                .accessibilityLabel(Text("Compare with version \(document.version - 1)"))
              }
            }
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                showingComments = true
              } label: {
                Image(icon: .message)
              }
              .accessibilityLabel(Text("Comments"))
              .badge(threads.count)
              .disabled(artifact?.threads == nil)
            }
          }
        } else {
          ArtifactViewer(host: model.host, id: document.artifactId)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if reviewing {
        TaskReviewBar(view: view, round: round, model: model, comments: threads.count) { dismiss() }
      }
    }
    .sheet(isPresented: $showingComments) {
      WithPerceptionTracking {
        if let artifact {
          CommentsSheet(model: artifact, page: nil, path: ArtifactTypeName.document.entry) { ref in
            showingComments = false
            app.open(.session(ref))
          }
        }
      }
    }
    .sheet(isPresented: $comparing) {
      WithPerceptionTracking {
        if let files = artifact?.handler { TaskDocumentCompare(files: files, document: document) }
      }
    }
  }
}

enum TaskDocumentText {
  /// A document's Markdown at a version; nil when the version is a page and not a document.
  static func markdown(_ files: ArtifactSchemeHandler, _ version: Int) async throws -> String? {
    let content = try await files.content(version)
    guard content.type?.name == ArtifactTypeName.document.rawValue else { return nil }
    return String(decoding: try await files.file(version, path: ArtifactTypeName.document.entry), as: UTF8.self)
  }
}

/// The document as the review reads it: its title and byline, then its blocks, each commented
/// passage marked in blue with its comment's number, and the comment's card under its block;
/// comments on what the text no longer has close the page.
private struct TaskDocumentBody: View {
  let markdown: String
  let title: String
  let byline: String
  let threads: [CommentThread]
  let version: Int
  let files: ArtifactSchemeHandler
  let host: HostModel
  @State private var blocks: [DocumentBlock] = []
  private let font = Typography.scaled(14.5, relativeTo: .callout)

  private enum Piece: Identifiable {
    case text(id: String, [MarkdownBlock])
    case image(id: String, path: String, alt: String)
    case comments(id: String, [(Int, CommentThread)])

    var id: String {
      switch self {
      case .text(let id, _), .image(let id, _, _), .comments(let id, _): id
      }
    }
  }

  var body: some View {
    WithPerceptionTracking {
      let (heading, rest) = DocumentBlock.title(blocks)
      let (pieces, unplaced) = Self.pieces(rest, threads: threads)
      let paper = RoundedRectangle(cornerRadius: 14, style: .continuous)
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(heading ?? title)
              .font(.system(size: 20, weight: .bold))
              .tracking(-0.4)
              .foregroundStyle(Palette.threadInk)
              .accessibilityAddTraits(.isHeader)
            Text(verbatim: byline)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.threadMuted)
          }
          .padding(.bottom, 4)
          ForEach(pieces) { piece in
            switch piece {
            case .text(_, let blocks):
              MarkdownText(markdown: "", font: font, blocks: blocks)
            case .image(_, let path, let alt):
              ArtifactImage(path: path, alt: alt, version: version, files: files)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            case .comments(_, let threads):
              VStack(spacing: 8) {
                ForEach(threads, id: \.1.id) { number, thread in
                  TaskCommentCard(number: number, thread: thread, host: host)
                }
              }
              .padding(.vertical, 2)
            }
          }
          if !unplaced.isEmpty {
            Text("Other comments")
              .font(.system(size: 20, weight: .semibold))
              .padding(.top, 16)
            ForEach(unplaced, id: \.1.id) { number, thread in
              TaskCommentCard(number: number, thread: thread, host: host)
            }
          }
        }
        .padding(16)
        .frame(maxWidth: 672, alignment: .leading)
        .background(Palette.planPaper, in: paper)
        .overlay(paper.strokeBorder(Palette.line, lineWidth: 0.5))
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .textSelection(.enabled)
      }
      .task(id: markdown) {
        let text = markdown
        blocks = await Task.detached(priority: .userInitiated) { DocumentBlock.parse(text) }.value
      }
    }
  }

  /// The blocks with each thread's passage marked, cut after a commented block for its cards.
  private static func pieces(_ blocks: [DocumentBlock], threads: [CommentThread]) -> (
    [Piece], [(Int, CommentThread)]
  ) {
    var left = Array(threads.enumerated().map { ($0.offset + 1, $0.element) })
    var pieces: [Piece] = []
    for block in blocks {
      switch block.kind {
      case .image(let path, let alt):
        pieces.append(.image(id: "i\(block.id)", path: path, alt: alt))
      case .text(let run):
        var current: [MarkdownBlock] = []
        for item in run {
          var marked = item
          var here: [(Int, CommentThread)] = []
          left.removeAll { number, thread in
            guard let range = Self.passage(thread.anchor, in: marked.text) else { return false }
            Self.mark(&marked.text, range, number: number)
            here.append((number, thread))
            return true
          }
          current.append(marked)
          if !here.isEmpty {
            pieces.append(.text(id: "t\(block.id)-\(item.id)", current))
            pieces.append(.comments(id: "c\(block.id)-\(item.id)", here))
            current = []
          }
        }
        if !current.isEmpty { pieces.append(.text(id: "t\(block.id)-end", current)) }
      }
    }
    return (pieces, left)
  }

  /// Where a comment's anchor text starts in a block: the start of the element's text it was left
  /// on, as the page reported it.
  private static func passage(_ anchor: CommentAnchor, in text: AttributedString) -> Range<AttributedString.Index>? {
    guard !anchor.missing else { return nil }
    let words = anchor.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard words.count >= 3 else { return nil }
    for length in [words.count, 80, 24] where length <= words.count {
      if let range = text.range(of: String(words.prefix(length))) { return range }
    }
    return nil
  }

  private static func mark(_ text: inout AttributedString, _ range: Range<AttributedString.Index>, number: Int) {
    text[range].backgroundColor = Palette.primaryBg
    text[range].underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.control)
    var badge = AttributedString("\u{2009}\(number)\u{2009}")
    badge.font = .system(size: 11, weight: .semibold)
    badge.foregroundColor = Palette.onFill
    badge.backgroundColor = Palette.control
    var gap = AttributedString(" ")
    gap.append(badge)
    text.insert(gap, at: range.upperBound)
  }
}

/// A comment thread under the passage it was left on: who wrote each comment, when, and what.
private struct TaskCommentCard: View {
  let number: Int
  let thread: CommentThread
  let host: HostModel
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(thread.comments.enumerated()), id: \.offset) { _, comment in
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
              author(comment)
              Text(Date(timeIntervalSince1970: comment.createdAt / 1000), format: .relative(presentation: .named))
                .foregroundStyle(Palette.threadMuted)
            }
            .font(Typography.scaled(13, relativeTo: .footnote))
            Text(comment.body)
              .font(Typography.scaled(14.5, relativeTo: .callout))
              .lineSpacing(2)
              .foregroundStyle(Palette.prose)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .padding(.bottom, 11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.card, in: shape)
      .overlay(shape.strokeBorder(Palette.control.opacity(0.3), lineWidth: 1))
      .shadow(color: .black.opacity(0.06), radius: 6, y: 4)
      .accessibilityElement(children: .combine)
      .accessibilityLabel(Text("Comment \(number)"))
    }
  }

  @ViewBuilder private func author(_ comment: ArtifactComment) -> some View {
    if comment.byAgent {
      let agentId = comment.author.session.flatMap { host.summaries[$0]?.agentId }
      if let agentId { AgentMark(agentId, size: 20) }
      Text(host.agentName(agentId)).fontWeight(.medium).foregroundStyle(Palette.threadInk)
    } else {
      let profile = app.account.account?.profile
      AccountAvatar(name: profile?.displayName, url: profile?.avatarURL, size: 24)
      Text("You").fontWeight(.medium).foregroundStyle(Palette.threadInk)
    }
  }
}

/// Send back and Approve on a glass bar over the document, with what goes back with a send back
/// and an optional note above it.
private struct TaskReviewBar: View {
  let view: TaskView
  let round: RoundView
  let model: TaskPageModel
  let comments: Int
  let done: () -> Void
  @State private var note = ""
  @State private var noting = false
  @FocusState private var focused: Bool

  private var agent: String { round.by.map { model.host.agentName($0.agentId) } ?? String(localized: "the agent") }

  var body: some View {
    WithPerceptionTracking {
      let outer = RoundedRectangle(cornerRadius: 28, style: .continuous)
      VStack(spacing: 10) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            goesBack
            addNote
          }
          VStack(spacing: 4) {
            goesBack
            addNote
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 16)
        VStack(spacing: 8) {
          if noting {
            TaskNoteField(placeholder: String(localized: "A note for \(agent) (optional)"), text: $note)
              .focused($focused)
          }
          HStack(spacing: 8) {
            Button {
              Task { if await model.review(round.id, approve: false, note: note.noteValue) { done() } }
            } label: {
              Label {
                Text("Send back")
              } icon: {
                Image(icon: .reply)
              }
            }
            .buttonStyle(KettuButtonStyle(kind: .secondary, size: .large))
            .fixedSize()
            Button {
              Task { if await model.review(round.id, approve: true, note: note.noteValue) { done() } }
            } label: {
              Label {
                if let next = TaskWords.nextAfter(view, round) {
                  Text("Approve, go to \(next)")
                } else {
                  Text("Approve")
                }
              } icon: {
                Image(icon: .check)
              }
            }
            .buttonStyle(KettuButtonStyle(kind: .primary, size: .large, fill: true))
          }
          .disabled(model.busy)
        }
        .padding(8)
        .kettuGlass(in: outer, fallback: .tray)
        .padding(.horizontal, 16)
      }
      .padding(.top, 14)
      .padding(.bottom, 2)
      .background {
        LinearGradient(
          stops: [.init(color: Palette.app.opacity(0), location: 0), .init(color: Palette.app, location: 0.26)],
          startPoint: .top, endPoint: .bottom
        )
        .padding(.top, -48)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
      }
    }
  }

  @ViewBuilder private var goesBack: some View {
    if comments > 0 {
      HStack(spacing: 6) {
        Image(icon: .message).font(Typography.icon(14))
        Text(
          comments == 1
            ? String(localized: "Your comment goes back to \(agent) with a send back")
            : String(localized: "\(comments) comments go back to \(agent) with a send back")
        )
        .lineLimit(1)
        .minimumScaleFactor(0.88)
      }
    }
  }

  @ViewBuilder private var addNote: some View {
    if !noting {
      Button("Add a note") {
        noting = true
        focused = true
      }
      .fontWeight(.medium)
      .foregroundStyle(Palette.control)
      .fixedSize()
    }
  }
}

/// The handed-in version against the one before, line by line.
private struct TaskDocumentCompare: View {
  let files: ArtifactSchemeHandler
  let document: HandedDocument
  @State private var diff: LineDiff?
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Group {
        if let diff {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(Array(diff.hunks.enumerated()), id: \.offset) { index, hunk in
                if index > 0 {
                  Text(verbatim: "\u{22EF}").foregroundStyle(Palette.ink3).padding(.horizontal, 16).padding(
                    .vertical, 4)
                }
                ForEach(hunk.range, id: \.self) { line in row(diff.lines[line]) }
              }
              if diff.hunks.isEmpty {
                Text("The two versions read the same.").foregroundStyle(.secondary).padding(16)
              }
            }
            .padding(.vertical, 8)
          }
        } else if let failure {
          KettuContentUnavailableView(
            "Couldn't compare the versions", image: .alert, description: Text(failure))
        } else {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle(Text("Version \(document.version) against \(document.version - 1)"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { SheetCloseButton() }
      }
    }
    .task {
      do {
        async let old = TaskDocumentText.markdown(files, document.version - 1)
        async let new = TaskDocumentText.markdown(files, document.version)
        let (before, after) = try await (old, new)
        diff = await Task.detached(priority: .userInitiated) {
          LineDiff(old: before ?? "", new: after ?? "", context: 2)
        }.value
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func row(_ line: DiffLine) -> some View {
    Text(verbatim: line.text.isEmpty ? " " : line.text)
      .font(.system(size: 14.5))
      .foregroundStyle(line.kind == .removed ? Palette.ink2 : Palette.ink)
      .strikethrough(line.kind == .removed, color: Palette.ink3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 16)
      .padding(.trailing, 12)
      .padding(.vertical, 3)
      .background {
        switch line.kind {
        case .added: Palette.diffAdd.overlay(alignment: .leading) { Palette.ghOpen.frame(width: 3) }
        case .removed: Palette.diffDel.overlay(alignment: .leading) { Palette.ghClosed.frame(width: 3) }
        case .context: Color.clear
        }
      }
      .accessibilityLabel(
        line.kind == .added
          ? Text("Added: \(line.text)") : line.kind == .removed ? Text("Removed: \(line.text)") : Text(line.text))
  }
}

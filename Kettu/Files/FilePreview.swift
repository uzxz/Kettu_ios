import KettuHighlight
import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// One file, read-only: code colored by its language, Markdown rendered as a reply is with a
/// switch to its source, other text as it is, and what cannot be shown said plainly.
struct FilePreview: View {
  let host: HostModel
  let projectPath: String
  let target: FileTarget
  let change: ChangeStatus?
  @State private var state: Loaded = .loading
  @State private var text: String?
  /// A Markdown file's blocks, for reading it rendered.
  @State private var blocks: [MarkdownBlock]?
  /// Opened at a line, which only the source has.
  @State private var atLine: Bool
  /// A picture or video opened from a link or inline image inside a Markdown preview.
  @State private var viewingMedia: MediaTarget?
  /// Another project file opened from a link inside a Markdown preview.
  @State private var linkedFile: FileTarget?
  /// The choice between rendered and source holds for every Markdown file.
  @AppStorage("files.markdownSource") private var markdownSource = false

  init(host: HostModel, projectPath: String, target: FileTarget, change: ChangeStatus?) {
    self.host = host
    self.projectPath = projectPath
    self.target = target
    self.change = change
    _atLine = State(initialValue: target.line != nil)
  }

  private enum Loaded {
    case loading
    case code(CodeLines, CodeChanges?, size: Int)
    case notShown(title: Text, detail: Text)
    case failed(String)
  }

  var body: some View {
    WithPerceptionTracking {
      content
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panelPage(Text(verbatim: FilePath.name(target.path)), subtitle: folderLine, gradient: false)
        .toolbar {
          if blocks != nil {
            ToolbarItem(placement: .topBarTrailing) { viewPicker }
            KettuToolbarSpacer(placement: .topBarTrailing)
          }
          if let text {
            // The system's share sheet stands in for the desktop's copy and save as.
            ToolbarItem(placement: .topBarTrailing) {
              ShareLink(
                item: TextFileExport(name: FilePath.name(target.path), text: text),
                preview: SharePreview(FilePath.name(target.path))
              ) {
                Label("Share", icon: .share)
              }
            }
          }
        }
        .task(id: target) { await load() }
        .kettuNavigationDestination(item: $linkedFile) { next in
          FilePreview(host: host, projectPath: projectPath, target: next, change: nil)
        }
        .fullScreenCover(item: $viewingMedia) { media in
          MediaViewer(host: host, items: media.items, start: media.index)
        }
    }
  }

  @ViewBuilder private var content: some View {
    switch state {
    case .loading:
      ProgressView()
    case .code(let code, let changes, let size):
      if code.lines.isEmpty {
        Text("This file is empty.").font(.subheadline).foregroundStyle(.secondary)
      } else if let blocks, !showsSource {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            MarkdownText(
              markdown: "", projectPath: projectPath, blocks: blocks,
              mediaUnder: { references in
                AnyView(
                  ProjectMarkdownMedia(
                    references: references, filePath: target.path, projectPath: projectPath, host: host
                  ) { item in
                    viewingMedia = MediaTarget(items: [item], index: 0)
                  })
              }
            )
            .environment(\.openFileLink, OpenFileLinkAction { url in openPreviewLink(url) })
            let facts = facts(code, changes, size: size)
            facts.dropFirst().reduce(facts[0]) { line, fact in
              Text("\(line)\(Text(verbatim: "  ·  ").foregroundStyle(.tertiary))\(fact)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 20)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.top, 8)
          .padding(.bottom, 24)
        }
        // Text scrolled under the bar would show through its title.
        .kettuScrollEdgeHardTop()
      } else {
        CodeView(code: code, marked: target.line, changes: changes, facts: facts(code, changes, size: size))
      }
    case .notShown(let title, let detail):
      PanelEmpty(icon: .file, title: title, detail: detail).frame(maxHeight: .infinity, alignment: .top)
    case .failed(let message):
      PanelEmpty(icon: .alert, title: Text("Couldn't open this file"), detail: Text(message)) {
        Button("Try again") { Task { await load() } }
      }
      .frame(maxHeight: .infinity, alignment: .top)
    }
  }

  private var showsSource: Bool { markdownSource || atLine }

  /// Reading view or source, two marks in one capsule.
  private var viewPicker: some View {
    HStack(spacing: 2) {
      viewChoice(source: false, icon: .bookOpen, label: "Reading view")
      viewChoice(source: true, icon: .sourceCode, label: "Source view")
    }
    .kettuSensoryFeedback(.selection, trigger: showsSource)
  }

  private func viewChoice(source: Bool, icon: ImageResource, label: LocalizedStringKey) -> some View {
    let on = showsSource == source
    return Button {
      markdownSource = source
      atLine = false
    } label: {
      Image(icon: icon)
        .font(Typography.icon(19))
        .foregroundStyle(on ? Palette.ink : Palette.iconInk)
        .frame(width: 34, height: 34)
        .background(on ? Palette.selected : .clear, in: Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(label))
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  /// As the desktop tells a Markdown file.
  private static func isMarkdown(_ path: String) -> Bool {
    ["md", "markdown", "mdx"].contains((path as NSString).pathExtension.lowercased())
  }

  /// The file's folder in the project, or the project for a file at its top.
  private var folderLine: String {
    let folder = FilePath.folder(target.path)
    return folder.isEmpty ? host.projectName(projectPath) : folder + "/"
  }

  /// The line under the code: the language, how long and how large the file is, and how much of
  /// it changed since the last commit.
  private func facts(_ code: CodeLines, _ changes: CodeChanges?, size: Int) -> [Text] {
    var facts = [
      Text(
        verbatim: CodeLanguage(path: target.path)?.displayName
          ?? (Self.isMarkdown(target.path) ? "Markdown" : String(localized: "Plain text"))),
      Text("^[\(code.lines.count) line](inflect: true)"),
      Text(verbatim: Self.bytes(size)),
    ]
    if let changed = changes?.changed.count, changed > 0 {
      facts.append(Text("^[\(changed) line](inflect: true) changed since the last commit"))
    }
    return facts
  }

  private func load() async {
    state = .loading
    blocks = nil
    do {
      let path = target.path
      switch try await host.client.readFile(projectPath, path: path) {
      case .text(_, let size, let text, _, _):
        self.text = text
        // Lines changed since the last commit, for the gutter; the file shows without them when
        // the repository can't say.
        var diff: FileDiff?
        if change != nil, change?.isNew == false {
          diff = try? await host.client.fileDiff(projectPath, path: path, oldPath: nil)
        }
        let old = diff?.oldText
        let isNew = change?.isNew == true
        let markdown = Self.isMarkdown(path)
        // 代码高亮、Myers Diff 与 Markdown 解析统一放入后台线程，避免打开大文件冻结主线程。
        let (code, changes, parsedBlocks) = await Task.detached(priority: .userInitiated) {
          let code = CodeLines(text, language: CodeLanguage(path: path))
          let changes: CodeChanges? =
            isNew || old != nil ? CodeChanges(LineDiff(old: old, new: text), lineCount: code.lines.count) : nil
          let blocks = markdown ? MarkdownBlock.parse(text) : nil
          return (code, changes, blocks)
        }.value
        blocks = parsedBlocks
        state = .code(code, changes, size: size)
      case .media(_, let media):
        // The list and file-link router open pictures and videos in the viewer, so sound is what comes here.
        state =
          media.kind == .image || media.kind == .video
          ? .notShown(
            title: Text("A picture or a video"),
            detail: Text("Pictures and videos open in the viewer from the file list."))
          : .notShown(title: Text("Can't play this here"), detail: Text("Sound plays only on the host for now."))
      case .binary(_, let size):
        state = .notShown(title: Text("Binary file"), detail: Text("\(Self.bytes(size)), not shown."))
      case .tooLarge(_, let size, let limit):
        state = .notShown(
          title: Text("Too large to preview"),
          detail: Text("\(Self.bytes(size)); the preview shows files up to \(Self.bytes(limit))."))
      case .unsupported:
        state = .notShown(
          title: Text("Can't show this file"), detail: Text("This kind of file isn't shown on the phone."))
      }
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  static func bytes(_ count: Int) -> String {
    Int64(count).formatted(.byteCount(style: .file))
  }

  /// Opens a local link inside a rendered Markdown file relative to `target.path`.
  private func openPreviewLink(_ url: URL) -> Bool {
    guard let rawTarget = LocalFileLink.unwrap(url),
      let action = LocalFileLink.classify(rawTarget, projectPath: projectPath, relativeToFile: target.path)
    else { return false }
    switch action {
    case .media(let path, _):
      guard
        let resolved = LocalFileLink.resolveRelativeMedia(path, relativeToFile: target.path, projectPath: projectPath),
        let item = MediaItem(path: resolved, projectPath: projectPath, sessionId: nil)
      else { return true }
      viewingMedia = MediaTarget(items: [item], index: 0)
      return true
    case .projectFile(let relativePath, let line):
      linkedFile = FileTarget(path: relativePath, line: line)
      return true
    case .audio, .unreadable:
      return true
    }
  }
}

/// Renders inline Markdown images inside a previewed project Markdown file via `media.read`.
private struct ProjectMarkdownMedia: View {
  let references: [MediaReference]
  let filePath: String
  let projectPath: String
  let host: HostModel
  let onOpen: (MediaItem) -> Void

  var body: some View {
    WithPerceptionTracking {
      let items: [MediaItem] = references.compactMap { ref in
        guard ref.origin == .image,
          let resolved = LocalFileLink.resolveRelativeMedia(ref.path, relativeToFile: filePath, projectPath: projectPath)
        else { return nil }
        return MediaItem(path: resolved, projectPath: projectPath, sessionId: nil)
      }
      if !items.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(items) { item in
            ProjectInlinePicture(item: item, host: host, onOpen: onOpen)
          }
        }
        .padding(.top, 10)
      }
    }
  }
}

private struct ProjectInlinePicture: View {
  let item: MediaItem
  let host: HostModel
  let onOpen: (MediaItem) -> Void
  @State private var image: UIImage?
  @State private var failure: (MediaFailure?, String)?
  @State private var attempt = 0
  @Environment(\.displayScale) private var displayScale

  private struct LoadKey: Equatable {
    let id: MediaItem.Source
    let attempt: Int
    let scale: CGFloat
  }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let image {
          Button {
            onOpen(item)
          } label: {
            Image(uiImage: image)
              .resizable()
              .scaledToFit()
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5)
              )
              .frame(maxWidth: min(image.size.width, InlineMedia.largest.width), maxHeight: InlineMedia.largest.height)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text(item.name))
          .accessibilityAddTraits(.isImage)
        } else if let (kind, message) = failure {
          InlineMedia.FailureCard(name: item.name, message: message, retries: kind?.retries ?? true) {
            failure = nil
            attempt += 1
          }
        } else {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Palette.subtle)
            .frame(width: 220, height: 160)
            .overlay { ProgressView() }
        }
      }
      .task(id: LoadKey(id: item.id, attempt: attempt, scale: displayScale)) {
        image = nil
        failure = nil
        do {
          let fitted = try await MediaLoading.picture(item, host: host, fitting: InlineMedia.largest, scale: displayScale)
          guard !Task.isCancelled else { return }
          image = fitted.image
        } catch is CancellationError {
        } catch {
          guard !Task.isCancelled else { return }
          failure = (error as? MediaFailure, error.localizedDescription)
        }
      }
    }
  }
}

/// A text file to hand to the share sheet, under its own name.
private struct TextFileExport: Transferable {
  let name: String
  let text: String

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .plainText) { file in
      let folder = FileManager.default.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appending(path: file.name)
      try Data(file.text.utf8).write(to: url)
      return SentTransferredFile(url)
    }
  }
}

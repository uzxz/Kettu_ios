import KettuKit
import SwiftUI

/// A file the page pushes: its preview, at a line when a search found it there.
struct FileTarget: Hashable, Identifiable {
  var path: String
  var line: Int?

  var id: String { "\(path):\(line ?? 0)" }
}

private struct FilterKey: Equatable {
  var query: String
  var list: FileList?
}

/// The session's project on the host as a tree, read-only: changed files carry git's letter in
/// its color, folders that hold changes a dot, and the filter matches as it is typed; `?` first
/// searches inside the files on the host.
struct FilesPage: View {
  let session: SessionModel
  @State private var model: FilesModel
  @State private var opened: FileTarget?
  @State private var viewing: MediaTarget?
  @State private var showing: Showing = .all
  /// Pushes the session's terminals once Open in terminal made one.
  @State private var terminalOpened = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 34
  @ScaledMetric(relativeTo: .body) private var indent: CGFloat = 18

  /// The tree of every file, or only the files with uncommitted changes.
  private enum Showing: Hashable { case changes, all }

  /// Whether a file can be mentioned in the session's composer; not from a task's panel.
  private let mentions: Bool

  init(session: SessionModel, projectPath: String, mentions: Bool = true) {
    self.session = session
    self.mentions = mentions
    _model = State(initialValue: FilesModel(host: session.host, projectPath: projectPath))
  }

  private var host: HostModel { session.host }

  var body: some View {
    WithPerceptionTracking {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(spacing: 0) {
            filterField
            if model.query.isEmpty && !model.offline { showingPicker }
            content
          }
          .padding(.bottom, 24)
        }
        .refreshable { await model.load() }
        .scrollDismissesKeyboard(.immediately)
        .kettuOnChange(of: model.revealCount) {
          withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(model.selected, anchor: .center) }
        }
      }
      .kettuSafeAreaBar(edge: .top) {
        if model.offline {
          OfflineCapsule(host: host, since: host.cachedAt)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if !model.offline && model.query.isEmpty { viewOnlyNote }
      }
      .panelPage(Text("Files"), subtitle: host.projectName(model.projectPath))
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
      }
      .kettuNavigationDestination(item: $opened) { target in
        WithPerceptionTracking {
          FilePreview(host: host, projectPath: model.projectPath, target: target, change: model.changes[target.path])
        }
      }
      .task { await model.load() }
      .task { await model.follow() }
      .task(id: FilterKey(query: model.query, list: model.list)) { await model.update(for: model.query) }
      .onDisappear { model.stopWatching() }
      .navigationDestination(isPresented: $terminalOpened) {
        SessionPanelPage(panel: .surfaces, session: session)
      }
      .fullScreenCover(item: $viewing) { target in
        WithPerceptionTracking {
          MediaViewer(host: host, items: target.items, start: target.index) { path in
            viewing = nil
            opened = nil
            model.reveal(path)
          }
        }
      }
    }
  }

  // MARK: Parts

  private var moreMenu: some View {
    Menu {
      Toggle(isOn: $model.showHidden) {
        Label("Show hidden files", icon: .eye)
      }
      Button {
        withAnimation(reduceMotion ? nil : .kettuSnappy(duration: 0.2)) { model.collapseAll() }
      } label: {
        Label("Collapse all", icon: .shrink)
      }
      .disabled(model.expanded.isEmpty)
    } label: {
      Label("More", icon: .more)
    }
    .menuOrder(.fixed)
  }

  private var filterField: some View {
    HStack(spacing: 7) {
      Image(icon: .search).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
      TextField(
        "Filter, or ? to search in files", text: $model.query,
        prompt: (model.offline ? Text("Filter loaded files") : Text("Filter, or ? to search in files"))
          .foregroundColor(Palette.ink3)
      )
      .font(Typography.scaled(16, relativeTo: .body))
      .foregroundStyle(Palette.ink)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .submitLabel(.search)
      if !model.query.isEmpty {
        Button {
          model.query = ""
        } label: {
          Image(icon: .xCircle)
            .font(Typography.icon(16))
            .foregroundStyle(.tertiary)
            .frame(width: 32, height: 38)
        }
        .accessibilityLabel("Clear")
      }
    }
    .lineLimit(1)
    .padding(.leading, 11)
    .padding(.trailing, model.query.isEmpty ? 11 : 3)
    .frame(minHeight: 38)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.top, 6)
  }

  /// Changes with their count, or every file.
  private var showingPicker: some View {
    Segmented(selection: $showing, options: [.changes, .all], small: true) { option in
      switch option {
      case .changes:
        model.changes.isEmpty
          ? Text("Changes")
          : Text("Changes \(Text(verbatim: "\(model.changes.count)").foregroundStyle(Palette.faint))")
      case .all: Text("All files")
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 2)
  }

  /// The phone only reads; the note says to ask the agent instead.
  private var viewOnlyNote: some View {
    HStack(spacing: 6) {
      Image(icon: .eye).font(Typography.icon(15))
      Text("View only. Ask the agent to change a file.").lineLimit(1).minimumScaleFactor(0.85)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 16)
    .padding(.top, 14)
    .padding(.bottom, 6)
    .frame(maxWidth: .infinity)
    .background {
      // The tree fades out behind the note.
      LinearGradient(
        stops: [
          .init(color: Palette.app.opacity(0), location: 0),
          .init(color: Palette.app, location: 0.5),
        ], startPoint: .top, endPoint: .bottom
      )
      .ignoresSafeArea(edges: .bottom)
      .allowsHitTesting(false)
    }
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var content: some View {
    if let list = model.list {
      VStack(alignment: .leading, spacing: 0) {
        results(list)
        if list.truncated {
          note(Text("This project has more files than the list shows."))
        }
        if model.offline {
          note(
            Text(
              "Only what was opened before is here; contents search, Changes, Terminal and Devices wait for the computer."
            ))
        }
      }
    } else if model.offline {
      PanelEmpty(
        icon: .folder, title: Text("Waiting for \(host.displayName)"),
        detail: Text(
          "This iPhone hasn't loaded this project's files yet. They show once the computer is online."))
    } else if let failure = model.failure {
      PanelEmpty(icon: .folder, title: Text("Couldn't load the files"), detail: Text(failure)) {
        Button("Try again") { Task { await model.load() } }
      }
    } else {
      ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
    }
  }

  @ViewBuilder private func results(_ list: FileList) -> some View {
    if FilesModel.searchText(model.query) != nil {
      searchResults
    } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty && showing == .changes {
      if model.changes.isEmpty {
        note(Text("No uncommitted changes."))
      } else {
        LazyVStack(spacing: 0) {
          ForEach(model.changes.keys.sorted(), id: \.self) { path in fileRow(path, positions: []) }
        }
        .padding(.top, 8)
      }
    } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
      if list.paths.isEmpty {
        note(Text("No files in this project."))
      } else {
        let folders = model.changedFolders
        LazyVStack(spacing: 0) {
          ForEach(model.treeRows) { row in treeRow(row, changedFolders: folders) }
        }
        .padding(.top, 8)
      }
    } else if let filtered = model.filtered {
      if filtered.total == 0 {
        note(Text("No file matches “\(model.query.trimmingCharacters(in: .whitespaces))”."))
      } else {
        LazyVStack(spacing: 0) {
          ForEach(filtered.matches, id: \.path) { match in
            fileRow(match.path, positions: match.positions)
          }
        }
        .padding(.top, 8)
        if filtered.total > filtered.matches.count {
          note(Text("\(filtered.total - filtered.matches.count) more; type more to narrow it down."))
        }
      }
    }
  }

  private func note(_ text: Text) -> some View {
    text
      .font(.footnote)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 12)
  }

  /// A picture or video opens in the viewer, with the others in its folder to swipe through,
  /// each read with `media.read` and no session; any other file in the preview.
  private func open(_ path: String) {
    guard let item = MediaItem(path: path, projectPath: model.projectPath, sessionId: nil) else {
      opened = FileTarget(path: path)
      return
    }
    let items = model.mediaBeside(path).compactMap {
      MediaItem(path: $0, projectPath: model.projectPath, sessionId: nil)
    }
    viewing = MediaTarget(items: items, index: items.firstIndex(of: item) ?? 0)
  }

  private func treeRow(_ row: FileTree.Row, changedFolders: Set<String>) -> some View {
    let open = model.expanded.contains(row.path)
    let change = row.isFolder ? nil : model.changes[row.path]
    return Button {
      if row.isFolder {
        withAnimation(reduceMotion ? nil : .kettuSnappy(duration: 0.2)) { model.toggle(row.path) }
      } else if change != .deleted {
        self.open(row.path)
      }
    } label: {
      HStack(spacing: 8) {
        Image(icon: open ? .chevronDown : .chevronRight)
          .font(Typography.icon(13))
          .foregroundStyle(Palette.faint)
          .frame(width: Typography.iconSpace(14))
          .opacity(row.isFolder ? 1 : 0)
        if row.isFolder {
          Image(icon: open ? .folderOpen : .folder)
            .font(Typography.icon(18))
            .foregroundStyle(Palette.iconInk)
            .frame(width: Typography.iconSpace(20))
        } else {
          TreeMark(name: FilePath.name(row.path))
        }
        TreeName(name: FilePath.name(row.path), change: change, folder: row.isFolder)
        Spacer(minLength: 8)
        if let change {
          ChangeLetter(status: change)
        } else if row.isFolder && changedFolders.contains(row.path) {
          Circle().fill(Palette.limitWarn).frame(width: 6, height: 6).frame(width: 14)
            .accessibilityLabel("Holds changes")
        }
      }
      .padding(.leading, 16 + CGFloat(row.depth) * indent)
      .padding(.trailing, 20)
      .frame(minHeight: rowHeight)
    }
    .buttonStyle(PanelRowStyle(selected: model.selected == row.path))
    .contextMenu {
      if !row.isFolder && change != .deleted { fileActions(row.path) }
    } preview: {
      LiftedRow(path: row.path, change: change)
    }
    .accessibilityValue(row.isFolder ? (open ? Text("Expanded") : Text("Collapsed")) : Text(verbatim: ""))
    .id(row.path)
  }

  @ViewBuilder private func fileActions(_ path: String) -> some View {
    Button {
      UIPasteboard.general.string = Self.absolute(path, in: model.projectPath)
    } label: {
      Label("Copy path", icon: .copy)
    }
    Button {
      UIPasteboard.general.string = path
    } label: {
      Label("Copy relative path", icon: .copy)
    }
    if mentions {
      Button {
        mention(path)
      } label: {
        Label("Mention in the conversation", icon: .at)
      }
    }
    if host.terminalAllowed && !model.offline {
      Button {
        Task { await openTerminal(beside: path) }
      } label: {
        Label("Open in terminal", icon: .terminal)
      }
    }
    Divider()
    ShareLink(
      item: HostFileExport(client: host.client, projectPath: model.projectPath, path: path),
      preview: SharePreview(FilePath.name(path))
    ) {
      Label("Share…", icon: .share)
    }
  }

  /// The file's path on the computer, for pasting into a shell there.
  private static func absolute(_ path: String, in projectPath: String) -> String {
    projectPath.hasSuffix("/") ? projectPath + path : projectPath + "/" + path
  }

  /// A new terminal of the session's, started in the file's folder, then the session's terminals.
  private func openTerminal(beside path: String) async {
    guard let terminals = TerminalsModel.of(host) else { return }
    let folder = FilePath.folder(path)
    await terminals.create(
      in: model.projectPath, folder: folder.isEmpty ? nil : folder, sessionId: session.id, cols: 80, rows: 24)
    if terminals.error == nil { terminalOpened = true }
  }

  /// Adds the file to the session's draft as the desktop names a file to an agent, then goes back
  /// to the session.
  private func mention(_ path: String) {
    let draft = session.draft
    let space = draft.isEmpty || draft.last?.isWhitespace == true ? "" : " "
    session.draft = draft + space + "@" + path + " "
    dismiss()
  }

  /// A file in the filter's list: its name, the filter's characters marked, then its folder.
  private func fileRow(_ path: String, positions: [Int]) -> some View {
    let folder = FilePath.folder(path)
    let change = model.changes[path]
    return Button {
      if change != .deleted { open(path) }
    } label: {
      HStack(spacing: 8) {
        TreeMark(name: FilePath.name(path))
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Text(markedName(path, positions))
            .font(Typography.scaled(15.5, relativeTo: .body))
            .strikethrough(change == .deleted, color: .secondary)
            .foregroundStyle(change == .deleted ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ink))
            .lineLimit(1)
            .layoutPriority(1)
          if !folder.isEmpty {
            Text(folder).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .lineLimit(1).truncationMode(.head)
          }
        }
        Spacer(minLength: 8)
        if let change { ChangeLetter(status: change) }
      }
      .padding(.leading, 16)
      .padding(.trailing, 20)
      .frame(minHeight: rowHeight)
    }
    .buttonStyle(PanelRowStyle(selected: model.selected == path))
    .contextMenu {
      if change != .deleted { fileActions(path) }
    } preview: {
      LiftedRow(path: path, change: change)
    }
    .id(path)
  }

  private func markedName(_ path: String, _ positions: [Int]) -> AttributedString {
    let name = FilePath.name(path)
    let nameStart = path.unicodeScalars.count - name.unicodeScalars.count
    let marked = Set(positions.map { $0 - nameStart })
    var result = AttributedString()
    for (offset, scalar) in name.unicodeScalars.enumerated() {
      var piece = AttributedString(String(scalar))
      if marked.contains(offset) { piece.font = Typography.scaled(15.5, .semibold, relativeTo: .body) }
      result += piece
    }
    return result
  }

  // MARK: Search

  @ViewBuilder private var searchResults: some View {
    switch model.search {
    case .idle:
      note(
        model.offline
          ? Text("Searching contents needs the computer.") : Text("Type after ? to search inside the files."))
    case .searching:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Searching on \(host.displayName)…")
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 24)
      .padding(.top, 12)
    case .failed(_, let message):
      note(Text(message))
    case .done(let query, let result):
      if result.matches.isEmpty {
        note(Text("No line contains “\(query)”."))
      } else {
        let groups = Self.groups(result)
        VStack(alignment: .leading, spacing: 0) {
          Group {
            if result.truncated {
              Text(
                "The first \(result.matches.count) matches in \(groups.count) files · \(host.displayName) stopped there"
              )
            } else {
              Text(
                "^[\(result.matches.count) match](inflect: true) in ^[\(groups.count) file](inflect: true) · searched on \(host.displayName)"
              )
            }
          }
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 24)
          .padding(.top, 12)
          .padding(.bottom, 4)
          LazyVStack(spacing: 0) {
            ForEach(groups, id: \.path) { group in
              hitGroup(group.path, group.matches, query: query)
            }
          }
        }
      }
    }
  }

  private static func groups(_ result: FileSearch) -> [(path: String, matches: [FileMatch])] {
    var groups: [(path: String, matches: [FileMatch])] = []
    for match in result.matches {
      if groups.last?.path == match.path {
        groups[groups.count - 1].matches.append(match)
      } else {
        groups.append((match.path, [match]))
      }
    }
    return groups
  }

  /// One file's matches: its name, folder and count, then each line with its number.
  private func hitGroup(_ path: String, _ matches: [FileMatch], query: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        TreeMark(name: FilePath.name(path))
        Text(FilePath.name(path)).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(1)
        let folder = FilePath.folder(path)
        if !folder.isEmpty {
          Text(folder).font(.subheadline).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
        }
        Spacer(minLength: 6)
        Text(verbatim: "\(matches.count)").font(.subheadline).foregroundStyle(.secondary)
      }
      .frame(minHeight: rowHeight)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      ForEach(matches, id: \.line) { match in
        Button {
          opened = FileTarget(path: match.path, line: match.line)
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(match.line)")
              .foregroundStyle(.tertiary)
              .frame(minWidth: 24, alignment: .trailing)
            Text(marked(match.text.trimmingCharacters(in: .whitespaces), query))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            Spacer(minLength: 0)
          }
          .font(Typography.mono(12.5, relativeTo: .footnote))
          .frame(minHeight: 22)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Line \(match.line)"))
        .accessibilityValue(Text(match.text))
      }
    }
    .padding(.horizontal, 24)
    .padding(.top, 6)
    .padding(.bottom, 6)
  }

  private func marked(_ text: String, _ query: String) -> AttributedString {
    var result = AttributedString(text)
    var start = result.startIndex
    while start < result.endIndex, let range = result[start...].range(of: query, options: .caseInsensitive) {
      result[range].backgroundColor = CodeColors.match
      result[range].foregroundColor = Palette.ink
      start = range.upperBound
    }
    return result
  }
}

/// A name in the tree: a folder's in medium, a deleted file's gray and struck through.
private struct TreeName: View {
  let name: String
  let change: ChangeStatus?
  var folder = false

  var body: some View {
    Text(name)
      .font(Typography.scaled(15.5, folder ? .medium : .regular, relativeTo: .body))
      .tracking(-0.2)
      .strikethrough(change == .deleted, color: .secondary)
      .foregroundStyle(change == .deleted ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ink))
      .lineLimit(1)
      .truncationMode(.middle)
  }
}

/// A file's row lifted above its long-press menu: its mark, name, folder and git's letter.
private struct LiftedRow: View {
  let path: String
  let change: ChangeStatus?

  var body: some View {
    HStack(spacing: 8) {
      TreeMark(name: FilePath.name(path))
      TreeName(name: FilePath.name(path), change: change)
      Spacer(minLength: 8)
      let folder = FilePath.folder(path)
      if !folder.isEmpty {
        Text(folder).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
          .truncationMode(.head)
      }
      if let change { ChangeLetter(status: change) }
    }
    .padding(.horizontal, 14)
    .frame(width: 360, height: 42)
    .background(Palette.card)
  }
}

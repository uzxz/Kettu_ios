import CryptoKit
import KettuKit
import SwiftUI

/// The Files page's state: the project's files, their uncommitted changes, which folders are
/// open, and what the filter or the content search found.
@Perceptible
final class FilesModel {
  enum Search {
    case idle
    case searching(String)
    case done(String, FileSearch)
    case failed(String, String)
  }

  let host: HostModel
  let projectPath: String
  private let watch: GitWatch
  private(set) var list: FileList?
  private(set) var tree = FileTree(paths: [])
  private(set) var failure: String?
  /// Uncommitted changes by project-relative path, deleted files included.
  private(set) var changes: [String: ChangeStatus] = [:]
  var expanded: Set<String> = [] {
    didSet { Self.saved[key]?.expanded = expanded }
  }
  /// Files and folders whose name starts with a dot.
  var showHidden = UserDefaults.standard.object(forKey: "files.showHidden") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(showHidden, forKey: "files.showHidden")
      Task { await rebuildTree() }
    }
  }
  var query = ""
  private(set) var filtered: (matches: [PathMatch], total: Int)?
  private(set) var search: Search = .idle
  /// The row revealed from elsewhere, filled as selected.
  private(set) var selected: String?
  /// Bumped to scroll the selected row into view.
  private(set) var revealCount = 0

  /// A filter that matches more shows the best ones; typing more finds the rest.
  static let filterLimit = 1000

  /// What each project's page last read, kept in memory and in the caches folder, so the tree
  /// shows while the host is away.
  private struct Saved {
    var list: FileList
    var tree: FileTree
    var changes: [String: ChangeStatus]
    var expanded: Set<String>
  }

  @PerceptionIgnored private static var saved: [String: Saved] = [:]

  private var key: String { "\(host.id)\n\(projectPath)" }

  init(host: HostModel, projectPath: String) {
    self.host = host
    self.projectPath = projectPath
    watch = GitWatch(client: host.client, projectPath: projectPath)
    if let saved = Self.saved[key] {
      list = saved.list
      tree = saved.tree
      changes = saved.changes
      expanded = saved.expanded
    }
  }

  /// The host is away, not just connecting: the page shows what it read before.
  var offline: Bool {
    switch host.state {
    case .hostOffline, .unreachable: true
    default: false
    }
  }

  /// 在后台线程用 Set 合并已删除路径并过滤隐藏文件，避免大仓库主线程 O(D×N) 线性查重卡死。
  private nonisolated static func shownPaths(
    _ list: FileList, changes: [String: ChangeStatus], showHidden: Bool
  ) -> [String] {
    let existing = Set(list.paths)
    let deleted = changes.compactMap { $0.value == .deleted && !existing.contains($0.key) ? $0.key : nil }
    let paths = deleted.isEmpty ? list.paths : list.paths + deleted
    guard !showHidden else { return paths }
    return paths.filter { path in !path.split(separator: "/").contains { $0.hasPrefix(".") } }
  }

  private func rebuildTree() async {
    guard let list else { return }
    let changes = self.changes
    let showHidden = self.showHidden
    tree = await Task.detached(priority: .userInitiated) {
      let paths = Self.shownPaths(list, changes: changes, showHidden: showHidden)
      return FileTree(paths: paths)
    }.value
    save()
  }

  private nonisolated struct Stored: Codable, Sendable {
    var list: FileList
    var changes: [String: ChangeStatus]
    var expanded: Set<String>
  }

  /// Where the file trees are kept, one file per project.
  static let storeFolder = URL.cachesDirectory.appending(path: "ProjectFiles", directoryHint: .isDirectory)

  private var storeURL: URL {
    let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    return Self.storeFolder.appending(path: "\(name).json")
  }

  private func save() {
    guard let list else { return }
    Self.saved[key] = Saved(list: list, tree: tree, changes: changes, expanded: expanded)
    let stored = Stored(list: list, changes: changes, expanded: expanded)
    let url = storeURL
    Task.detached(priority: .utility) {
      try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? JSONEncoder().encode(stored).write(to: url, options: .atomic)
    }
  }

  /// What an earlier launch read, before the host answers.
  private func restore() async {
    let url = storeURL
    guard
      let stored = await Task.detached(operation: { () -> Stored? in
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
      }).value, list == nil
    else { return }
    changes = stored.changes
    expanded = stored.expanded
    list = stored.list
    await rebuildTree()
  }

  func collapseAll() { expanded = [] }

  var treeRows: [FileTree.Row] { tree.rows(open: expanded) }

  /// The folders that hold a change somewhere inside, for their dot.
  var changedFolders: Set<String> {
    var folders: Set<String> = []
    for path in changes.keys {
      var folder = FilePath.folder(path)
      while !folder.isEmpty, folders.insert(folder).inserted { folder = FilePath.folder(folder) }
    }
    return folders
  }

  /// Reads the list and the changes, as when the page opens or is pulled to refresh; this also
  /// shows the edits made outside an agent, which the host does not report.
  func load() async {
    if list == nil { await restore() }
    await loadList()
    do {
      try await showChanges(watch.status())
    } catch {
      // The tree shows without the letters when the repository cannot be read; while the host is
      // away it keeps the ones it had.
      if !offline { changes = [:] }
    }
  }

  private func loadList() async {
    do {
      let list = try await host.client.files(projectPath)
      self.list = list
      await rebuildTree()
      failure = nil
    } catch {
      failure = error.localizedDescription
    }
  }

  private func showChanges(_ status: GitStatus) async throws {
    guard status.repo != nil else {
      changes = [:]
      return
    }
    var changes: [String: ChangeStatus] = [:]
    for file in try await host.client.gitChanges(projectPath) {
      if let path = status.projectRelative(file.path) { changes[path] = file.status }
    }
    let hadDeleted = self.changes.values.contains(.deleted) || changes.values.contains(.deleted)
    self.changes = changes
    if hadDeleted { await rebuildTree() } else { save() }
  }

  /// Reads the list and the changes again whenever the project's repository changes, and after a
  /// reconnect and back in the foreground.
  func follow() async {
    for await update in host.updates() {
      do {
        guard let status = try await watch.status(after: update) else { continue }
        await loadList()
        try await showChanges(status)
      } catch {
        if !offline { changes = [:] }
      }
    }
  }

  func stopWatching() {
    let watch = watch
    Task { try? await watch.stop() }
  }

  func toggle(_ folder: String) {
    if expanded.contains(folder) { expanded.remove(folder) } else { expanded.insert(folder) }
  }

  /// Shows a file in the tree: its folders open, the filter cleared, and the row selected.
  func reveal(_ path: String) {
    query = ""
    expanded.formUnion(FilePath.foldersAbove(path))
    selected = path
    revealCount += 1
  }

  /// The words to search the contents for when the query starts with `?`, or with the full-width
  /// `？` a Chinese keyboard types; nil when the query is a filter.
  static func searchText(_ query: String) -> String? {
    guard let first = query.first, first == "?" || first == "？" else { return nil }
    return query.dropFirst().trimmingCharacters(in: .whitespaces)
  }

  /// Follows what is typed: a filter at once, a `?` search after a pause in the typing.
  func update(for query: String) async {
    guard let list else { return }
    if let text = Self.searchText(query) {
      filtered = nil
      guard !text.isEmpty else {
        search = .idle
        return
      }
      try? await Task.sleep(for: .milliseconds(250))
      if Task.isCancelled { return }
      search = .searching(text)
      do {
        let result = try await host.client.searchFiles(projectPath, query: text)
        if !Task.isCancelled { search = .done(text, result) }
      } catch {
        if !Task.isCancelled { search = .failed(text, error.localizedDescription) }
      }
    } else {
      search = .idle
      let text = query.trimmingCharacters(in: .whitespaces)
      guard !text.isEmpty else {
        filtered = nil
        return
      }
      let limit = Self.filterLimit
      let result = await Task.detached { PathFilter.filter(text, list.paths, limit: limit) }.value
      if !Task.isCancelled { filtered = result }
    }
  }

  /// The pictures and videos in a file's folder, in the tree's order, for the viewer to page through.
  func mediaBeside(_ path: String) -> [String] {
    let folder = FilePath.folder(path)
    return (list?.paths ?? [])
      .filter { FilePath.folder($0) == folder && [.image, .video].contains(FilePath.mediaKind($0)) }
      .sorted { FilePath.name($0).lowercased() < FilePath.name($1).lowercased() }
  }
}

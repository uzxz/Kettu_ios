import KettuKit
import SwiftUI

/// What a session's panel menu opens, each a page of its own.
enum SessionPanel: String, Identifiable, CaseIterable, Hashable {
  case files, changes, artifacts, surfaces, board, subSessions, requests

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .files: "Files"
    case .changes: "Changes"
    case .artifacts: "Artifacts"
    case .surfaces: "Terminals and devices"
    case .board: "Board"
    case .subSessions: "Sub-sessions"
    case .requests: "Requests"
    }
  }

  var icon: ImageResource {
    switch self {
    case .files: .folder
    case .changes: .gitCompare
    case .artifacts: .artifacts
    case .surfaces: .terminal
    case .board: .taskDaily
    case .subSessions: .subsession
    case .requests: .activity
    }
  }
}

/// What each panel page holds right now, for the ends of the menu's rows: the uncommitted changes,
/// followed as the host reports them, and the artifacts in the session's project and from the
/// session, read again each time the host says its artifacts changed. What a part held when it was
/// last opened is kept, so the panel button can show that something new landed.
@Perceptible
final class PanelSummary {
  /// The working tree's changes; nil until the repository is read, and for a folder that is not one.
  private(set) var changes: GitStatus.Changes?
  private(set) var changedFiles: Int?
  private(set) var artifacts: Int?
  private(set) var sessionArtifacts: Int?
  /// The changes and artifacts as they were when their part was last opened, or first read.
  private var seenChanges: [Int]?
  private var seenArtifacts: Int?

  var insertions: Int { changes?.insertions ?? 0 }
  var deletions: Int { changes?.deletions ?? 0 }

  /// Something changed or an artifact came since its part was last opened.
  var hasNew: Bool {
    (seenChanges != nil && seenChanges != changeKey) || (seenArtifacts != nil && seenArtifacts != artifacts)
  }

  private var changeKey: [Int]? { changedFiles.map { [$0, insertions, deletions] } }

  /// `folder` is where its files change, a session's worktree when it has one, and `projectPath`
  /// where its artifacts belong.
  func follow(_ host: HostModel, folder: String? = nil, projectPath: String, sessionId: String) async {
    let watch = GitWatch(client: host.client, projectPath: folder ?? projectPath, watcher: "panel")
    async let git: Void = followGit(host, watch)
    async let artifacts: Void = followArtifacts(host, projectPath, sessionId)
    _ = await (git, artifacts)
    Task { try? await watch.stop() }
  }

  func opened(_ panel: SessionPanel) {
    switch panel {
    case .changes: seenChanges = changeKey
    case .artifacts: seenArtifacts = artifacts
    default: break
    }
  }

  private func followGit(_ host: HostModel, _ watch: GitWatch) async {
    let updates = host.updates()
    if let status = try? await watch.status() { show(status) }
    for await update in updates {
      if let status = try? await watch.status(after: update) { show(status) }
    }
  }

  private func show(_ status: GitStatus) {
    changes = status.repo == nil ? nil : status.changes
    changedFiles = status.repo == nil ? nil : status.changeCount
    if seenChanges == nil { seenChanges = changeKey }
  }

  private func followArtifacts(_ host: HostModel, _ projectPath: String, _ sessionId: String) async {
    let events = host.events()
    await readArtifacts(host, projectPath, sessionId)
    for await event in events where ArtifactEvent(json: event) == .changed {
      await readArtifacts(host, projectPath, sessionId)
    }
  }

  private func readArtifacts(_ host: HostModel, _ projectPath: String, _ sessionId: String) async {
    guard let list = try? await host.client.artifacts() else { return }
    let mine = list.filter { $0.project == projectPath && !$0.scratch && $0.deletedAt == nil }
    artifacts = mine.count
    sessionArtifacts = mine.count { $0.sessionId == sessionId }
    if seenArtifacts == nil { seenArtifacts = artifacts }
  }
}

extension SessionPanel {
  /// The part last opened from a host's sessions, which a long press on the panel button opens.
  static func lastUsed(on hostId: String) -> SessionPanel? {
    switch UserDefaults.standard.string(forKey: "panel.last.\(hostId)") {
    // Kept from before terminals and devices shared a page, and the board took in background commands.
    case "terminal", "devices": .surfaces
    case "background": .board
    case let raw?: SessionPanel(rawValue: raw)
    case nil: nil
    }
  }

  func remember(on hostId: String) {
    UserDefaults.standard.set(rawValue, forKey: "panel.last.\(hostId)")
  }
}

/// The page a panel item pushes.
struct SessionPanelPage: View {
  let panel: SessionPanel
  let session: SessionModel

  var body: some View {
    WithPerceptionTracking {
      Group {
        switch panel {
        case .files:
          if let folder = session.folder { FilesPage(session: session, projectPath: folder) } else { ProgressView() }
        case .changes:
          if let folder = session.folder { ChangesPage(session: session, projectPath: folder) } else { ProgressView() }
        case .artifacts:
          ArtifactsView(
            scope: (session.host.summary(session.id)?.projectPath ?? session.session?.projectPath).map {
              .project(hostId: session.host.id, path: $0)
            }, sessionId: session.id)
        case .surfaces: SurfacesPage(session: session)
        case .board: BoardPage(session: session)
        case .subSessions: SubSessionsPage(session: session)
        case .requests: RequestsPage(session: session)
        }
      }
      .kettuToolbarVisibility(.hidden, for: .tabBar)
    }
  }
}

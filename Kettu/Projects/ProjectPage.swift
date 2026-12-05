import KettuKit
import SwiftUI

/// A project on a computer, pushed from the computer's Projects: what the desktop's project menu
/// does, as rows. New session, Import sessions, a terminal in the project while the owner lets
/// devices use one, Worktree settings for a Git repository, its archived sessions, and removing
/// it from Kettu, which leaves the folder on the computer.
struct ProjectPage: View {
  let host: HostModel
  let path: String
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var status: GitStatus?
  @State private var importing = false
  @State private var pickingIcon = false
  @State private var confirmRemove = false
  @State private var removing = false
  @State private var failure: String?
  /// What removing stops, read as the user asks.
  @State private var stopping: [RunningWork] = []

  private var project: Project? { host.projects.first { $0.path == path } }
  private var online: Bool { host.state.isConnected }
  /// Its sessions in Kettu: every top-level one, archived or not.
  private var sessions: [SessionSummary] {
    host.summaries.values.filter { $0.projectPath == path && $0.parentId == nil && !$0.scratch }
  }
  private var archived: Int { host.archivedSessions.count { $0.projectPath == path } }
  private var repo: Bool { status?.repo != nil }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let project {
          page(project)
        } else {
          KettuContentUnavailableView("This project is gone", image: .folderSearch)
        }
      }
      .heroPage(density: .compact, wideIcons: true)
      .failureAlert($failure, title: "Couldn't remove the project")
      .task(id: online) { await readStatus() }
    }
  }

  private func page(_ project: Project) -> some View {
    let recent = sessions.filter { !host.isArchived($0.id) }.sorted { $0.updatedAt > $1.updatedAt }
    let worktrees = Dictionary(grouping: recent.compactMap(\.worktree), by: \.path)
    return Form {
      Section {
        PageHero(
          title: Text(verbatim: project.name),
          line: Text(verbatim: NewSessionView.shortPath(project.path)).font(
            Typography.mono(14, relativeTo: .subheadline)),
          quiet: headLine
        ) {
          Button {
            pickingIcon = true
          } label: {
            ProjectIconMark(
              icon: project.icon,
              size: 34,
              fallback: .folder(repo: repo),
              defaultIconTint: Palette.iconInk,
              dynamicType: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!online)
          .accessibilityLabel(Text("Change project icon"))
        }
      }
      if !recent.isEmpty {
        Section {
          ForEach(recent.prefix(Self.sessionsShown), id: \.id) { summary in
            Button {
              app.open(.session(SessionRef(hostId: host.id, sessionId: summary.id)))
            } label: {
              ProjectSessionRow(summary: summary)
            }
            .buttonStyle(.plain)
          }
        } header: {
          CountedHeader(title: Text("Sessions"), count: recent.count)
        }
      }
      if !worktrees.isEmpty {
        Section {
          ForEach(worktrees.keys.sorted(), id: \.self) { path in
            if let group = worktrees[path], let tree = group.first {
              HStack(spacing: 12) {
                Image(icon: .gitFork).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                  Text(verbatim: tree.branch).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
                  Text(verbatim: NewSessionView.shortPath(path)).font(Typography.mono(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                  Image(icon: .sessions).font(Typography.icon(14)).foregroundStyle(Palette.faint)
                  Text(group.count, format: .number)
                }
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
              }
            }
          }
        } header: {
          CountedHeader(title: Text("Worktrees"), count: worktrees.count)
        } footer: {
          FormFootnoteMark {
            Text("Made by Kettu for its sessions.")
          }
        }
      }
      Section {
        Button {
          app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: project.path))
        } label: {
          Label("New session", icon: .newSession).fontWeight(.medium)
        }
        .labelStyle(TintedLabelStyle())
        .disabled(!online || project.missing)
        Button {
          pickingIcon = true
        } label: {
          ChevronRow {
            Label {
              Text("Customize icon…").foregroundStyle(Palette.ink)
            } icon: {
              ProjectIconMark(
                icon: project.icon,
                size: 19,
                fallback: .line(Palette.iconInk),
                defaultIconTint: Palette.iconInk
              )
            }
          }
        }
        .disabled(!online)
        Button {
          importing = true
        } label: {
          ChevronRow {
            Label {
              Text("Import sessions…").foregroundStyle(Palette.ink)
            } icon: {
              Image(icon: .download)
            }
          }
        }
        .disabled(!online || project.missing)
        if host.terminalAllowed {
          NavigationLink {
            TerminalPage(host: host, cwd: project.path, repo: repo)
          } label: {
            TwoLineLabel(title: Text("Open in terminal"), note: Text("Yours, not part of a session"), icon: .terminal)
          }
          .disabled(!online || project.missing)
        }
        if repo {
          NavigationLink {
            WorktreeSettingsPage(host: host, project: project)
          } label: {
            Label("Worktree settings…", icon: .gitFork)
          }
          .disabled(!online || project.missing)
        }
        NavigationLink {
          ArchivedSessionsView(host: host, project: project.path, repo: repo)
        } label: {
          LabeledContent {
            Text(archived, format: .number)
          } label: {
            Label("Archived sessions", icon: .archive)
          }
        }
      }
      Section {
        Button(role: .destructive, action: askRemove) {
          HStack(spacing: 8) {
            Label("Remove project…", icon: .folderRemove)
              .labelStyle(DangerLabelStyle())
            if removing { Spacer(); ProgressView() }
          }
        }
        .disabled(!online || removing)
      } footer: {
        FormFootnoteMark {
          Text("The folder and its files stay on \(host.displayName).")
        }
      }
    }
    .sheet(isPresented: $importing) { ImportSessionsSheet(host: host, project: project) }
    .sheet(isPresented: $pickingIcon) { ProjectIconPickerSheet(host: host, project: project) }
    .alert(Text("Remove \(project.name)?"), isPresented: $confirmRemove) {
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive) { remove(project) }
    } message: {
      Text(verbatim: removeMessage)
    }
  }

  private static let sessionsShown = 5

  /// Names what stops before asking, when the host can say.
  private func askRemove() {
    Task {
      let running = sessions.filter { $0.status.isRunning }.map(\.id)
      stopping = running.isEmpty ? [] : ((try? await host.client.runningWork(running)) ?? [])
      confirmRemove = true
    }
  }

  /// "MacBook Pro · main", with the branch once the repository was read.
  private var headLine: Text {
    let name = Text("\(Image(host: host.info, size: 13)) \(host.displayName)")
    guard let branch = status?.head.branch else { return name }
    return Text("\(name) · \(Text(Image(icon: .branch))) \(Text(verbatim: branch))")
  }

  /// What removing costs: the sessions that leave Kettu, the running ones that stop, and that the
  /// folder stays.
  private var removeMessage: String {
    let count = sessions.count
    let running = sessions.filter { $0.status.isRunning }
    var parts: [String] = []
    if count > 0 { parts.append(String(localized: "Its \(count) sessions leave Kettu.")) }
    let named = stopping.compactMap { work in work.title ?? host.summaries[work.sessionId]?.title }
    if !named.isEmpty {
      let list = named.prefix(3).formatted(.list(type: .and))
      parts.append(
        named.count == 1
          ? String(localized: "\(list) is running and stops.") : String(localized: "\(list) are running and stop."))
    } else if !running.isEmpty {
      parts.append(String(localized: "\(running.count) running sessions stop."))
    }
    let stay = String(localized: "The folder and its files stay on \(host.displayName).")
    return parts.isEmpty ? stay : parts.joined(separator: " ") + "\n\n" + stay
  }

  private func remove(_ project: Project) {
    removing = true
    Task {
      defer { removing = false }
      do {
        try await host.client.removeProject(project.path)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// Whether the folder is a Git repository and its branch, and the branch template shown on
  /// Worktree settings.
  private func readStatus() async {
    guard online else { return }
    let watch = GitWatch(client: host.client, projectPath: path)
    defer { Task { try? await watch.stop() } }
    status = try? await watch.status()
    if repo { await WorktreeChoice.shared.readTemplate(host.client, host: host.id, project: path) }
  }
}

/// A session on a project's page (`.erow`): its agent's mark, with a dot while it waits for the
/// user, the title, what it waits for or its branch, and the time at the end.
private struct ProjectSessionRow: View {
  let summary: SessionSummary

  private var waiting: Bool { summary.attention == .permission }

  var body: some View {
    HStack(spacing: 12) {
      Bubble(size: 30) { summary.mark }
        .overlay(alignment: .topTrailing) {
          if waiting { Circle().fill(Palette.attDot).frame(width: 9, height: 9).offset(x: 2, y: -2) }
        }
      VStack(alignment: .leading, spacing: 1) {
        Text(summary.shownTitle)
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        second.font(Typography.scaled(13, relativeTo: .footnote)).lineLimit(1)
      }
      Spacer(minLength: 8)
      Text(verbatim: RelativeTime.clock(summary.updatedAt))
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .monospacedDigit()
    }
    .padding(.vertical, 4)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var second: some View {
    if waiting {
      Text("Waiting for you").foregroundStyle(Palette.att)
    } else if let branch = summary.branch {
      Text("\(Text(Image(icon: .branch))) \(Text(verbatim: branch))").foregroundStyle(Palette.ink3)
    }
  }
}

import KettuKit
import SwiftUI

/// What the desktop's Inbox shows in its right-hand card, pushed as a page: the row's state and
/// what it is at, the way into it, what it made, its steps and its sub-sessions. Requests, reviews
/// and merges are answered once it is open.
struct OverviewDetail: View {
  let host: HostModel
  let parentId: String
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// The state it had, kept once opening it marks it read and it leaves the Overview.
  @State private var lastState: OverviewState?
  /// The computer's artifacts by id, for the kind and version of what the row made.
  @State private var artifacts: [String: ArtifactSummary] = [:]

  private var row: OverviewRow? {
    guard let node = host.homeTree.first(where: { $0.parentId == parentId }),
      let state = OverviewRow.state(node) ?? lastState
    else { return nil }
    return OverviewRow(node: node, state: state)
  }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let row {
          content(row, app.overview.facts(row, hostCount: app.hosts.count))
        } else {
          KettuContentUnavailableView("Not found", image: .eyeOff)
        }
      }
      .deskForm()
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if let row {
          Button {
            OverviewOpen.row(row, app: app, regular: sizeClass == .regular)
          } label: {
            if row.node.isTask { Text("Open task") } else { Text("Open session") }
          }
          .buttonStyle(.primary(.large, fill: true))
          .padding(8)
          .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
          .padding(.horizontal, 16)
          .padding(.bottom, 4)
        }
      }
      .navigationTitle(Text(verbatim: ""))
      .navigationBarTitleDisplayMode(.inline)
      .task(id: row.map { "\($0.state)/\($0.updatedAt)" }) {
        if let row {
          lastState = row.state
          await app.overview.refresh([row])
          await readOutputs(app.overview.facts(row, hostCount: app.hosts.count).outputs)
        }
      }
    }
  }

  /// What the outputs' rows say beyond the summaries: a pull request's title, an artifact's kind
  /// and version.
  private func readOutputs(_ outputs: [OverviewOutput]) async {
    for output in outputs {
      if case .pullRequest(let url, _, _) = output,
        let reference = URL(string: url).flatMap(GitHubReference.init(link:))
      {
        host.references.read(reference)
      }
    }
    guard outputs.contains(where: { if case .artifact = $0 { true } else { false } }),
      let list = try? await host.client.artifacts()
    else { return }
    artifacts = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
  }

  private func content(_ row: OverviewRow, _ facts: OverviewFacts) -> some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 8) {
            OverviewMark(row: row)
            HStack(spacing: 5) {
              Circle().fill(row.state.color).frame(width: 7, height: 7)
              Text(row.state.title)
            }
            .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
            .foregroundStyle(tone(row.state).ink)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(tone(row.state).tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            TimelineView(.periodic(from: .now, by: 30)) { context in
              OverviewAgo.text(row.updatedAt, now: context.date).font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          }
          Text(verbatim: facts.title)
            .font(Typography.scaled(22, .semibold, relativeTo: .title2))
            .tracking(-0.44)
            .foregroundStyle(Palette.ink)
            .padding(.top, 12)
          Text(verbatim: facts.sub())
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .padding(.top, 3)
          if !facts.now.isEmpty {
            Text(verbatim: facts.now)
              .font(Typography.scaled(16, relativeTo: .callout))
              .foregroundStyle(row.state == .you ? TaskInk.amberText : Palette.ink)
              // The kit's `.lead` lines are 1.45 high: the extra between lines and half of it
              // above the first and under the last.
              .lineSpacing(4.1)
              .padding(.vertical, 2)
              .padding(.top, 12)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 4, trailing: 20))
        .formBareRow()
      }

      if !facts.outputs.isEmpty {
        Section("To take") {
          ForEach(facts.outputs) { output in
            OverviewOutputLink(output: output, host: host) { icon, color, title in
              let look = outputLook(output, icon: icon, color: color, title: title)
              HStack(spacing: 12) {
                Image(icon: look.icon).font(Typography.icon(20)).foregroundStyle(look.color)
                  .frame(width: Typography.iconSpace(22))
                DetailLines(title: Text(verbatim: look.title), line: look.line)
                Spacer(minLength: 4)
                Image(icon: { if case .pullRequest = output { ImageResource.external } else { .chevronRight } }())
                  .font(Typography.icon(16)).foregroundStyle(Palette.faint)
              }
              .foregroundStyle(.primary)
              .contentShape(Rectangle())
            }
          }
        }
      }

      if let steps = facts.steps, steps.contains(where: { !$0.name.isEmpty }) {
        Section {
          ForEach(steps) { step in
            HStack(spacing: 12) {
              stepMark(step.look).frame(width: 22)
              Text(verbatim: step.name.isEmpty ? "…" : step.name)
                .font(Typography.scaled(15.5, relativeTo: .subheadline))
                .foregroundStyle(step.look == .todo ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
              Spacer(minLength: 4)
              if let agent = step.agentId {
                Text(verbatim: host.agentName(agent)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
              }
              if let start = step.startedAt, let end = step.endedAt {
                Text(verbatim: Elapsed.text((end - start) / 1000)).font(.footnote).foregroundStyle(.tertiary)
                  .monospacedDigit()
              }
            }
            // The kit's tight rows (`.frow.tight`), 44 points high.
            .formRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
          }
        } header: {
          Text("Steps")
          Spacer(minLength: 0)
          Text(verbatim: "\(steps.count { $0.look == .done })/\(steps.count)").fontWeight(.regular)
        }
      }

      let subs = row.subSessions
      if !subs.isEmpty {
        Section {
          ForEach(subs) { child in
            DetailSubRow(child: child, host: host)
          }
        } header: {
          Text("Sub-sessions")
          Spacer(minLength: 0)
          Text(subs.count, format: .number).fontWeight(.regular)
        }
      }
    }
  }

  private func tone(_ state: OverviewState) -> Tone {
    switch state {
    case .ready: .ok
    case .you: .warn
    case .running: .fox
    case .stopped: .bad
    }
  }

  /// A pull request by its title once gh has read it, with its number and state under it; an
  /// artifact in its kind's icon and color, with its kind and version under it.
  private func outputLook(_ output: OverviewOutput, icon: ImageResource, color: Color, title: String)
    -> (icon: ImageResource, color: Color, title: String, line: Text)
  {
    switch output {
    case .pullRequest(let url, let number, let state):
      let link = URL(string: url).flatMap(GitHubReference.init(link:))
      var name = link?.short() ?? title
      var words = state.map(Self.prState)
      if let link, case .pull(let pr) = host.references.found[link.url] {
        name = pr.title
        words = Self.prState(pr.state.rawValue)
      }
      let line = Text("Pull request #\(number)")
      return (icon, color, name, words.map { Text("\(line) · \($0)") } ?? line)
    case .artifact(let id, _):
      guard let artifact = artifacts[id] else { return (icon, color, title, Text("Artifact")) }
      let kind = artifact.kind
      return (
        kind.symbol, kind.color, title,
        Text("\(Text("Artifact")) · \(kind.shortName) · \(Text(verbatim: "v\(artifact.version)"))")
      )
    }
  }

  private static func prState(_ state: String) -> Text {
    switch state {
    case "merged": Text("Merged")
    case "closed": Text("Closed")
    case "draft": Text("Draft")
    default: Text("Open (state)")
    }
  }

  @ViewBuilder private func stepMark(_ look: StepLook) -> some View {
    switch look {
    case .done: OverviewDoneMark()
    case .running:
      RunDots(live: host.state.isConnected, dot: 3, gap: 1.6).frame(width: 18, height: 18)
        .background(Palette.attDot.opacity(0.13), in: Circle())
    case .you:
      Image(icon: .hand).font(.system(size: 12)).foregroundStyle(TaskInk.amberText)
        .frame(width: 18, height: 18).background(TaskInk.amber.opacity(0.16), in: Circle())
    case .error:
      Image(icon: .close).font(.system(size: 12)).foregroundStyle(Palette.dangerStrong)
        .frame(width: 18, height: 18).background(Palette.dangerStrong.opacity(0.13), in: Circle())
    case .waiting, .todo:
      Circle().strokeBorder(TaskInk.track, lineWidth: 1.5).frame(width: 18, height: 18)
    }
  }
}

/// A sub-session on a row's page (`.frow`): its agent's mark, its title over its agent's name, and
/// its state in a word.
private struct DetailSubRow: View {
  let child: HomeChild
  let host: HostModel
  @Environment(\.appModel) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  private var state: Text {
    guard let session = child.session else { return Text("Idle") }
    if child.waits { return Text(OverviewState.you.title) }
    if session.attention == .error || session.status == .failed { return Text(OverviewState.stopped.title) }
    if child.running { return Text(OverviewState.running.title) }
    return session.lastTurn?.reason == .endTurn ? Text("Done") : Text("Idle")
  }

  var body: some View {
    WithPerceptionTracking {
      Button {
        if let id = child.sessionId {
          app.open(SessionRef(hostId: host.id, sessionId: id), regular: sizeClass == .regular)
        }
      } label: {
        HStack(spacing: 12) {
          AgentMark(child.agentId ?? "", size: 20).frame(width: 22)
          DetailLines(
            title: Text(verbatim: child.session?.shownTitle ?? ""),
            line: Text(verbatim: host.agentName(child.agentId ?? "")))
          Spacer(minLength: 4)
          HStack(spacing: 5) {
            if child.running { RunDots(live: host.state.isConnected, dot: 3, gap: 2) }
            state
          }
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(child.waits ? AnyShapeStyle(TaskInk.amberText) : AnyShapeStyle(.secondary))
          .fixedSize()
          Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }
}

/// A row's title over its small line (`.frow` with `small`), each set 1.38 high as the kit sets
/// them: half the difference above and below each line keeps the row's pitch.
private struct DetailLines: View {
  let title: Text
  let line: Text

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      title.lineLimit(1).padding(.vertical, 1.5)
      line.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
        .padding(.top, 1)
        .padding(.vertical, 1.2)
    }
  }
}

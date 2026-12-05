import KettuKit
import SwiftUI

/// What a task delivered, a row each: its pull requests with their state, its documents, files and
/// links, then its branch. On the ended task's page in a hairline card; in the delivery block of
/// the conversation it started from, `block` rows 40 high on the block's tint with its edge above
/// each.
struct TaskDeliverableRows: View {
  let deliverables: [TaskDeliveryEntry.Deliverable]
  var branch: String?
  let host: HostModel
  var block = false
  let openDocument: (_ artifactId: String, _ version: Int) -> Void
  @Environment(\.openURL) private var openURL

  var body: some View {
    WithPerceptionTracking {
      VStack(spacing: 0) {
        ForEach(Array(deliverables.enumerated()), id: \.offset) { index, item in
          row(item, first: index == 0)
        }
        if let branch {
          TaskDeliveredRow(icon: .branch, color: Palette.iconInk, line: line(first: deliverables.isEmpty), block: block) {
            Text(verbatim: branch).font(Typography.mono(block ? 14 : 15, relativeTo: .callout))
          } end: {
            EmptyView()
          }
        }
      }
      .task(id: deliverables) {
        for case .pullRequest(let url) in deliverables {
          if let reference = URL(string: url).flatMap(GitHubReference.init(link:)) { host.references.read(reference) }
        }
      }
    }
  }

  private func line(first: Bool) -> Color? {
    block ? Palette.successEdge : first ? nil : Palette.line
  }

  @ViewBuilder private func row(_ item: TaskDeliveryEntry.Deliverable, first: Bool) -> some View {
    switch item {
    case .pullRequest(let url):
      let reference = URL(string: url).flatMap(GitHubReference.init(link:))
      let found: PullRequest? =
        if let reference, case .pull(let pr) = host.references.found[reference.url] { pr } else { nil }
      Button {
        if let link = URL(string: url) { openURL(link) }
      } label: {
        TaskDeliveredRow(
          icon: PullRequestLook.icon(found?.state.rawValue ?? "open"),
          color: found.map { PullRequestLook.color($0.state.rawValue) } ?? Palette.iconInk, line: line(first: first),
          block: block
        ) {
          Text(
            "\(Text(verbatim: reference.map { "#\($0.number)" } ?? url).fontWeight(.medium)) \(found?.title ?? "")")
        } end: {
          if let found { Text(Self.prState(found.state.rawValue)) }
        }
      }
      .buttonStyle(.plain)
    case .document(let artifactId, let version, let title):
      Button {
        openDocument(artifactId, version)
      } label: {
        TaskDeliveredRow(icon: .doc, color: Palette.iconInk, line: line(first: first), block: block) {
          Text(title).fontWeight(.medium)
        } end: {
          Text("Document · Version \(version)")
        }
      }
      .buttonStyle(.plain)
    case .file(let title, let detail, let path):
      TaskDeliveredRow(icon: .file, color: Palette.iconInk, line: line(first: first), block: block) {
        Text(title).fontWeight(.medium)
      } end: {
        Text(verbatim: detail ?? (path as NSString).lastPathComponent)
      }
    case .link(let title, let detail, let url):
      Button {
        if let link = URL(string: url) { openURL(link) }
      } label: {
        TaskDeliveredRow(icon: .link, color: Palette.iconInk, line: line(first: first), block: block) {
          Text(title).fontWeight(.medium)
        } end: {
          Text(verbatim: detail ?? URL(string: url)?.host() ?? "")
        }
      }
      .buttonStyle(.plain)
    }
  }

  static func prState(_ state: String) -> LocalizedStringKey {
    switch state {
    case "merged": "Merged"
    case "closed": "Closed"
    case "draft": "Draft"
    default: "Open (state)"
    }
  }
}

/// A row of what a task delivered, with a hairline above it in `line`'s color.
private struct TaskDeliveredRow<Title: View, End: View>: View {
  let icon: ImageResource
  let color: Color
  let line: Color?
  let block: Bool
  @ViewBuilder var title: Title
  @ViewBuilder var end: End

  var body: some View {
    HStack(spacing: block ? 9 : 10) {
      Image(icon: icon).font(Typography.icon(block ? 17 : 18)).foregroundStyle(color)
        .frame(width: Typography.iconSpace(18))
      title
        .font(.system(size: block ? 14.5 : 15))
        .foregroundStyle(block ? Palette.threadInk : Palette.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
      Spacer(minLength: 8)
      end
        .font(.system(size: block ? 12.5 : 13))
        .foregroundStyle(block ? Palette.threadMuted : Palette.ink3)
        .lineLimit(1)
        .fixedSize()
    }
    .frame(minHeight: block ? 40 : 46)
    .contentShape(Rectangle())
    .overlay(alignment: .top) {
      if let line { Rectangle().fill(line).frame(height: 0.5).padding(.leading, block ? 0 : 28) }
    }
  }
}

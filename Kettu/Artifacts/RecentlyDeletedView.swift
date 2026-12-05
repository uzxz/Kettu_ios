import KettuKit
import SwiftUI

/// What was deleted in the last 30 days, the latest deletion first, as rows: each opens, and
/// Restore puts it back. Nothing is deleted for good from the phone; the host removes it once its
/// 30 days are over.
struct RecentlyDeletedView: View {
  let model: ArtifactsModel
  let hosts: [HostModel]
  let scope: ArtifactsView.Scope?

  @Environment(\.appModel) private var app
  @State private var opened: ArtifactRef?

  private func list(_ host: HostModel) -> [ArtifactSummary] {
    (model.deleted[host.id] ?? []).filter {
      if case .project(_, let path) = scope { return $0.project == path }
      return true
    }
  }

  var body: some View {
    WithPerceptionTracking {
      let count = hosts.reduce(0) { $0 + list($1).count }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if count == 0 {
            KettuContentUnavailableView {
              Text("Nothing in Recently deleted")
            }
            .padding(.top, 60)
          }
          ForEach(hosts) { host in
            let items = list(host)
            if !items.isEmpty {
              if hosts.count > 1 {
                SectionTitle(text: Text(verbatim: host.displayName), count: items.count) { EmptyView() }
              }
              ForEach(items) { row(host, $0) }
            }
          }
          Text("Deleted artifacts stay here for 30 days, then they and every version of them are removed for good.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
        .padding(.top, 8)
        .padding(.bottom, 24)
      }
      .listGround()
      .kettuToolbarVisibility(.hidden, for: .tabBar)
      .kettuNavigationTitle(Text("Recently deleted"), subtitle: Text("\(count) artifacts"))
      .navigationBarTitleDisplayMode(.inline)
      .kettuNavigationDestination(item: $opened) { ref in
        WithPerceptionTracking {
          if let host = app.host(ref.hostId) { ArtifactViewer(host: host, id: ref.id) }
        }
      }
      // The page below stops following while this one covers it.
      .task(id: hosts.map(\.id)) { await model.follow(hosts) }
    }
  }

  /// A deleted artifact (`.drow`): its kind's tile, faded, the title, its kind and version with the
  /// days it has left, and Restore.
  private func row(_ host: HostModel, _ artifact: ArtifactSummary) -> some View {
    let days = Artifacts.daysLeft(deletedAt: artifact.deletedAt ?? 0, now: Date.now.timeIntervalSince1970 * 1000)
    return HStack(spacing: 12) {
      Button {
        opened = ArtifactRef(hostId: host.id, id: artifact.id)
      } label: {
        HStack(spacing: 12) {
          Image(icon: artifact.kind.tileIcon)
            .font(Typography.icon(20))
            .foregroundStyle(artifact.kind.color)
            .frame(width: 40, height: 40)
            .background(artifact.kind.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .opacity(0.55)
          VStack(alignment: .leading, spacing: 2) {
            Text(artifact.title)
              .font(Typography.scaled(16, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
            HStack(spacing: 5) {
              Text(verbatim: "\(artifact.kind.shortName) · v\(artifact.version)")
              Text(verbatim: "·")
              Text("\(days) days left").foregroundStyle(days <= 3 ? Palette.warning : Palette.ink3)
            }
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.faint)
            .lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      Button("Restore") { restore(host, artifact) }
        .buttonStyle(.secondary(.small))
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.vertical, 9)
    .contextMenu {
      Button {
        restore(host, artifact)
      } label: {
        Label {
          Text("Restore")
        } icon: {
          Image(icon: .undo)
        }
      }
    }
  }

  private func restore(_ host: HostModel, _ artifact: ArtifactSummary) {
    model.run { try await host.client.undeleteArtifact(artifact.id) }
  }
}

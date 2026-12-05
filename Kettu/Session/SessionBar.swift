import KettuKit
import SwiftUI

/// The session's title in the middle of the bar: the title and the chevron that says it opens the
/// session menu; under it the branch and the pull request in GitHub's state colors, or for a
/// sub-session the session it is under. A sub-agent's page has no menu: its title, and under it the
/// session it works for.
struct SessionTitleLabel: View {
  let title: String
  let branch: String?
  let pr: PullRequestRef?
  var subagentOf: String? = nil
  var subSessionOf: String? = nil
  /// The computer while it is being reached, or just back, which the line under the title says
  /// in place of the branch.
  var connecting: HostModel? = nil
  var back = false
  /// How many clients have the session open, this one included, once another has.
  var openOn = 0
  var showViewers: (() -> Void)? = nil

  var body: some View {
    WithPerceptionTracking {
      VStack(spacing: 0) {
        HStack(spacing: 6) {
          Text(title)
            .font(.headline)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if subagentOf == nil {
            Image(icon: .chevronDown)
              .font(Typography.icon(13))
              .foregroundStyle(.secondary)
              .frame(width: Typography.iconSpace(17), height: Typography.iconSpace(17))
              .background(Palette.selected, in: Circle())
          }
        }
        if let connecting {
          HStack(spacing: 6) {
            ConnectionMark(signal: back ? .online : connecting.signal, size: 6)
            Text(verbatim: back ? String(localized: "Back online") : connecting.signalSentence).lineLimit(1)
          }
          .font(.caption)
          .foregroundStyle(.secondary)
        } else if let subagentOf {
          Text("Sub-agent of \(subagentOf)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if let subSessionOf {
          Text("Sub-session of \(subSessionOf)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if branch != nil || pr != nil || openOn > 1 {
          HStack(spacing: 5) {
            if let branch {
              HStack(spacing: 4) {
                Image(icon: .branch).font(Typography.icon(12))
                Text(branch).lineLimit(1).truncationMode(.middle)
              }
            }
            if branch != nil && pr != nil {
              Text(verbatim: "·").opacity(0.5)
            }
            if let pr {
              HStack(spacing: 3) {
                Image(icon: PullRequestLook.icon(pr.state)).font(Typography.icon(13))
                  .accessibilityHidden(true)
                Text(verbatim: "#\(pr.number)").fontWeight(.medium)
              }
              .foregroundStyle(PullRequestLook.color(pr.state))
              .fixedSize()
            }
            if openOn > 1 {
              if branch != nil || pr != nil { Text(verbatim: "·").opacity(0.5) }
              Button {
                showViewers?()
              } label: {
                HStack(spacing: 3) {
                  Image(icon: .eye).font(Typography.icon(12))
                  Text(openOn, format: .number).monospacedDigit()
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
                .padding(.vertical, -6)
                .padding(.horizontal, -4)
              }
              .buttonStyle(.plain)
              .fixedSize()
            }
          }
          .font(.caption)
          .foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(title))
      .accessibilityValue(
        subagentOf.map { Text("Sub-agent of \($0)") } ?? subSessionOf.map { Text("Sub-session of \($0)") }
          ?? Text(accessibilityValue))
    }
  }

  private var accessibilityValue: String {
    var parts: [String] = []
    if let connecting { parts.append(back ? String(localized: "Back online") : connecting.signalSentence) }
    if let branch { parts.append(branch) }
    if let pr {
      parts.append(String(localized: "Pull request \(pr.number), \(PullRequestLook.stateName(pr.state))"))
    }
    if openOn > 1 { parts.append(String(localized: "Open on \(openOn) devices")) }
    return parts.joined(separator: ", ")
  }
}

/// A pull request's state in GitHub's own colors, as the session page draws it.
enum PullRequestLook {
  static func icon(_ state: String) -> ImageResource {
    switch state {
    case "merged": .merge
    case "closed": .prClosed
    case "draft": .prDraft
    default: .pr
    }
  }

  static func stateName(_ state: String) -> String {
    switch state {
    case "merged": String(localized: "merged")
    case "closed": String(localized: "closed")
    case "draft": String(localized: "draft")
    default: String(localized: "open")
    }
  }

  static func color(_ state: String) -> Color {
    switch state {
    case "merged": Palette.ghMerged
    case "closed": Palette.ghClosed
    case "draft": Palette.ghDraft
    default: Palette.ghOpen
    }
  }
}

/// The panel button: three dots, with a blue dot when something new landed in a part since it was
/// last opened.
struct PanelButtonLabel: View {
  let dot: Bool

  var body: some View {
    Image(icon: .more)
      .overlay(alignment: .topTrailing) {
        if dot { Circle().fill(Palette.control).frame(width: 7, height: 7).offset(x: 6, y: -7) }
      }
  }
}

/// A glass capsule over the top of the thread while the host is away: which computer, since when.
struct OfflineCapsule: View {
  let host: HostModel
  let since: Date?

  var body: some View {
    WithPerceptionTracking {
      let name = Text(host.displayName).fontWeight(.medium)
      HStack(spacing: 7) {
        ConnectionMark(signal: .offline)
        if let since {
          Text("\(name) is offline since \(Self.time(since))")
        } else {
          Text("\(name) is offline")
        }
      }
      .font(.footnote)
      .lineLimit(1)
      .padding(.horizontal, 12)
      .padding(.vertical, 7)
      .kettuGlass(in: Capsule())
      .padding(.horizontal, 16)
      .accessibilityElement(children: .combine)
    }
  }

  static func time(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
  }
}

/// A block of the thread rising into place when the session is entered: out of a 4 pt blur and
/// 4 pt down, 0.32 s, after `delay`. Blocks drawn later, such as earlier history, are already in place.
struct EntranceRise: ViewModifier {
  let entered: Bool
  let delay: Double

  func body(content: Content) -> some View {
    // 保留平滑的透明与位移上浮过渡，移除同时对 14 行施加动态高斯模糊造成的进页掉帧。
    content
      .opacity(entered ? 1 : 0)
      .offset(y: entered ? 0 : 4)
      .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.28).delay(delay), value: entered)
  }
}

import KettuKit
import SwiftUI

/// An agent's change to Kettu's settings while it waits in the dock: how many rows, on which
/// computer, and each row's place, name and value from old to new, with the warning a row that
/// always asks carries. Settings are the computer's, so the phone opens none of them.
struct SettingsChangeCard: View {
  let entry: SettingsChangeEntry
  let agentName: String
  let computer: String
  /// Opens the phone's page for the first setting's section, where it has one.
  var viewInSettings: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: .settings).font(Typography.icon(19)).foregroundStyle(Palette.ink2).padding(.top, 1)
        VStack(alignment: .leading, spacing: 2) {
          Text("Change \(entry.items.count) settings")
            .threadFont(16, .semibold, relativeTo: .callout)
            .foregroundStyle(Palette.ink)
          Text("\(agentName) wants to change Kettu's settings on \(computer)")
            .threadFont(14, relativeTo: .subheadline)
            .foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(entry.items.enumerated()), id: \.offset) { offset, item in
          if offset > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
          row(item)
        }
      }
      .padding(.horizontal, 12)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
      if let viewInSettings {
        Button(action: viewInSettings) {
          Label("View in Settings", icon: .external)
            .threadFont(13, .medium, relativeTo: .footnote)
            .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .requestCard()
    .waitingCard(true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Settings change request"))
  }

  private func row(_ item: SettingsChangeEntry.Item) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(verbatim: "\(item.place) \u{203A}").threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.ink3)
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: item.name).threadFont(15, relativeTo: .callout).foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Text(verbatim: item.from.text).strikethrough(color: Palette.ink3).foregroundStyle(Palette.ink3)
        Image(icon: .arrowRight).font(Typography.icon(12)).foregroundStyle(Palette.ink3)
        Text(verbatim: item.to.text).foregroundStyle(Palette.ink)
      }
      .threadFont(15, relativeTo: .callout)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text("\(item.name), from \(item.from.text) to \(item.to.text)"))
      if let warning = item.warning, !warning.isEmpty {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Image(icon: .alert).font(Typography.icon(13))
          Text(verbatim: warning).fixedSize(horizontal: false, vertical: true)
        }
        .threadFont(13, relativeTo: .footnote)
        .foregroundStyle(Palette.warning)
      }
    }
    .padding(.vertical, 10)
  }
}

/// An agent asks to use a terminal or a browser tab the user opened in its session, while the dock
/// holds the answer: what it is, and what the agent would do with it.
struct SurfaceAccessCard: View {
  let entry: SurfaceAccessEntry
  let agentId: String
  let agentName: String

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      RequestHeading(
        agentId: agentId,
        text: Text("\(Text(verbatim: agentName).fontWeight(.semibold)) wants to \(what)"))
      HStack(spacing: 9) {
        Image(icon: terminal ? .terminal : .browser).font(Typography.icon(15)).foregroundStyle(.secondary)
        Text(verbatim: entry.targetName)
          .font(terminal ? Typography.mono(14, relativeTo: .footnote) : .system(size: 14, weight: .medium))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 6)
        Text("Opened by you").threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.ink3).fixedSize()
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 38)
      .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      entry.reason
        .threadFont(14, relativeTo: .footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
    }
    .padding(14)
    .requestCard()
    .waitingCard(true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(terminal ? Text("Terminal request") : Text("Tab request"))
  }

  private var terminal: Bool { entry.surface == .terminal }

  private var what: Text {
    let words: LocalizedStringKey =
      if entry.rename != nil { "rename your terminal" } else if terminal { "use your terminal" } else { "use your tab" }
    return Text(words).fontWeight(.semibold)
  }
}

extension SurfaceAccessEntry {
  /// What the agent would do with the terminal or tab.
  var reason: Text {
    if let rename { return Text("Renames it to \(rename).") }
    if surface == .terminal {
      return readOnly == true
        ? Text("Reads its recent output.")
        : Text("Reads its recent output and types commands into it. Passwords stay yours to type.")
    }
    return readOnly == true
      ? Text("Reads the page.")
      : Text("Reads the page and clicks and types in it, with your sign-ins.")
  }
}

extension SettingsChangeEntry {
  /// The phone's page for the computer's settings this change is in, where it has one.
  var hostPage: HostPage? {
    switch items.first?.section {
    case "agents": .agents
    case "harnesses": .harnesses
    case "remote": .remote
    default: nil
    }
  }
}

import KettuKit
import SwiftUI

// The composer's mode menu, a small card rather than the system's menu: a selection's check sits
// at the end of its row in the accent blue. In a session it opens over the thread right at its
// button (ComposerArea); New session shows the same card as a popover. The model menu is in
// ModelMenu.swift.

/// A mode's icon, from its value or name: ask, accept edits, plan, auto or full access.
enum ModeIcon {
  /// The mode's icon.
  static func icon(_ value: String, name: String = "") -> ImageResource {
    let text = "\(value) \(name)".lowercased()
    if isFullAccess(value, name: name) { return .alert }
    if text.contains("plan") || text.contains("read") { return .eye }
    if text.contains("accept") { return .edit }
    if text.contains("auto") { return .shieldCheck }
    return .shield
  }

  /// A mode that never asks, which the menu draws in red and allows only after Face ID when the
  /// app lock asks for it.
  static func isFullAccess(_ value: String, name: String = "") -> Bool {
    let text = "\(value) \(name)".lowercased()
    return ["bypass", "full", "yolo", "danger"].contains { text.contains($0) }
  }
}

/// The mode button: its icon and name, or the icon alone where the row needs the room.
struct ModeChipLabel: View {
  let mode: ConfigOption
  var compact = false

  var body: some View {
    let full = ModeIcon.isFullAccess(mode.stringValue ?? "", name: mode.valueName)
    HStack(spacing: 5) {
      Image(icon: ModeIcon.icon(mode.stringValue ?? "", name: mode.valueName))
        .font(Typography.icon(18))
      if !compact { Text(mode.valueName).fontWeight(.medium).fixedSize() }
    }
    .foregroundStyle(full ? Palette.dangerStrong : Palette.ink)
  }
}

/// The permission mode menu: a heading, then each mode's icon, name and what it allows, the
/// current one checked. Full access comes last in red, only where the agent offers it, and choosing
/// it waits for Face ID when the app lock asks for it.
struct ModeMenu: View {
  let option: ConfigOption
  var running = false
  var maxHeight: CGFloat? = nil
  let pick: (String) -> Void

  init(option: ConfigOption, running: Bool = false, maxHeight: CGFloat? = nil, pick: @escaping (String) -> Void) {
    self.option = option
    self.running = running
    self.maxHeight = maxHeight
    self.pick = pick
  }

  var body: some View {
    WithPerceptionTracking {
      let choices = option.choices ?? []
      let plain = choices.filter { !ModeIcon.isFullAccess($0.value, name: $0.name) }
      let full = choices.filter { ModeIcon.isFullAccess($0.value, name: $0.name) }
      MenuCard(maxHeight: maxHeight, scrollToID: option.stringValue) {
        ForEach(plain, id: \.value) { row($0, full: false).id($0.value) }
        if !full.isEmpty {
          if !plain.isEmpty { MenuRule() }
          ForEach(full, id: \.value) { row($0, full: true).id($0.value) }
        }
      } header: {
        Text("Permission mode")
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 12)
          .padding(.top, 6)
          .padding(.bottom, 4)
      }
      .frame(maxWidth: 330)
      .disabled(option.idleOnly == true && running)
      .kettuSensoryFeedback(.selection, trigger: option.stringValue)
    }
  }

  private func row(_ choice: ConfigOption.Choice, full: Bool) -> some View {
    let selected = option.stringValue == choice.value
    let tint = full ? Palette.dangerStrong : Palette.ink
    return Button {
      guard !selected else { return pick(choice.value) }
      if full {
        Task { if await AppLock.mayChooseFullAccess() { pick(choice.value) } }
      } else {
        pick(choice.value)
      }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 11) {
        Image(icon: ModeIcon.icon(choice.value, name: choice.name))
          .font(Typography.icon(18))
          .foregroundStyle(full ? AnyShapeStyle(Palette.dangerStrong) : AnyShapeStyle(Palette.iconInk))
          .frame(width: Typography.iconSpace(20))
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(choice.name)
            .font(Typography.body.weight(selected ? .medium : .regular))
            .foregroundStyle(tint)
          if let description = choice.description, !description.isEmpty {
            Text(description)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(full ? AnyShapeStyle(Palette.dangerStrong.opacity(0.85)) : AnyShapeStyle(Palette.ink3))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        Spacer(minLength: 8)
        if selected {
          Image(icon: .check).font(Typography.icon(16, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 42)
      .background(selected ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(Rectangle())
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }
    .buttonStyle(MenuCardRowStyle())
    .accessibilityHint(Text(choice.description ?? ""))
  }
}

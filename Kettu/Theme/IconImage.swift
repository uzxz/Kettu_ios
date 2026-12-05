import SwiftUI

/// How far icons and marks grow with the text: as far as body text does at the largest standard
/// size, so they keep within their rows, discs and tiles at the accessibility sizes, where only
/// the words grow on.
enum IconGrowth {
  static let largest: CGFloat = 23.0 / 17.0
}

extension Image {
  /// A kit icon, hidden from VoiceOver since the control or the words beside it say what it
  /// means; give `label` to the rare icon that carries meaning on its own.
  nonisolated init(icon: ImageResource, label: Text? = nil) {
    guard let name = ImageResource.iconNames[icon] else {
      self.init(icon)
      return
    }
    if let label {
      self.init(name, bundle: nil, label: label)
    } else {
      self.init(decorative: name, bundle: nil)
    }
  }
}

extension Label where Title == Text, Icon == Image {
  /// iOS 16.4+ 兼容的 `Label(_:image:)` 替代，避免调用 iOS 17+ 专属的 `ImageResource` 构造器。
  nonisolated init(_ titleKey: LocalizedStringKey, icon: ImageResource) {
    self.init {
      Text(titleKey)
    } icon: {
      Image(icon: icon)
    }
  }

  /// iOS 16.4+ 兼容的字符串标题 `Label` 构造器。
  nonisolated init<S: StringProtocol>(_ title: S, icon: ImageResource) {
    self.init {
      Text(title)
    } icon: {
      Image(icon: icon)
    }
  }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
  /// iOS 16.4+ 兼容的 `Button(_:image:role:action:)` 替代，避免调用 iOS 17+ 专属构造器。
  init(
    _ titleKey: LocalizedStringKey,
    icon: ImageResource,
    role: ButtonRole? = nil,
    action: @escaping () -> Void
  ) {
    self.init(role: role, action: action) {
      SwiftUI.Label(titleKey, icon: icon)
    }
  }

  /// iOS 16.4+ 兼容的字符串标题 `Button` 构造器。
  init<S: StringProtocol>(
    _ title: S,
    icon: ImageResource,
    role: ButtonRole? = nil,
    action: @escaping () -> Void
  ) {
    self.init(role: role, action: action) {
      SwiftUI.Label(title, icon: icon)
    }
  }
}

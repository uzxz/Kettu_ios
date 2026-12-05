import CoreText
import SwiftUI
import KettuKit
import UIKit

/// The kit's type: the system font everywhere, SF Mono for code, paths and commands, and Source
/// Serif 4 only for New session's greeting, the first run and an artifact's documents. Chinese
/// falls back to the system font in every role. Every size follows Dynamic Type.
enum Typography {
  /// The bundled faces carry only their Latin subset; other scripts fall back to the system font.
  static func registerFonts() {
    let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
    for url in urls {
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
  }

  /// The text size picked on Appearance, or nil while Kettu follows iOS. UIKit's metrics read
  /// iOS's own size, not a window's, so every size measured through them passes it.
  nonisolated(unsafe) static var sizeTraits: UITraitCollection? {
    didSet { scaledFonts.withLock { $0.removeAll() } }
  }

  /// `font` scaled like `style` at Kettu's text size.
  static func scale(_ font: UIFont, like style: UIFont.TextStyle, maximumPointSize: CGFloat? = nil) -> UIFont {
    let metrics = UIFontMetrics(forTextStyle: style)
    guard let maximumPointSize else { return metrics.scaledFont(for: font, compatibleWith: sizeTraits) }
    return metrics.scaledFont(for: font, maximumPointSize: maximumPointSize, compatibleWith: sizeTraits)
  }

  nonisolated private struct FontKey: Hashable {
    let size: CGFloat
    let weight: CGFloat
    let mono: Bool
    let style: UIFont.TextStyle
    let maximum: CGFloat?
  }

  nonisolated private struct ScaledFont: @unchecked Sendable {
    let ui: UIFont
    let font: Font
  }

  /// Fonts scaled at the text size now, which views ask for on every draw; emptied when the text
  /// size changes.
  nonisolated private static let scaledFonts = KettuMutex<[FontKey: ScaledFont]>([:])

  private static func scaledFont(
    _ size: CGFloat, _ weight: UIFont.Weight, mono: Bool = false, like style: UIFont.TextStyle,
    maximumPointSize: CGFloat? = nil
  ) -> ScaledFont {
    let key = FontKey(size: size, weight: weight.rawValue, mono: mono, style: style, maximum: maximumPointSize)
    if let known = scaledFonts.withLock({ $0[key] }) { return known }
    let base: UIFont =
      mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    let ui = scale(base, like: style, maximumPointSize: maximumPointSize)
    let made = ScaledFont(ui: ui, font: Font(ui))
    scaledFonts.withLock { $0[key] = made }
    return made
  }

  /// The system font at `size` and `weight` scaled like `style`, as UIKit text takes it.
  static func system(_ size: CGFloat, _ weight: UIFont.Weight = .regular, like style: UIFont.TextStyle) -> UIFont {
    scaledFont(size, weight, like: style).ui
  }

  /// The system font of `style` at Kettu's text size.
  static func preferred(_ style: UIFont.TextStyle) -> UIFont {
    .preferredFont(forTextStyle: style, compatibleWith: sizeTraits)
  }

  // MARK: The scale

  /// A tab root's opening sentence (`.hello`), 26 / 600.
  static var hello: Font { scaled(26, .semibold, relativeTo: .title) }
  /// A page's own title, 28 / 600.
  static let pageTitle = Font.title.weight(.semibold)
  /// A bar's or a sheet's title, 17 / 600.
  static let navTitle = Font.headline
  /// A row's title and a reply's text, 16.
  static let rowTitle = Font.callout.weight(.medium)
  static let body = Font.callout
  /// A row's facts, a bar's second line, a group's footer, 13.
  static let facts = Font.footnote
  /// A list section's title (`.sec`), 13.5 / 500.
  static var section: Font { scaled(13.5, .medium, relativeTo: .footnote) }
  /// A button's label at each size: 13.5, 15 and 16 / 600.
  static var buttonSmall: Font { scaled(13.5, .medium, relativeTo: .footnote) }
  static var button: Font { scaled(15, .medium, relativeTo: .subheadline) }
  static let buttonLarge = Font.callout.weight(.semibold)
  /// A pill's label, 12.5 / 500, and a tag's, 11 / 500.
  static var pill: Font { scaled(12.5, .medium, relativeTo: .caption) }
  static var tag: Font { scaled(11, .medium, relativeTo: .caption2) }

  /// The serif of the greeting and the first run.
  static func prose(_ size: CGFloat = 17, relativeTo style: Font.TextStyle = .body) -> Font {
    .custom("Source Serif 4", size: size, relativeTo: style)
  }

  /// SF Mono at `size`, scaled like `style`.
  static func mono(_ size: CGFloat = 14, relativeTo style: Font.TextStyle = .callout, weight: UIFont.Weight = .regular)
    -> Font
  {
    scaledFont(size, weight, mono: true, like: style.uiStyle).font
  }

  /// A command or a path inside a card or a step.
  static var code: Font { mono(13, relativeTo: .footnote) }

  /// The system font at a size the text styles do not have, scaled like `style`.
  static func scaled(_ size: CGFloat, _ weight: UIFont.Weight = .regular, relativeTo style: Font.TextStyle) -> Font {
    scaledFont(size, weight, like: style.uiStyle).font
  }

  // MARK: Icons

  /// A kit icon drawn `size` points at the default text size, following Kettu's text size.
  static func icon(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> Font {
    scaledFont(size, weight, like: .body, maximumPointSize: size * IconGrowth.largest).font
  }

  /// A frame's `length` around an icon, grown as `icon(_:_:)` grows its icon.
  static func iconSpace(_ length: CGFloat) -> CGFloat {
    let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: length, compatibleWith: sizeTraits)
    return min(scaled, length * IconGrowth.largest)
  }
}

extension Font.TextStyle {
  var uiStyle: UIFont.TextStyle {
    switch self {
    case .largeTitle: .largeTitle
    case .title: .title1
    case .title2: .title2
    case .title3: .title3
    case .headline: .headline
    case .subheadline: .subheadline
    case .callout: .callout
    case .footnote: .footnote
    case .caption: .caption1
    case .caption2: .caption2
    default: .body
    }
  }
}

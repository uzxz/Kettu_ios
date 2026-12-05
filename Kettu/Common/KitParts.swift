import SwiftUI

// The kit's small parts (`.pill`, `.tag`, `.chip`, `.tile`, `.seg`, `.banner`, `.card`,
// `.search`, `.hello`): status pills, kind tags, filter chips, icon tiles, the segmented control,
// banners, cards and a tab root's opening sentence.

/// The kit's tones, shared by pills, tiles and banners.
enum Tone {
  case neutral, ok, warn, bad, fox, blue, violet, merged

  var ink: Color {
    switch self {
    case .neutral: Palette.info
    case .ok: Palette.success
    case .warn: Palette.warning
    case .bad: Palette.danger
    case .fox: Palette.att
    case .blue: Palette.primaryInk
    case .violet: Palette.violet
    case .merged: Palette.merged
    }
  }

  var tint: Color {
    switch self {
    case .neutral: Palette.infoTint
    case .ok: Palette.successTint
    case .warn: Palette.warningTint
    case .bad: Palette.dangerTint
    case .fox: Palette.attTint
    case .blue: Palette.primaryBg
    case .violet: Palette.violetTint
    case .merged: Palette.mergedTint
    }
  }
}

/// A state in words on its tint (`.pill`), such as Done, Needs you, Your step, Failed or Auto;
/// `outline` draws only the hairline.
struct Pill: View {
  let text: Text
  var tone: Tone = .neutral
  var icon: ImageResource?
  var outline = false

  init(_ text: Text, tone: Tone = .neutral, icon: ImageResource? = nil, outline: Bool = false) {
    self.text = text
    self.tone = tone
    self.icon = icon
    self.outline = outline
  }

  init(_ key: LocalizedStringKey, tone: Tone = .neutral, icon: ImageResource? = nil, outline: Bool = false) {
    self.init(Text(key), tone: tone, icon: icon, outline: outline)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    HStack(spacing: 4) {
      if let icon { Image(icon: icon).font(Typography.icon(13)) }
      text.lineLimit(1)
    }
    .font(Typography.pill)
    .foregroundStyle(outline ? Palette.ink2 : tone.ink)
    .padding(.horizontal, 8)
    .frame(minHeight: 22)
    .background {
      if outline {
        shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5)
      } else {
        shape.fill(tone.tint)
      }
    }
    .fixedSize()
  }
}

/// A tiny outlined tag of a kind (`.tag`), such as Skill or MCP.
struct KindTag: View {
  let text: Text
  var icon: ImageResource?

  init(_ text: Text, icon: ImageResource? = nil) {
    self.text = text
    self.icon = icon
  }

  init(_ key: LocalizedStringKey, icon: ImageResource? = nil) {
    self.init(Text(key), icon: icon)
  }

  var body: some View {
    HStack(spacing: 3) {
      if let icon { Image(icon: icon).font(Typography.icon(11)) }
      text.lineLimit(1)
    }
    .font(Typography.tag)
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 5)
    .frame(minHeight: 18)
    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5))
    .fixedSize()
  }
}

/// A filter chip (`.chip`): gray, or the ink fill while chosen; `large` 36 points high, for chips
/// a sheet offers as its choices.
struct FilterChip: View {
  let title: Text
  var icon: ImageResource?
  let on: Bool
  var large = false
  /// On the gray desk, where the sunk gray would not show: `--bg-selected` instead.
  var desk = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let icon { Image(icon: icon).font(Typography.icon(15)) }
        title.lineLimit(1)
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(on ? Palette.onFill : Palette.ink2)
      .padding(.horizontal, large ? 14 : 12)
      .frame(minHeight: large ? 36 : 32)
      .background(on ? Palette.inkFill : desk ? Palette.selected : Palette.subtle, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// An icon on a rounded tile (`.tile`): 40 points, or `.small` 28, `.tiny` 22, `.large` 56,
/// `.xlarge` 64.
struct Tile: View {
  enum Size {
    case tiny, small, regular, large, xlarge

    var side: CGFloat {
      switch self {
      case .tiny: 22
      case .small: 28
      case .regular: 40
      case .large: 56
      case .xlarge: 64
      }
    }

    var radius: CGFloat {
      switch self {
      case .tiny: 6
      case .small: 8
      case .regular: 11
      case .large: 15
      case .xlarge: 17
      }
    }
  }

  let icon: ImageResource
  /// Nil for the sunk gray tile.
  var tone: Tone?
  var size: Size = .regular
  /// White with the card's ring instead of the sunk gray.
  var white = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
    Image(icon: icon)
      .font(.system(size: size.side * 0.48))
      .foregroundStyle(tone?.ink ?? Palette.ink2)
      .frame(width: size.side, height: size.side)
      .background {
        if white {
          Color.clear.raised(.card, in: shape)
        } else {
          shape.fill(tone?.tint ?? Palette.subtle).overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
        }
      }
  }
}

/// A mark of its own on the tile's shape, such as a computer's system or an agent's mark.
struct MarkTile<Content: View>: View {
  var size: Tile.Size = .regular
  var white = false
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
    content
      .foregroundStyle(Palette.ink2)
      .frame(width: size.side, height: size.side)
      .background {
        if white {
          Color.clear.raised(.card, in: shape)
        } else {
          shape.fill(Palette.subtle).overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
        }
      }
  }
}

/// The kit's segmented control (`.seg`): a gray track with the chosen segment lifted on it; with
/// `glass`, a capsule of Liquid Glass for a bar; `large` the 36-point segments of a sheet's or a
/// page's main choice (`.seg.lg`). A choice gives a selection haptic.
struct Segmented<Value: Hashable>: View {
  @Binding var selection: Value
  let options: [Value]
  var small = false
  var glass = false
  var large = false
  let label: (Value) -> Text
  @Namespace private var lift

  init(
    selection: Binding<Value>, options: [Value], small: Bool = false, glass: Bool = false, large: Bool = false,
    label: @escaping (Value) -> Text
  ) {
    _selection = selection
    self.options = options
    self.small = small
    self.glass = glass
    self.large = large
    self.label = label
  }

  var body: some View {
    let inner: CGFloat = glass ? 16 : 9
    // Tighten horizontal padding and allow slightly tighter scaling when 5+ segments share compact width.
    let compact = !glass && small && options.count >= 5
    HStack(spacing: 0) {
      ForEach(options, id: \.self) { option in
        let on = option == selection
        Button {
          selection = option
        } label: {
          label(option)
            .font(Typography.scaled(small ? 13 : large ? 14.5 : 14, .medium, relativeTo: .subheadline))
            .foregroundStyle(on ? Palette.ink : Palette.ink2)
            .lineLimit(1)
            .allowsTightening(true)
            .minimumScaleFactor(compact ? 0.72 : 0.8)
            .padding(.horizontal, glass ? 14 : compact ? 4 : 6)
            .frame(maxWidth: glass ? nil : .infinity, minHeight: small ? 28 : large ? 36 : 32)
            .background {
              if on {
                RoundedRectangle(cornerRadius: inner, style: .continuous)
                  .fill(Palette.raised)
                  .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
                  .matchedGeometryEffect(id: "on", in: lift)
              }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
    .padding(glass ? 3 : 2)
    .background {
      if glass {
        Color.clear.kettuGlass(in: RoundedRectangle(cornerRadius: 19, style: .continuous))
      } else {
        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.subtle)
      }
    }
    .animation(.kettuSnappy(duration: 0.22), value: selection)
    .kettuSensoryFeedback(.selection, trigger: selection)
    // One element around the segments, so a label the caller gives names the control once instead
    // of being read on every segment.
    .accessibilityElement(children: .contain)
  }
}

/// A note in a tinted box (`.banner`): an icon and a line or two.
struct Banner<Content: View>: View {
  var tone: Tone?
  var icon: ImageResource?
  @ViewBuilder var content: Content

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      if let icon { Image(icon: icon).font(Typography.icon(17)) }
      content.frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(Typography.scaled(14, relativeTo: .subheadline))
    .foregroundStyle(tone?.ink ?? Palette.ink2)
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .background(tone?.tint ?? Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}

extension View {
  /// The kit's card (`.card`): white, radius 18, the hairline ring; `sunk` for the gray one and
  /// `attention` for one that waits for the user.
  func kitCard(padding: CGFloat? = 14, sunk: Bool = false, attention: Bool = false, radius: CGFloat = 18)
    -> some View
  {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return self.padding(padding ?? 0)
      .background {
        if sunk {
          shape.fill(Palette.subtle)
        } else {
          Color.clear.raised(.card, in: shape)
        }
      }
      .overlay {
        if attention { shape.strokeBorder(Palette.attRing, lineWidth: 1) }
      }
  }
}

/// A tab root's opening sentence (`.hello`) and the line under it (`.hello-sub`).
struct TabHello<Sub: View>: View {
  let title: Text
  @ViewBuilder var sub: Sub

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      title.font(Typography.hello).foregroundStyle(Palette.ink).lineLimit(2)
      sub.font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink2).lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 20)
    .padding(.top, 8)
  }
}

/// A search field on the sunk gray (`.search`).
struct SearchField: View {
  let prompt: Text
  @Binding var text: String
  /// White with the card's ring, for a field on the gray desk.
  var raised = false
  /// `--bg-selected` instead of the sunk gray, for a field on the gray desk among its chips.
  var desk = false

  var body: some View {
    HStack(spacing: 7) {
      Image(icon: .search).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
      TextField(text: $text, prompt: prompt.foregroundStyle(Palette.faint)) { prompt }
        .font(Typography.body)
        .foregroundStyle(Palette.ink)
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(icon: .xCircle).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear")
      }
    }
    .padding(.horizontal, 11)
    .frame(minHeight: 38)
    .background {
      let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
      if raised { Color.clear.raised(.card, in: shape) } else { shape.fill(desk ? Palette.selected : Palette.subtle) }
    }
  }
}

@available(iOS 17.0, *)
extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
  /// An empty or failed state led by a kit icon.
  init(_ title: LocalizedStringKey, image: ImageResource, description: Text? = nil) {
    self.init {
      SwiftUI.Label(title, image: image)
    } description: {
      description
    }
  }

  init(verbatim title: String, image: ImageResource, description: Text? = nil) {
    self.init {
      SwiftUI.Label {
        Text(verbatim: title)
      } icon: {
        Image(icon: image)
      }
    } description: {
      description
    }
  }
}

/// A choice row (`.opt`): white with a strong hairline, radius 14; once chosen, ringed in the
/// control blue on its tint. `dashed` is Something else, waiting for words; `compact` the tighter
/// row of a request card (`.nq-opts .opt`).
struct OptionStyle: ButtonStyle {
  var selected = false
  var dashed = false
  var compact = false

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    configuration.label
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, compact ? 11 : 12)
      .padding(.vertical, compact ? 9 : 11)
      .background(selected ? Palette.controlTint : dashed ? .clear : Palette.card, in: shape)
      .overlay {
        if selected {
          shape.strokeBorder(Palette.control, lineWidth: 1.5)
        } else if dashed {
          shape.strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        } else {
          shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5)
        }
      }
      .opacity(configuration.isPressed ? 0.75 : 1)
      .contentShape(shape)
  }
}

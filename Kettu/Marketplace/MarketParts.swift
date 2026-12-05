import KettuKit
import SwiftUI

// What the Marketplace's pages are drawn with: an item's tile, its row with the facts line and two
// lines of description, the installed mark at a row's end, a group's count and its folded rest,
// and the sheets' parts.

/// The tile's sizes: the folded row's 20, a sheet head's 28, the suggestion card's 32, a row's 40,
/// a page's 56 and a listing head's 64.
enum MarketTileSize {
  case tiny, small, row, list, large, xlarge

  var side: CGFloat {
    switch self {
    case .tiny: 20
    case .small: 28
    case .row: 32
    case .list: 40
    case .large: 56
    case .xlarge: 64
    }
  }

  var radius: CGFloat {
    switch self {
    case .tiny: 6
    case .small, .row: 8
    case .list: 11
    case .large: 15
    case .xlarge: 17
    }
  }

  var glyph: CGFloat {
    switch self {
    case .tiny: 12
    case .small: 16
    case .row: 18
    case .list: 22
    case .large: 30
    case .xlarge: 32
    }
  }
}

/// A product's hue on its tile (`.tile.p-*`): a 14% tint of the ground with the glyph in the same
/// hue, so a tile never needs a letter.
enum MarketHue: Int, CaseIterable {
  case blue, violet, teal, amber, pink, slate, fox

  private var hex: UInt32 { self == .fox ? 0xF2581B : Palette.seriesHex[rawValue] }

  var ground: Color {
    Color(light: Self.mix(hex, 0.14, 0xFFFFFF), dark: Self.mix(hex, 0.14, 0x212124))
  }

  var ink: Color {
    Color(light: Self.mix(hex, 0.76, 0x1F1F1F), dark: Self.mix(hex, 0.76, 0xE9E9EA))
  }

  var ring: Color { Color(light: hex, 0.24, dark: hex, 0.24) }

  /// The same hue for the same name on every launch and every device.
  static func of(_ key: String) -> MarketHue {
    var hash: UInt32 = 5381
    for scalar in key.unicodeScalars { hash = (hash &* 33) ^ scalar.value }
    return allCases[Int(hash % UInt32(allCases.count))]
  }

  private static func mix(_ a: UInt32, _ amount: Double, _ b: UInt32) -> UInt32 {
    func channel(_ shift: UInt32) -> UInt32 {
      let x = Double((a >> shift) & 0xFF)
      let y = Double((b >> shift) & 0xFF)
      return UInt32((x * amount + y * (1 - amount)).rounded()) << shift
    }
    return channel(16) | channel(8) | channel(0)
  }
}

/// What a tile shows: a service's mark, a plugin's own logo, a remote server's site icon, an icon
/// in a product's hue, an icon on the sunk gray, an agent's mark for its own plugin, or Kettu's
/// icon for what Kettu builds in.
enum MarketTileArt {
  case mark(BrandMark)
  case logo(UIImage)
  case site(UIImage)
  case tinted(ImageResource, MarketHue)
  case glyph(ImageResource)
  case agent(String)
  case kettu

  private static let skills: [String: (ImageResource, MarketHue)] = [
    "pdf": (.pdf, .fox), "docx": (.doc, .blue), "xlsx": (.table, .teal), "pptx": (.slides, .amber),
    "webapp-testing": (.test, .teal), "mcp-builder": (.mcp, .slate), "skill-creator": (.sparkles, .violet),
    "frontend-design": (.paint, .pink), "canvas-design": (.design, .pink), "algorithmic-art": (.shapes, .violet),
    "theme-factory": (.paint, .amber), "brand-guidelines": (.bookmark, .fox), "slack-gif-creator": (.image, .pink),
    "internal-comms": (.chat, .blue), "web-artifacts-builder": (.globe, .teal), "doc-coauthoring": (.edit, .blue),
  ]

  private static let workflows: [(Regex<Substring>, ImageResource)] = [
    (/bug|fix/, .bug), (/feature|ship|launch/, .rocket), (/secur|audit/, .shieldCheck),
    (/front|back|stack/, .layers), (/refactor/, .repeat), (/test/, .test), (/design/, .design),
    (/doc|write/, .book), (/release|check/, .plan), (/review/, .review), (/research/, .research),
  ]

  static let server = ImageResource.mcp
  static let plugin = ImageResource.puzzle
  static let workflow = ImageResource.flow

  /// A Kettu Marketplace listing's tile, by its kind and name.
  static func community(kind: String, slug: String) -> MarketTileArt {
    let hue = MarketHue.of(slug)
    switch kind {
    case "skill": return skills[slug].map { .tinted($0.0, $0.1) } ?? .tinted(.sparkles, hue)
    case "agent-plugin", "plugin": return .tinted(plugin, hue)
    case "workflow": return .tinted(workflowIcon(slug), hue)
    default: return .tinted(server, hue)
    }
  }

  /// A workflow's icon from what its name says it does.
  static func workflowIcon(_ name: String) -> ImageResource {
    let words = name.lowercased()
    return workflows.first { words.contains($0.0) }?.1 ?? workflow
  }

  static func of(_ item: MarketItem, site: UIImage? = nil) -> MarketTileArt {
    switch item {
    case .server(let server):
      if let mark = BrandMark.named(server.brand) { return .mark(mark) }
      if let site { return .site(site) }
      return .tinted(Self.server, MarketHue.of(server.id))
    case .kept(let kept):
      if let listing = CommunityIds.listing(of: kept.id) { return .tinted(Self.server, MarketHue.of(listing)) }
      if let mark = BrandMark.named(kept.name) { return .mark(mark) }
      if let site { return .site(site) }
      return .tinted(Self.server, MarketHue.of(kept.id))
    case .skill(let skill): return skillArt(skill.name)
    case .keptSkill(let skill): return skillArt(skill.name)
    }
  }

  static func skillArt(_ name: String) -> MarketTileArt {
    skills[name].map { .tinted($0.0, $0.1) } ?? .tinted(.sparkles, MarketHue.of(name))
  }
}

/// An item's tile (`.tile`), never a letter; 32 points unless a size is given.
struct MarketTile: View {
  let art: MarketTileArt
  var size = MarketTileSize.row
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
    Group {
      switch art {
      case .mark(let mark):
        ZStack {
          ForEach(Array(mark.parts.enumerated()), id: \.offset) { _, part in
            VectorShape(path: part.path, viewBox: mark.viewBox).fill(part.fill ?? mark.ink ?? Color.primary)
          }
        }
        .frame(width: size.glyph * mark.scale, height: size.glyph * mark.scale)
        .frame(width: size.side, height: size.side)
        .background {
          if let tile = mark.tile {
            shape.fill(tile)
          } else {
            Color.clear.raised(.card, in: shape)
          }
        }
        .overlay {
          if mark.tile != nil && scheme == .dark { shape.strokeBorder(Palette.line, lineWidth: 0.5) }
        }
      case .logo(let image):
        Image(uiImage: image).resizable().scaledToFit()
          .frame(width: size.side, height: size.side)
          .background(Palette.card, in: shape)
          .clipShape(shape)
          .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      case .site(let image):
        Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
          .frame(width: size.glyph, height: size.glyph)
          .clipShape(RoundedRectangle(cornerRadius: size.glyph / 5, style: .continuous))
          .frame(width: size.side, height: size.side)
          .background { Color.clear.raised(.card, in: shape) }
      case .tinted(let icon, let hue):
        Image(icon: icon).font(.system(size: size.glyph)).foregroundStyle(hue.ink)
          .frame(width: size.side, height: size.side)
          .background(hue.ground, in: shape)
          .overlay(shape.strokeBorder(hue.ring, lineWidth: 0.5))
      case .glyph(let icon):
        Image(icon: icon).font(.system(size: size.glyph * 0.92)).foregroundStyle(Palette.ink2)
          .frame(width: size.side, height: size.side)
          .background(Palette.subtle, in: shape)
          .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
      case .agent(let agentId):
        AgentMark(agentId, size: size.glyph)
          .frame(width: size.side, height: size.side)
          .background { Color.clear.raised(.card, in: shape) }
      case .kettu:
        Image(.appIconPreviewKettu).resizable()
          .frame(width: size.side, height: size.side)
          .clipShape(shape)
      }
    }
    .accessibilityHidden(true)
  }
}

/// Kettu's own icon before its publisher's name (`.kmark`), for what Kettu itself publishes.
struct KettuPublisherMark: View {
  @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = 15

  var body: some View {
    Image(.appIconPreviewKettu).resizable()
      .frame(width: side, height: side)
      .clipShape(RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
      .accessibilityLabel(Text("Kettu official"))
  }
}

/// The small tag of a kind (`.tag`): MCP, Skill, Plugin, Workflow or MCP bundle, with its icon.
struct MarketKind: View {
  let text: String
  var icon: ImageResource?

  var body: some View {
    KindTag(Text(verbatim: text), icon: icon)
  }

  static func of(_ item: MarketItem) -> MarketKind {
    switch item {
    case .server, .kept: MarketKind(text: String(localized: "MCP"), icon: .mcp)
    case .skill, .keptSkill: MarketKind(text: String(localized: "Skill"), icon: .sparkles)
    }
  }

  /// A Kettu Marketplace listing's kind.
  static func of(kind: String) -> MarketKind {
    switch kind {
    case "skill": MarketKind(text: String(localized: "Skill"), icon: .sparkles)
    case "agent-plugin", "plugin": MarketKind(text: String(localized: "Plugin"), icon: .puzzle)
    case "workflow": MarketKind(text: String(localized: "Workflow"), icon: .flow)
    default: MarketKind(text: String(localized: "MCP"), icon: .mcp)
    }
  }

  /// The longer name a listing's page gives it.
  static func page(kind: String) -> MarketKind {
    kind == "mcp-server" ? MarketKind(text: String(localized: "MCP server"), icon: .mcp) : of(kind: kind)
  }
}

/// The seal of an official item (`CheckmarkBadge`), in the control blue.
struct MarketVerified: View {
  var size: CGFloat = 15

  var body: some View {
    Image(icon: .badgeCheck).font(Typography.icon(size)).foregroundStyle(Palette.control)
      .accessibilityLabel(Text("Official"))
  }
}

/// What ends a row once it is installed (`.tile.inst`): the size of the button it replaces, a
/// green check on the success tint with a thin green edge.
struct MarketDone: View {
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    Image(icon: .check)
      .font(Typography.icon(17, .semibold))
      .foregroundStyle(Palette.success)
      .frame(width: 30, height: 30)
      .background(Palette.successTint, in: shape)
      .overlay(shape.strokeBorder(Palette.successEdge, lineWidth: 0.5))
      .accessibilityLabel(Text("Installed"))
  }
}

extension View {
  /// A row's action at its end (`.btn.sm`): a small white button.
  func marketAction() -> some View {
    buttonStyle(.secondary(.small))
  }
}

/// A row's facts line (`.mrow-facts`): its kind's tag, then short facts between faint dots.
struct MarketFacts: View {
  var kind: MarketKind?
  /// Kettu's own icon before the first fact, for what Kettu publishes.
  var kettu = false
  let parts: [Text]

  var body: some View {
    // Where the row is too narrow, the last facts go before the publisher is cut.
    ViewThatFits(in: .horizontal) {
      ForEach(Array(stride(from: parts.count, through: 1, by: -1)), id: \.self) { count in
        line(Array(parts.prefix(count))).fixedSize(horizontal: true, vertical: false)
      }
      line(Array(parts.prefix(1)))
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .tracking(-0.125)
    .foregroundStyle(Palette.ink3)
  }

  private func line(_ shown: [Text]) -> some View {
    HStack(spacing: 5) {
      if let kind { kind }
      if kettu { KettuPublisherMark() }
      ForEach(Array(shown.enumerated()), id: \.offset) { index, part in
        if index > 0 { Text(verbatim: "·").foregroundStyle(Palette.faint) }
        part.lineLimit(1)
      }
    }
  }
}

/// A listing's row (`.mrow`): the 40-point tile, the name, the facts line, two lines of
/// description and what ends it, centred.
struct MarketRow<Facts: View, Trailing: View>: View {
  let tile: MarketTile
  let title: String
  var verified = false
  var description: String?
  /// Steps or a state in place of the description (`.mrow-steps`).
  var below: Text?
  /// The row of the Installed tab and a sheet (`.mrow.tight`), its trailing control centred.
  var tight = false
  /// Tags after the name, as Kettu's own rows have MCP and Built in.
  var tags: [MarketKind] = []
  /// What a plugin's package holds, as small tags under the description.
  var holds: [PluginTag] = []
  /// How many of those tags a card keeps.
  var holdsLimit: Int?
  @ViewBuilder var facts: Facts
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(alignment: tight ? .center : .top, spacing: 12) {
      tile
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          Text(verbatim: title).font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink).lineLimit(1)
          if verified { MarketVerified() }
          ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in tag }
        }
        facts.padding(.top, 2.5)
        if let description, !description.isEmpty {
          Text(verbatim: description)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .lineSpacing(1.5)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 3.5)
        }
        if let below {
          below.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
            .lineSpacing(1.5).padding(.top, 3)
        }
        if !holds.isEmpty { PluginTags(tags: holds, limit: holdsLimit).padding(.top, 6) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      trailing.frame(maxHeight: .infinity, alignment: .center)
    }
    .contentShape(Rectangle())
  }
}

extension View {
  /// A row's padding in its card: 13.5 by 14, or 10 by 14 for a tight one. The extra 1.5 stands in
  /// for the frame's line height.
  func marketRowInsets(tight: Bool = false) -> some View {
    formRowInsets(EdgeInsets(top: tight ? 10 : 13.5, leading: 14, bottom: tight ? 10 : 13.5, trailing: 14))
  }
}

/// A group's title with how many it holds (`.group-h .n`): "Featured  6 items".
struct MarketCountHeader: View {
  let title: Text
  var count: Int?
  /// "240+" for a list that reads more on demand.
  var more = false
  var trailing: AnyView?

  var body: some View {
    HStack(spacing: 6) {
      title
      if let count {
        Group {
          if more { Text(verbatim: "\(count.formatted())+") } else { Text("\(count) items") }
        }
        .fontWeight(.regular).foregroundStyle(Palette.faint)
      }
      if let trailing {
        Spacer(minLength: 8)
        trailing
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// The rows past the first few, folded (`.mfold`): three of their tiles and "Figma, Vercel and 18
/// more", naming fewer when the names don't fit on the line.
struct MarketFold: View {
  let tiles: [MarketTileArt]
  /// What it says, longest first.
  let texts: [Text]
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        HStack(spacing: 3) {
          ForEach(Array(tiles.prefix(3).enumerated()), id: \.offset) { _, art in
            MarketTile(art: art, size: .tiny)
          }
        }
        ViewThatFits(in: .horizontal) {
          ForEach(Array(texts.enumerated()), id: \.offset) { index, text in
            text.lineLimit(1).fixedSize(horizontal: index < texts.count - 1, vertical: false)
          }
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        Spacer(minLength: 0)
        if busy {
          ProgressView().controlSize(.small)
        } else {
          Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
        }
      }
      .frame(minHeight: 46)
      .contentShape(Rectangle())
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 52 }
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .formRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
    .accessibilityHint(Text("Shows the rest of the group"))
  }

  /// "Figma, Vercel and 18 more", "Figma and 19 more", then "20 more"; or the names themselves
  /// when there are three or fewer.
  static func words(_ names: [String], total: Int, open: Bool = false) -> [Text] {
    switch (names.count, open) {
    case (0, _): return [Text("Show more")]
    case (1, true): return [Text("\(names[0]) and more"), Text("Show more")]
    case (_, true): return [Text("\(names[0]), \(names[1]) and more"), Text("\(names[0]) and more"), Text("Show more")]
    case (1, false): return [Text(verbatim: names[0]), Text("\(total) more")]
    default:
      if total <= 3 {
        return [Text(verbatim: names.prefix(total).formatted(.list(type: .and))), Text("\(total) more")]
      }
      return [
        Text("\(names[0]), \(names[1]) and \(total - 2) more"), Text("\(names[0]) and \(total - 1) more"),
        Text("\(total) more"),
      ]
    }
  }
}

/// A box to tick (`.cbx`): the control blue with a white check, or an empty ring.
struct MarketCheckbox: View {
  let on: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    shape.fill(on ? Palette.control : .clear)
      .overlay {
        if on {
          Image(icon: .check).font(Typography.icon(14, .bold)).foregroundStyle(.white)
        } else {
          shape.strokeBorder(Palette.lineStrong, lineWidth: 1.5)
        }
      }
      .frame(width: 20, height: 20)
  }
}

/// A gray note on the page itself, where a section has nothing to show.
struct MarketNote: View {
  let text: Text

  var body: some View {
    text
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .lineSpacing(2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .formBareRow()
  }
}

/// A round check, in the tint when on, as the sheets' agents.
struct MarketCheck: View {
  let on: Bool

  var body: some View {
    Image(icon: on ? .checkCircle : .circle)
      .font(Typography.icon(22))
      .foregroundStyle(on ? Palette.control : Palette.faint)
  }
}

/// The toast at the bottom: a check in green, or a warning, and what happened.
struct MarketToastView: View {
  let toast: MarketToast
  let close: () -> Void

  var body: some View {
    ToastPill(
      icon: toast.waiting ? .clock : toast.ok ? .checkCircle : .alert,
      iconTint: toast.waiting ? Palette.ink3 : toast.ok ? Palette.online : Palette.limitBad,
      text: Text(toast.text)
    )
    .accessibilityElement(children: .combine)
    .onTapGesture(perform: close)
    .task {
      kettuAnnounce(toast.text)
      try? await Task.sleep(for: .seconds(4))
      close()
    }
  }
}

/// A sheet's head: what the sheet does, its close button, and a note under them.
struct MarketSheetHead: View {
  let title: String
  var note: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SheetHeader(title: Text(title)) { SheetCloseButton() }
        .padding(.leading, -20)
        .padding(.trailing, -16)
      if let note {
        Text(note).font(.footnote).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, 14)
      }
    }
  }
}

/// A sheet's rows on one card, a hairline between them.
struct MarketSheetCard<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      if #available(iOS 18.0, *) {
        Group(subviews: content) { rows in
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14) }
            row.padding(.horizontal, 14)
          }
        }
      } else {
        VStack(spacing: 0) { content }
          .padding(.horizontal, 14)
      }
    }
    .hairlineCard(radius: 14)
  }
}

extension View {
  /// A bottom sheet as tall as what it holds.
  func marketSheet(height: Binding<CGFloat>) -> some View {
    self
      .padding(.horizontal, 24)
      .padding(.bottom, 12)
      // Measured at its own height, so a detent once too short cannot hold it short.
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGFloat.self) {
        GeometrySafety.nonNegativeFinite($0.size.height)
      } action: { measured in
        guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height.wrappedValue, to: measured) else {
          return
        }
        height.wrappedValue = measured
      }
      .presentationDetents([.height(GeometrySafety.detentHeight(height.wrappedValue, minimum: 200, fallback: 200))])
      .presentationDragIndicator(.visible)
      .presentationBackground(ViewerSheets.ground)
  }
}

/// A page's bar at the foot (`.glassbar`): Liquid Glass, radius 28, its actions inside.
struct MarketBar<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 8) { content }
      .padding(8)
      .frame(minHeight: 56)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
      .padding(.horizontal, 16)
      .padding(.bottom, 4)
  }
}

/// The bar's round ••• (`.gb-more`), for a menu of what else can be done.
struct MarketBarMore<Items: View>: View {
  @ViewBuilder var items: Items

  var body: some View {
    Menu {
      items
    } label: {
      Image(icon: .more).font(Typography.icon(20)).foregroundStyle(Palette.ink)
        .frame(width: 40, height: 40)
        .background { Color.clear.raised(.control, in: Circle()) }
        .contentShape(Circle())
    }
    .menuOrder(.fixed)
    .tint(Palette.ink)
    .accessibilityLabel(Text("More"))
  }
}

import KettuKit
import SwiftUI

struct LimitGauge: View {
  let window: CardWindow
  var compactOnly = false

  var body: some View {
    let full = window.limit.barName
    let short = window.limit.lengthName
    HStack(spacing: 5) {
      LimitRing(window: window, size: 15, width: 2.3)
      if compactOnly {
        percentText.fixedSize()
      } else {
        ViewThatFits(in: .horizontal) {
          label(short)
          percentText.fixedSize()
          percentText
        }
      }
    }
    .frame(minHeight: 34)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(full) limit, \(window.percent)% used"))
  }

  private func label(_ name: String) -> some View {
    Text("\(Text(verbatim: name).foregroundStyle(.tertiary)) \(Text(verbatim: "\(window.percent)%"))")
      .monospacedDigit()
      .fixedSize()
  }

  private var percentText: some View {
    Text(verbatim: "\(window.percent)%").monospacedDigit().lineLimit(1)
  }
}

struct TrayConnectionBadge: View {
  let signal: HostSignal

  private var foreground: Color {
    switch signal {
    case .connecting: Palette.primaryInk
    case .reconnecting: Palette.warning
    case .offline: Palette.ink3
    case .failed: Palette.danger
    case .online: Palette.online
    }
  }

  private var background: Color {
    switch signal {
    case .connecting: Palette.primaryBg
    case .reconnecting: Palette.warningTint
    case .offline: Palette.selected
    case .failed: Palette.dangerTint
    case .online: Palette.successTint
    }
  }

  var body: some View {
    HStack(spacing: 6) {
      ConnectionMark(signal: signal, size: 7)
      Text(verbatim: signal.name)
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
    }
    .foregroundStyle(foreground)
    .padding(.leading, 7)
    .padding(.trailing, 8)
    .frame(height: 22)
    .background(background, in: Capsule())
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: signal.name))
  }
}

/// An agent's mark with a green dot while its computer is online.
struct OnlineMark: View {
  let agentId: String
  var size: CGFloat = 18
  var online = true

  var body: some View {
    AgentMark(agentId, size: size)
      .overlay(alignment: .bottomTrailing) {
        if online {
          Circle().fill(Palette.online).frame(width: size / 3, height: size / 3)
            .overlay(Circle().stroke(Palette.card, lineWidth: 1.5))
            .offset(x: 2, y: 2)
        }
      }
  }
}

/// A line that sits on the composer's upper edge like a tab: a queued message, who takes over next.
struct ComposerTab<Content: View>: View {
  @ViewBuilder var content: Content
  private let shape = UnevenRoundedRectangle(topLeadingRadius: 15, topTrailingRadius: 15, style: .continuous)

  var body: some View {
    HStack(spacing: 7) { content }
      .font(.system(size: 13))
      .padding(.leading, 12)
      .padding(.trailing, 6)
      .frame(minHeight: 36)
      .background(Palette.card, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 12)
  }
}

/// Violet words with a light running through them, as Ultracode is written while it is on. The
/// light runs in Core Animation, so the words cost the app nothing on each frame.
struct ShimmerText: View {
  let text: Text
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    text.foregroundStyle(Palette.ultra)
      .overlay {
        if !reduceMotion {
          ShimmerLight()
            .mask { text }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
  }
}

/// The light of `ShimmerText`: a band half as wide as the words that crosses them every 2.2 s,
/// each in step with the others.
private struct ShimmerLight: UIViewRepresentable {
  func makeUIView(context: Context) -> ShimmerLightView { ShimmerLightView() }
  func updateUIView(_ view: ShimmerLightView, context: Context) {}
}

private final class ShimmerLightView: UIView {
  private let band = CAGradientLayer()
  /// The width the running animation was made for.
  private var runWidth: CGFloat?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    band.startPoint = CGPoint(x: 0, y: 0.5)
    band.endPoint = CGPoint(x: 1, y: 0.5)
    layer.addSublayer(band)
    paint()
    if #available(iOS 17.0, *) {
      registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ShimmerLightView, _: UITraitCollection) in
        view.paint()
      }
    }
  }

  required init?(coder: NSCoder) { nil }

  @available(iOS, deprecated: 17.0)
  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if #unavailable(iOS 17.0), traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      paint()
    }
  }

  private func paint() {
    let light = UIColor(hex: traitCollection.userInterfaceStyle == .dark ? 0xFAF5FF : 0xE9D5FF)
    band.colors = [light.withAlphaComponent(0).cgColor, light.cgColor, light.withAlphaComponent(0).cgColor]
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    band.bounds = CGRect(x: 0, y: 0, width: bounds.width * 0.5, height: bounds.height)
    band.position = CGPoint(x: -bounds.width * 0.5, y: bounds.midY)
    CATransaction.commit()
    if runWidth != bounds.width { run() }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    run()
  }

  /// From just before the words to just after them, at the phase the clock gives, so every light on
  /// screen is at the same point.
  private func run() {
    band.removeAnimation(forKey: "light")
    runWidth = nil
    guard window != nil, bounds.width > 0 else { return }
    runWidth = bounds.width
    let move = CABasicAnimation(keyPath: "position.x")
    move.fromValue = -bounds.width * 0.5
    move.toValue = bounds.width * 1.5
    move.duration = 2.2
    move.repeatCount = .infinity
    move.isRemovedOnCompletion = false
    move.beginTime =
      band.convertTime(CACurrentMediaTime(), from: nil)
      - Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2)
    // A slow sweep gains nothing from more than 60 Hz on a ProMotion screen.
    move.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    band.add(move, forKey: "light")
  }
}

/// An option's choices on the kit's small segmented control.
struct SegmentPicker: View {
  let choices: [ConfigOption.Choice]
  let selected: String?
  let pick: (String) -> Void

  var body: some View {
    Segmented(
      selection: Binding(get: { selected ?? "" }, set: { pick($0) }), options: choices.map(\.value), small: true
    ) { value in
      Text(Self.short(choices.first { $0.value == value }?.name ?? value))
    }
  }

  /// Five segments share the card's width, so the one long name is cut as the desktop cuts it.
  private static func short(_ name: String) -> String { name == "Medium" ? "Med" : name }
}

/// A row in one of the composer's cards: its pressed ground is the desktop's hover.
struct MenuCardRowStyle: ButtonStyle {
  var lifted = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        configuration.isPressed || lifted ? Palette.selected : .clear,
        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
      )
      .opacity(isEnabled ? 1 : 0.45)
      .contentShape(Rectangle())
  }
}

/// A control in the composer's row (`.cchip`): 34 points high and without a fill, as on the
/// desktop; the sunk gray shows only while it is pressed or its menu is open. `filled` is kept for
/// callers and draws the same.
struct ComposerChipStyle: ButtonStyle {
  var filled = false
  var open = false
  var inset: CGFloat = 8

  func makeBody(configuration: Configuration) -> some View {
    let active = configuration.isPressed || open
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    configuration.label
      .font(.system(size: 14))
      .foregroundStyle(Palette.threadText)
      .lineLimit(1)
      .padding(.horizontal, inset)
      .frame(height: 34)
      .background(active ? Palette.subtle : .clear, in: shape)
      .contentShape(shape)
  }
}

/// What the model button shows: the agent's mark, the model with a speed indicator while a faster
/// tier is active (a blue bolt for legacy boolean Fast mode, or a tinted Fast / Ultrafast badge
/// for `service-tier`), then the effort or Ultracode.
struct ModelChipLabel: View {
  let agentId: String
  let options: [ConfigOption]
  let fallback: String
  var online = true
  /// The role a session is being started as, before the model: "Reviewer · Opus".
  var role: String?

  var body: some View {
    let model = options.first { $0.category == .model }
    let effortName = options.first { $0.category == .thoughtLevel && !$0.isBoolean }?.shownEffortName
    let speed = ComposerOptions.activeSpeed(options)
    let ultra = ComposerOptions.ultracodeOn(options)
    let plain = Text(model?.valueName ?? fallback).fontWeight(.medium).foregroundColor(Palette.ink)
    let modelName =
      role.map { Text("\(Text(verbatim: $0).fontWeight(.medium).foregroundColor(Palette.ink)) · \(plain)") } ?? plain
    HStack(spacing: 6) {
      OnlineMark(agentId: agentId, size: 16, online: online)
      if let speed, speed.isSelect {
        ViewThatFits(in: .horizontal) {
          selectRow(modelName: modelName, speed: speed, effortName: effortName, ultra: ultra, compact: false)
          selectRow(modelName: modelName, speed: speed, effortName: effortName, ultra: ultra, compact: true)
        }
      } else {
        let bolt = Text(Image(icon: .bolt)).font(Typography.icon(14)).foregroundColor(Palette.control)
        let name = speed != nil ? Text("\(modelName) \(bolt)") : modelName
        if ultra {
          name
          ShimmerText(text: Text("Ultracode").fontWeight(.medium))
            .lineLimit(1)
            .layoutPriority(1)
        } else if let effortName {
          Text("\(name) \(Text(verbatim: effortName).foregroundColor(Palette.threadMuted))")
        } else {
          name
        }
      }
      Image(icon: .chevronDown).font(Typography.icon(14)).foregroundStyle(Palette.threadFaint)
    }
    .lineLimit(1)
  }

  @ViewBuilder
  private func selectRow(
    modelName: Text, speed: ActiveSpeed, effortName: String?, ultra: Bool, compact: Bool
  ) -> some View {
    HStack(spacing: 5) {
      if compact {
        modelName.lineLimit(1)
      } else {
        modelName.fixedSize()
      }
      SpeedBadge(speed: speed, compact: compact)
      if ultra {
        ShimmerText(text: Text("Ultracode").fontWeight(.medium))
          .lineLimit(1)
          .fixedSize(horizontal: !compact, vertical: false)
          .layoutPriority(1)
      } else if let effortName {
        let label = Text(verbatim: effortName).foregroundStyle(Palette.threadMuted)
        if compact {
          label.lineLimit(1)
        } else {
          label.fixedSize()
        }
      }
    }
  }
}

/// A compact speed-tier badge on the composer's model button: blue for Fast and amber for
/// Ultrafast, matching the desktop picker's badge tones.
private struct SpeedBadge: View {
  let speed: ActiveSpeed
  var compact = false

  var body: some View {
    let fg = speed.isUltrafast ? Palette.warning : Palette.control
    let bg = speed.isUltrafast ? Palette.warning.opacity(0.14) : Palette.control.opacity(0.12)
    Group {
      if compact && !speed.isUltrafast {
        Image(icon: .bolt)
          .font(Typography.icon(14))
          .foregroundStyle(fg)
      } else {
        HStack(spacing: 2.5) {
          Image(icon: .bolt)
            .font(Typography.icon(11))
          if !compact {
            Text(verbatim: speed.label)
              .font(Typography.scaled(11, .medium, relativeTo: .caption2))
              .fixedSize()
          }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, compact ? 4 : 5)
        .frame(height: 18)
        .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      }
    }
    .accessibilityHidden(true)
  }
}

/// Reading an agent's options the way the composer and its menus need them.
enum ComposerOptions {
  static func ultracode(_ options: [ConfigOption]) -> ConfigOption? {
    options.first { $0.isBoolean && ($0.id == "__ultracode" || $0.name.lowercased().contains("ultracode")) }
  }

  static func ultracodeOn(_ options: [ConfigOption]) -> Bool {
    if case .bool(true) = ultracode(options)?.value { return true }
    return false
  }

  static func activeSpeed(_ options: [ConfigOption]) -> ActiveSpeed? {
    options.activeSpeed
  }

  static func fastOn(_ options: [ConfigOption]) -> Bool {
    options.activeSpeed != nil
  }

  /// The model button's VoiceOver label, naming the active speed tier and effort level while shown.
  static func modelLabel(_ options: [ConfigOption], fallback: String) -> Text {
    let model = options.first { $0.category == .model }?.valueName ?? fallback
    let speed = options.activeSpeed?.label
    let effort =
      ultracodeOn(options)
      ? nil
      : options.first { $0.category == .thoughtLevel && !$0.isBoolean }?.shownEffortName
    let details = [model, speed, effort].compactMap(\.self).joined(separator: ", ")
    return Text("Model, \(details)")
  }
}

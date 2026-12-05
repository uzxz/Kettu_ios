import KettuKit
import SwiftUI
import UIKit

/// 液态玻璃在 iOS 18 上的回退外观材质分类。
enum GlassFallback {
  /// 常规页面上的悬浮按钮、胶囊与菜单卡片：半透明磨砂叠加微浮起提亮、细边框与轻阴影。
  case surface
  /// 底部输入托盘、回答区与操作栏：贴合桌面托盘质感的磨砂微灰底色，衬托内部白卡或大按钮。
  case tray
  /// 深色全屏覆盖层（相机扫码、媒体大图、深色终端底栏）：暗色磨砂与细白高光描边。
  case darkOverlay
}

extension View {
  /// iOS 26+ 使用原生液态玻璃，iOS 18 回退到贴合 Kettu 设计语言的磨砂浮起表面。
  @ViewBuilder
  func kettuGlass<S: InsettableShape>(
    in shape: S,
    interactive: Bool = false,
    tint: Color? = nil,
    fallback: GlassFallback = .surface
  ) -> some View {
    if #available(iOS 26.0, *) {
      let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
      glassEffect(interactive ? base.interactive() : base, in: shape)
    } else {
      background {
        GlassFallbackBackdrop(shape: shape, tint: tint, fallback: fallback)
      }
      .contentShape(shape)
    }
  }

  /// 兼容导航栏标题与文本副标题：iOS 26+ 使用原生 `navigationSubtitle`，iOS 18 回退为双行居中标题栏。
  @ViewBuilder
  func kettuNavigationTitle(_ title: Text, subtitle: Text?) -> some View {
    if #available(iOS 26.0, *) {
      if let subtitle {
        navigationTitle(title)
          .navigationSubtitle(subtitle)
      } else {
        navigationTitle(title)
      }
    } else {
      navigationTitle(title)
        .toolbar {
          if let subtitle {
            ToolbarItem(placement: .principal) {
              NavTitleStack(title: title) {
                subtitle
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
            }
          }
        }
    }
  }

  /// 兼容导航栏标题与字符串副标题，空字符串时仅展示单行主标题。
  @ViewBuilder
  func kettuNavigationTitle(_ title: Text, subtitle: String?) -> some View {
    let trimmed = subtitle?.isEmpty == false ? subtitle : nil
    kettuNavigationTitle(title, subtitle: trimmed.map { Text(verbatim: $0) })
  }

  /// 兼容导航栏标题与自定义副标题视图：iOS 26+ 放入 `.subtitle` 槽位，iOS 18 合并进 `.principal` 双行展示。
  @ViewBuilder
  func kettuNavigationTitle<Subtitle: View>(
    _ title: Text,
    @ViewBuilder subtitle: @escaping () -> Subtitle
  ) -> some View {
    if #available(iOS 26.0, *) {
      navigationTitle(title)
        .toolbar {
          ToolbarItem(placement: .subtitle) {
            subtitle()
          }
        }
    } else {
      navigationTitle(title)
        .toolbar {
          ToolbarItem(placement: .principal) {
            NavTitleStack(title: title, subtitle: subtitle)
          }
        }
    }
  }

  /// 兼容 iOS 26 顶部硬边缘滚动过渡效果；iOS 18 导航栏滚动时系统默认自动磨砂遮挡，直接透传即可。
  @ViewBuilder
  func kettuScrollEdgeHardTop() -> some View {
    if #available(iOS 26.0, *) {
      scrollEdgeEffectStyle(.hard, for: .top)
    } else {
      self
    }
  }

  /// 兼容 iOS 26 `safeAreaBar`：iOS 18 回退为无间距 `safeAreaInset`。
  @ViewBuilder
  func kettuSafeAreaBar<Content: View>(
    edge: VerticalEdge = .top,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    if #available(iOS 26.0, *) {
      safeAreaBar(edge: edge, content: content)
    } else {
      safeAreaInset(edge: edge, spacing: 0, content: content)
    }
  }

  /// 兼容 iOS 26 向下滚动收起底栏；iOS 18 不支持该行为，保持原样。
  @ViewBuilder
  func kettuTabBarMinimizeOnScrollDown() -> some View {
    if #available(iOS 26.0, *) {
      tabBarMinimizeBehavior(.onScrollDown)
    } else {
      self
    }
  }

  /// Reports changes to the system vertical bar edge (`toolbarVerticalEdge`) on iOS 27.1+ outer
  /// displays at this view's position in the navigation hierarchy, while remaining
  /// source-compatible with Xcode 26 / Swift 6.3 and Xcode 27.0 / Swift 6.4.0 toolchains.
  func kettuOnVerticalBarEdgeChange(_ action: @escaping (SessionVerticalBarEdge?) -> Void) -> some View {
    modifier(KettuVerticalBarEdgeObserver(action: action))
  }
}

private struct KettuVerticalBarEdgeObserver: ViewModifier {
  let action: (SessionVerticalBarEdge?) -> Void

  #if compiler(>=6.4.1)
    @ViewBuilder
    func body(content: Content) -> some View {
      if #available(iOS 27.1, *) {
        content.modifier(IOS27VerticalBarEdgeObserver(action: action))
      } else {
        content
      }
    }
  #else
    func body(content: Content) -> some View {
      content
    }
  #endif
}

#if compiler(>=6.4.1)
  @available(iOS 27.1, *)
  private struct IOS27VerticalBarEdgeObserver: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    let action: (SessionVerticalBarEdge?) -> Void

    func body(content: Content) -> some View {
      let edge: SessionVerticalBarEdge? =
        switch toolbarVerticalEdge {
        case .leading: .leading
        case .trailing: .trailing
        case nil: nil
        }
      content
        .onChange(of: edge, initial: true) { _, next in
          action(next)
        }
    }
  }
#endif

extension ToolbarContent {
  /// 兼容 iOS 26 隐藏工具栏共享玻璃底板；iOS 18 无共享玻璃底板，直接透传。
  @ToolbarContentBuilder
  func kettuSharedBackgroundHidden() -> some ToolbarContent {
    if #available(iOS 26.0, *) {
      sharedBackgroundVisibility(.hidden)
    } else {
      self
    }
  }
}

/// 兼容 iOS 26 `ToolbarSpacer(.fixed, ...)`；iOS 18 下由系统自带按钮间距处理。
struct KettuToolbarSpacer: ToolbarContent {
  var placement: ToolbarItemPlacement = .topBarTrailing

  var body: some ToolbarContent {
    if #available(iOS 26.0, *) {
      ToolbarSpacer(.fixed, placement: placement)
    }
  }
}

/// iOS 18 双行导航栏居中标题容器。
private struct NavTitleStack<Subtitle: View>: View {
  let title: Text
  @ViewBuilder let subtitle: () -> Subtitle

  var body: some View {
    VStack(spacing: 1) {
      title
        .font(Typography.navTitle)
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .truncationMode(.middle)
      subtitle()
    }
    .accessibilityElement(children: .combine)
  }
}

/// iOS 18 液态玻璃回退背景，将材质、边框与阴影绘制在形状层而非内容层，避免文字投影与重绘开销。
private struct GlassFallbackBackdrop<S: InsettableShape>: View {
  let shape: S
  let tint: Color?
  let fallback: GlassFallback
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    ZStack {
      switch fallback {
      case .surface:
        shape.fill(.regularMaterial)
        shape.fill(dark ? Color.white.opacity(0.06) : Color.white.opacity(0.62))
      case .tray:
        shape.fill(.regularMaterial)
        shape.fill(Palette.tray.opacity(dark ? 0.72 : 0.78))
      case .darkOverlay:
        shape.fill(.ultraThinMaterial)
        shape.fill(Color.black.opacity(0.28))
      }
      if let tint {
        shape.fill(tint)
      }
    }
    .shadow(color: shadowColor(dark), radius: shadowRadius, y: shadowY)
    .overlay(shape.strokeBorder(borderColor(dark), lineWidth: 0.5))
  }

  private func borderColor(_ dark: Bool) -> Color {
    switch fallback {
    case .surface:
      dark ? .white.opacity(0.15) : .black.opacity(0.08)
    case .tray:
      Palette.line
    case .darkOverlay:
      .white.opacity(0.20)
    }
  }

  private func shadowColor(_ dark: Bool) -> Color {
    switch fallback {
    case .surface:
      .black.opacity(dark ? 0.42 : 0.08)
    case .tray:
      .black.opacity(dark ? 0.46 : 0.09)
    case .darkOverlay:
      .black.opacity(0.35)
    }
  }

  private var shadowRadius: CGFloat {
    switch fallback {
    case .surface, .darkOverlay: 8
    case .tray: 10
    }
  }

  private var shadowY: CGFloat {
    switch fallback {
    case .surface, .darkOverlay: 3
    case .tray: 4
    }
  }
}

// MARK: - iOS 16.4+ Compatibility Layer

extension View {
  /// iOS 16.4+ 兼容的无参 `onChange(of:initial:_:)`。
  @ViewBuilder
  func kettuOnChange<V: Equatable>(
    of value: V,
    initial: Bool = false,
    _ action: @escaping () -> Void
  ) -> some View {
    if #available(iOS 17.0, *) {
      onChange(of: value, initial: initial, action)
    } else {
      modifier(KettuOnChange0Modifier(value: value, initial: initial, action: action))
    }
  }

  /// iOS 16.4+ 兼容的双参 `onChange(of:initial:_:)`。
  @ViewBuilder
  func kettuOnChange<V: Equatable>(
    of value: V,
    initial: Bool = false,
    _ action: @escaping (V, V) -> Void
  ) -> some View {
    if #available(iOS 17.0, *) {
      onChange(of: value, initial: initial, action)
    } else {
      modifier(KettuOnChange2Modifier(value: value, initial: initial, action: action))
    }
  }

  /// iOS 16.4+ 兼容的触觉反馈：iOS 17+ 委托系统 `.sensoryFeedback`，iOS 16 使用 UIKit 反馈生成器。
  @ViewBuilder
  func kettuSensoryFeedback<T: Equatable>(
    _ feedback: KettuSensoryFeedback,
    trigger: T
  ) -> some View {
    if #available(iOS 17.0, *) {
      sensoryFeedback(feedback.native, trigger: trigger)
    } else {
      kettuOnChange(of: trigger) { _, _ in
        feedback.playUIKit()
      }
    }
  }

  /// iOS 16.4+ 兼容的条件触觉反馈。
  @ViewBuilder
  func kettuSensoryFeedback<T: Equatable>(
    _ feedback: KettuSensoryFeedback,
    trigger: T,
    condition: @escaping (T, T) -> Bool
  ) -> some View {
    if #available(iOS 17.0, *) {
      sensoryFeedback(feedback.native, trigger: trigger, condition: condition)
    } else {
      kettuOnChange(of: trigger) { old, new in
        if condition(old, new) {
          feedback.playUIKit()
        }
      }
    }
  }

  /// iOS 16.4+ 兼容的 `navigationDestination(item:destination:)`。
  @ViewBuilder
  func kettuNavigationDestination<D: Hashable, C: View>(
    item: Binding<D?>,
    @ViewBuilder destination: @escaping (D) -> C
  ) -> some View {
    if #available(iOS 17.0, *) {
      navigationDestination(item: item, destination: destination)
    } else {
      modifier(KettuNavigationDestinationItemModifier(item: item, destination: destination))
    }
  }

  /// iOS 16.4+ 兼容的 `contentMargins(_:_:for:)`。
  @ViewBuilder
  func kettuContentMargins(
    _ edges: Edge.Set = .all,
    _ length: CGFloat?,
    for placement: KettuContentMarginPlacement = .automatic
  ) -> some View {
    if #available(iOS 17.0, *) {
      contentMargins(edges, length, for: placement.native)
    } else if let length, length > 0, placement != .scrollIndicators {
      if edges == .top {
        safeAreaInset(edge: .top, spacing: 0) {
          Color.clear.frame(height: length).allowsHitTesting(false)
        }
      } else if edges == .bottom {
        safeAreaInset(edge: .bottom, spacing: 0) {
          Color.clear.frame(height: length).allowsHitTesting(false)
        }
      } else {
        self
      }
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `defaultScrollAnchor(_:)`。
  @ViewBuilder
  func kettuDefaultScrollAnchor(_ anchor: UnitPoint?) -> some View {
    if #available(iOS 17.0, *) {
      defaultScrollAnchor(anchor)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 iOS 18 `defaultScrollAnchor(_:for:)`。
  @ViewBuilder
  func kettuDefaultScrollAnchor(_ anchor: UnitPoint?, for role: KettuScrollAnchorRole) -> some View {
    if #available(iOS 18.0, *) {
      defaultScrollAnchor(anchor, for: role.native)
    } else if #available(iOS 17.0, *), role == .initialOffset {
      defaultScrollAnchor(anchor)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `scrollClipDisabled(_:)`。
  @ViewBuilder
  func kettuScrollClipDisabled(_ disabled: Bool = true) -> some View {
    if #available(iOS 17.0, *) {
      scrollClipDisabled(disabled)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `listSectionSpacing(_:)`。
  @ViewBuilder
  func kettuListSectionSpacing(_ spacing: CGFloat) -> some View {
    if #available(iOS 17.0, *) {
      listSectionSpacing(spacing)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `selectionDisabled(_:)`。
  @ViewBuilder
  func kettuSelectionDisabled(_ isDisabled: Bool = true) -> some View {
    if #available(iOS 17.0, *) {
      selectionDisabled(isDisabled)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `buttonRepeatBehavior(_:)`。
  @ViewBuilder
  func kettuButtonRepeatBehavior(_ behavior: KettuButtonRepeatBehavior) -> some View {
    if #available(iOS 17.0, *) {
      buttonRepeatBehavior(behavior.native)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `toolbarVisibility(_:for:)`：iOS 18+ 使用新 API，iOS 16/17 回退到 `toolbar(_:for:)`。
  @ViewBuilder
  func kettuToolbarVisibility(_ visibility: Visibility, for bar: ToolbarPlacement) -> some View {
    if #available(iOS 18.0, *) {
      toolbarVisibility(visibility, for: bar)
    } else {
      toolbar(visibility, for: bar)
    }
  }

  /// iOS 16.4+ 兼容的 `containerRelativeFrame(_:_:)`。
  @ViewBuilder
  func kettuContainerRelativeFrame(
    _ axes: Axis.Set,
    _ length: @escaping (CGFloat, Axis) -> CGFloat
  ) -> some View {
    if #available(iOS 17.0, *) {
      containerRelativeFrame(axes, length)
    } else {
      modifier(KettuContainerRelativeFrameModifier(axes: axes, length: length))
    }
  }

  /// iOS 16.4+ 兼容的 `onScrollVisibilityChange(threshold:_:)`。
  @ViewBuilder
  func kettuOnScrollVisibilityChange(
    threshold: Double = 0.5,
    _ action: @escaping (Bool) -> Void
  ) -> some View {
    if #available(iOS 18.0, *) {
      onScrollVisibilityChange(threshold: threshold, action)
    } else {
      onAppear { action(true) }
        .onDisappear { action(false) }
    }
  }

  /// iOS 16.4+ 兼容的 `onScrollPhaseChange(_:)`。
  @ViewBuilder
  func kettuOnScrollPhaseChange(
    _ action: @escaping (KettuScrollPhase, KettuScrollPhase) -> Void
  ) -> some View {
    if #available(iOS 18.0, *) {
      onScrollPhaseChange { old, new in
        action(KettuScrollPhase(old), KettuScrollPhase(new))
      }
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `navigationLinkIndicatorVisibility(_:)`。
  @ViewBuilder
  func kettuNavigationLinkIndicatorVisibility(_ visibility: Visibility) -> some View {
    if #available(iOS 17.0, *) {
      navigationLinkIndicatorVisibility(visibility)
    } else {
      self
    }
  }

  /// iOS 16.4+ 兼容的 `onScrollGeometryChange(for:of:action:)`。
  @ViewBuilder
  func kettuOnScrollGeometryChange<T: Equatable>(
    for type: T.Type,
    of transform: @escaping (KettuScrollGeometry) -> T,
    action: @escaping (T, T) -> Void
  ) -> some View {
    if #available(iOS 18.0, *) {
      onScrollGeometryChange(for: type) { geometry in
        transform(KettuScrollGeometry(geometry))
      } action: { old, new in
        action(old, new)
      }
    } else {
      self
    }
  }
}

/// iOS 16.4+ 兼容的滚动阶段枚举。
enum KettuScrollPhase: Equatable, Sendable {
  case idle
  case tracking
  case interacting
  case decelerating
  case animating

  @available(iOS 18.0, *)
  init(_ phase: ScrollPhase) {
    switch phase {
    case .idle: self = .idle
    case .tracking: self = .tracking
    case .interacting: self = .interacting
    case .decelerating: self = .decelerating
    case .animating: self = .animating
    @unknown default: self = .idle
    }
  }
}

/// iOS 16.4+ 兼容的滚动几何信息快照。
struct KettuScrollGeometry: Sendable {
  let contentOffset: CGPoint
  let contentSize: CGSize
  let contentInsets: EdgeInsets
  let containerSize: CGSize
  let visibleRect: CGRect

  @available(iOS 18.0, *)
  init(_ geometry: ScrollGeometry) {
    self.contentOffset = geometry.contentOffset
    self.contentSize = geometry.contentSize
    self.contentInsets = geometry.contentInsets
    self.containerSize = geometry.containerSize
    self.visibleRect = geometry.visibleRect
  }
}

/// iOS 16.4+ 兼容的辅助功能播报（iOS 17+ 使用 `AccessibilityNotification.Announcement`，iOS 16 回退到 `UIAccessibility`）。
@MainActor
func kettuAnnounce(_ message: String) {
  if #available(iOS 17.0, *) {
    AccessibilityNotification.Announcement(message).post()
  } else {
    UIAccessibility.post(notification: .announcement, argument: message)
  }
}

private struct KettuOnChange0Modifier<V: Equatable>: ViewModifier {
  let value: V
  let initial: Bool
  let action: () -> Void
  @State private var didAppear = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        guard !didAppear else { return }
        didAppear = true
        if initial { action() }
      }
      .onChange(of: value) { (_: V) in
        action()
      }
  }
}

private struct KettuOnChange2Modifier<V: Equatable>: ViewModifier {
  let value: V
  let initial: Bool
  let action: (V, V) -> Void
  @State private var previous: V
  @State private var didAppear = false

  init(value: V, initial: Bool, action: @escaping (V, V) -> Void) {
    self.value = value
    self.initial = initial
    self.action = action
    self._previous = State(initialValue: value)
  }

  func body(content: Content) -> some View {
    content
      .onAppear {
        guard !didAppear else { return }
        didAppear = true
        previous = value
        if initial { action(value, value) }
      }
      .onChange(of: value) { (next: V) in
        let old = previous
        previous = next
        action(old, next)
      }
  }
}

private struct KettuNavigationDestinationItemModifier<D: Hashable, Destination: View>: ViewModifier {
  @Binding var item: D?
  @ViewBuilder let destination: (D) -> Destination
  @State private var cached: D?

  func body(content: Content) -> some View {
    let isPresented = Binding<Bool>(
      get: { item != nil },
      set: { presented in
        if !presented { item = nil }
      }
    )
    content
      .kettuOnChange(of: item, initial: true) { _, next in
        if let next { cached = next }
      }
      .navigationDestination(isPresented: isPresented) {
        if let value = item ?? cached {
          destination(value)
        }
      }
  }
}

private struct KettuContainerRelativeFrameModifier: ViewModifier {
  let axes: Axis.Set
  let length: (CGFloat, Axis) -> CGFloat

  func body(content: Content) -> some View {
    let bounds = UIScreen.main.bounds
    let w: CGFloat? = axes.contains(.horizontal) ? length(bounds.width, .horizontal) : nil
    let h: CGFloat? = axes.contains(.vertical) ? length(bounds.height, .vertical) : nil
    content.frame(width: w, height: h)
  }
}

/// iOS 16.4+ 兼容的触觉反馈类型。
enum KettuSensoryFeedback: Sendable {
  enum Weight: Sendable {
    case light, medium, heavy, soft, rigid
  }

  case selection
  case success
  case warning
  case error
  case impact(weight: Weight = .medium, intensity: Double = 1.0)
  case increase
  case decrease
  case start
  case stop

  @available(iOS 17.0, *)
  var native: SensoryFeedback {
    switch self {
    case .selection: .selection
    case .success: .success
    case .warning: .warning
    case .error: .error
    case .impact(let weight, let intensity):
      .impact(
        weight: {
          switch weight {
          case .light: .light
          case .medium: .medium
          case .heavy: .heavy
          case .soft: .light
          case .rigid: .heavy
          }
        }(),
        intensity: intensity
      )
    case .increase: .increase
    case .decrease: .decrease
    case .start: .start
    case .stop: .stop
    }
  }

  @MainActor
  func playUIKit() {
    switch self {
    case .selection, .increase, .decrease:
      let g = UISelectionFeedbackGenerator()
      g.selectionChanged()
    case .success:
      let g = UINotificationFeedbackGenerator()
      g.notificationOccurred(.success)
    case .warning:
      let g = UINotificationFeedbackGenerator()
      g.notificationOccurred(.warning)
    case .error:
      let g = UINotificationFeedbackGenerator()
      g.notificationOccurred(.error)
    case .impact(let weight, let intensity):
      let style: UIImpactFeedbackGenerator.FeedbackStyle =
        switch weight {
        case .light: .light
        case .medium: .medium
        case .heavy: .heavy
        case .soft: .soft
        case .rigid: .rigid
        }
      let g = UIImpactFeedbackGenerator(style: style)
      g.impactOccurred(intensity: CGFloat(intensity))
    case .start, .stop:
      let g = UIImpactFeedbackGenerator(style: .light)
      g.impactOccurred()
    }
  }
}

/// iOS 16.4+ 兼容的 `ContentMarginPlacement`。
enum KettuContentMarginPlacement: Sendable {
  case automatic
  case scrollContent
  case scrollIndicators

  @available(iOS 17.0, *)
  var native: ContentMarginPlacement {
    switch self {
    case .automatic: .automatic
    case .scrollContent: .scrollContent
    case .scrollIndicators: .scrollIndicators
    }
  }
}

/// iOS 16.4+ 兼容的 `ScrollAnchorRole`。
enum KettuScrollAnchorRole: Sendable, Equatable {
  case initialOffset
  case sizeChanges
  case alignment

  @available(iOS 18.0, *)
  var native: ScrollAnchorRole {
    switch self {
    case .initialOffset: .initialOffset
    case .sizeChanges: .sizeChanges
    case .alignment: .alignment
    }
  }
}

/// iOS 16.4+ 兼容的 `ButtonRepeatBehavior`。
enum KettuButtonRepeatBehavior: Sendable {
  case automatic
  case enabled
  case disabled

  @available(iOS 17.0, *)
  var native: ButtonRepeatBehavior {
    switch self {
    case .automatic: .automatic
    case .enabled: .enabled
    case .disabled: .disabled
    }
  }
}

/// iOS 16.4+ 兼容的 `ContentUnavailableView`。
struct KettuContentUnavailableView<Label: View, Description: View, Actions: View>: View {
  private let label: Label
  private let description: Description
  private let actions: Actions
  private let hasDescription: Bool
  private let hasActions: Bool
  private let searchText: String?

  init(
    @ViewBuilder label: () -> Label,
    @ViewBuilder description: () -> Description,
    @ViewBuilder actions: () -> Actions
  ) {
    self.label = label()
    self.description = description()
    self.actions = actions()
    self.hasDescription = Description.self != EmptyView.self
    self.hasActions = Actions.self != EmptyView.self
    self.searchText = nil
  }

  fileprivate init(
    searchText: String,
    label: Label,
    description: Description,
    actions: Actions
  ) {
    self.label = label
    self.description = description
    self.actions = actions
    self.hasDescription = Description.self != EmptyView.self
    self.hasActions = Actions.self != EmptyView.self
    self.searchText = searchText
  }

  var body: some View {
    if #available(iOS 17.0, *) {
      if let searchText {
        ContentUnavailableView.search(text: searchText)
      } else {
        ContentUnavailableView {
          label
        } description: {
          if hasDescription { description }
        } actions: {
          if hasActions { actions }
        }
      }
    } else {
      VStack(spacing: 10) {
        label
          .labelStyle(KettuUnavailableLabelStyle())
          .font(.title3.weight(.semibold))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        if hasDescription {
          description
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
        }
        if hasActions {
          HStack(spacing: 12) {
            actions
          }
          .padding(.top, 6)
        }
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 24)
      .frame(maxWidth: .infinity)
    }
  }
}

extension KettuContentUnavailableView where Actions == EmptyView {
  init(
    @ViewBuilder label: () -> Label,
    @ViewBuilder description: () -> Description
  ) {
    self.init(label: label, description: description, actions: { EmptyView() })
  }
}

extension KettuContentUnavailableView where Description == EmptyView, Actions == EmptyView {
  init(@ViewBuilder label: () -> Label) {
    self.init(label: label, description: { EmptyView() }, actions: { EmptyView() })
  }
}

extension KettuContentUnavailableView
where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
  init(_ title: LocalizedStringKey, image: ImageResource, description: Text? = nil) {
    self.init {
      SwiftUI.Label(title, icon: image)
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

  init(_ title: LocalizedStringKey, systemImage: String, description: Text? = nil) {
    self.init {
      SwiftUI.Label(title, systemImage: systemImage)
    } description: {
      description
    }
  }

  static func search(text: String) -> Self {
    let title: Text =
      text.isEmpty
      ? Text("No Results")
      : Text("No Results for \u{201C}\(text)\u{201D}")
    return Self(
      searchText: text,
      label: SwiftUI.Label {
        title
      } icon: {
        Image(icon: .search)
      },
      description: Text("Check the spelling or try a new search."),
      actions: EmptyView()
    )
  }

  static var search: Self { .search(text: "") }
}

private struct KettuUnavailableLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(spacing: 12) {
      configuration.icon
        .font(.system(size: 36, weight: .regular))
        .foregroundStyle(Palette.ink3)
      configuration.title
    }
  }
}

// MARK: - Animation & Color Compatibility

extension Animation {
  static var kettuSnappy: Animation {
    kettuSnappy(duration: 0.5, extraBounce: 0)
  }

  static func kettuSnappy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation {
    if #available(iOS 17.0, *) {
      return .snappy(duration: duration, extraBounce: extraBounce)
    }
    let damping = max(0.15, min(1.0, 0.85 - extraBounce))
    return .spring(response: duration, dampingFraction: damping)
  }

  static var kettuSmooth: Animation {
    kettuSmooth(duration: 0.5, extraBounce: 0)
  }

  static func kettuSmooth(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation {
    if #available(iOS 17.0, *) {
      return .smooth(duration: duration, extraBounce: extraBounce)
    }
    let damping = max(0.15, min(1.0, 1.0 - extraBounce))
    return .spring(response: duration, dampingFraction: damping)
  }

  static var kettuBouncy: Animation {
    kettuBouncy(duration: 0.5, extraBounce: 0)
  }

  static func kettuBouncy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation {
    if #available(iOS 17.0, *) {
      return .bouncy(duration: duration, extraBounce: extraBounce)
    }
    let damping = max(0.15, min(1.0, 0.7 - extraBounce))
    return .spring(response: duration, dampingFraction: damping)
  }

  static func kettuSpring(duration: TimeInterval = 0.5, bounce: Double = 0) -> Animation {
    if #available(iOS 17.0, *) {
      return .spring(duration: duration, bounce: bounce)
    }
    let damping = max(0.15, min(1.0, 1.0 - bounce))
    return .spring(response: duration, dampingFraction: damping)
  }
}

/// iOS 16.4+ 兼容的 `withAnimation(_:_:completion:)`。
@MainActor
@discardableResult
func kettuWithAnimation<Result>(
  _ animation: Animation? = .default,
  duration fallbackDelay: TimeInterval = 0.25,
  _ body: () throws -> Result,
  completion: @escaping @MainActor () -> Void
) rethrows -> Result {
  if #available(iOS 17.0, *) {
    return try withAnimation(animation, body, completion: completion)
  } else {
    let result = try withAnimation(animation, body)
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(fallbackDelay))
      completion()
    }
    return result
  }
}

extension Color {
  /// iOS 16.4+ 兼容的 `Color.mix(with:by:)`：iOS 18+ 委托原生混合，低版本使用动态 `UIColor` 插值。
  func kettuMix(with rhs: Color, by fraction: Double) -> Color {
    if #available(iOS 18.0, *) {
      return mix(with: rhs, by: fraction)
    }
    let t = CGFloat(max(0, min(1, fraction)))
    let c1 = UIColor(self)
    let c2 = UIColor(rhs)
    return Color(
      uiColor: UIColor { traits in
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        c1.resolvedColor(with: traits).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        c2.resolvedColor(with: traits).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
          red: r1 + (r2 - r1) * t,
          green: g1 + (g2 - g1) * t,
          blue: b1 + (b2 - b1) * t,
          alpha: a1 + (a2 - a1) * t
        )
      }
    )
  }
}

import KettuKit
import SwiftUI
import UIKit

/// Tracks docked software/hardware keyboard overlap for a specific screen container and guarantees
/// the bottom inset strictly resets to zero whenever the keyboard is dismissed, the app returns
/// from background/lock, or the screen detaches/is covered by a modal.
///
/// Pairing `.ignoresSafeArea(.keyboard, edges: .bottom)` with `KeyboardInsetAnchor` and
/// `KeyboardInsetSpacer` replaces SwiftUI's implicit keyboard safe-area avoidance on screens with
/// `List` + `.safeAreaInset(edge: .bottom)` + `PlainTextEditor`, avoiding stale keyboard gaps left
/// behind after interactive scroll dismissal or rapid streaming relayouts.
@Perceptible
final class KeyboardInsetObserver {
  /// Additional bottom inset in points above the container's hardware bottom safe area.
  private(set) var bottomInset: CGFloat = 0
  /// Whether a docked keyboard is currently occupying space above the bottom safe area.
  private(set) var isVisible = false

  @PerceptionIgnored private var state = KeyboardInsetState()
  @PerceptionIgnored private weak var anchorView: KeyboardInsetAnchorView?
  @PerceptionIgnored private let bridge = NotificationBridge()
  @PerceptionIgnored private var publishedInset: CGFloat = 0
  @PerceptionIgnored private var publishedVisible = false
  @PerceptionIgnored private var hasPendingPublish = false
  @PerceptionIgnored private var pendingPublishAnimation: KeyboardInsetAnimation = .immediate
  @PerceptionIgnored private var deferredReconcileTask: Task<Void, Never>?

  init() {
    bridge.owner = self
    let center = NotificationCenter.default
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardWillShow(_:)),
      name: UIResponder.keyboardWillShowNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardDidShow(_:)),
      name: UIResponder.keyboardDidShowNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardWillChangeFrame(_:)),
      name: UIResponder.keyboardWillChangeFrameNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardDidChangeFrame(_:)),
      name: UIResponder.keyboardDidChangeFrameNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardWillHide(_:)),
      name: UIResponder.keyboardWillHideNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.keyboardDidHide(_:)),
      name: UIResponder.keyboardDidHideNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.willEnterForeground(_:)),
      name: UIApplication.willEnterForegroundNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.didBecomeActive(_:)),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.didEnterBackground(_:)),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.textDidEndEditing(_:)),
      name: UITextView.textDidEndEditingNotification,
      object: nil
    )
    center.addObserver(
      bridge,
      selector: #selector(NotificationBridge.textDidEndEditing(_:)),
      name: UITextField.textDidEndEditingNotification,
      object: nil
    )
  }

  isolated deinit {
    deferredReconcileTask?.cancel()
    deferredReconcileTask = nil
    NotificationCenter.default.removeObserver(bridge)
  }

  func attach(to view: KeyboardInsetAnchorView) {
    guard anchorView !== view else { return }
    anchorView = view
    view.observer = self
    if view.window != nil {
      handleWindowAttachmentChanged(attached: true)
      scheduleReconcileAfterWindowAttach()
    }
  }

  /// Fast-path reconciliation safe to call from scroll-phase idle callbacks without subscribing
  /// the caller to `@Perceptible` properties.
  func reconcileIfNeeded() {
    guard state.bottomInset > 0 || state.isKeyboardVisible || publishedInset > 0 || publishedVisible else { return }
    reconcileNow()
  }

  /// Immediately reconciles the tracked inset against window attachment, modal coverage,
  /// active text-input responder, and live `UIKeyboardLayoutGuide` overlap.
  func reconcileNow() {
    guard let view = anchorView, let window = view.window else {
      let update = state.windowAttachmentChanged(attached: false)
      apply(update)
      return
    }
    syncSceneFlags(from: window)
    let covered = Self.isCoveredByPresentedModal(from: view)
    let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
    let guideInset = additionalInset(fromGuideFrame: view.currentGuideFrame, view: view, window: window)
    let update = state.reconcile(
      guideInset: guideInset,
      hasTextInputFirstResponder: hasResponder,
      isCoveredByModal: covered,
      now: ProcessInfo.processInfo.systemUptime
    )
    apply(update)
  }

  /// Schedules a deferred reconciliation pass (e.g. after returning to a window or foreground).
  func scheduleReconcile(delayMilliseconds: Int = 180) {
    deferredReconcileTask?.cancel()
    deferredReconcileTask = Task { @MainActor [weak self] in
      if delayMilliseconds > 0 {
        try? await Task.sleep(for: .milliseconds(delayMilliseconds))
      }
      guard !Task.isCancelled else { return }
      self?.reconcileNow()
    }
  }

  // MARK: Anchor Callbacks

  fileprivate func handleWindowAttachmentChanged(attached: Bool) {
    if let window = anchorView?.window, attached {
      syncSceneFlags(from: window)
    }
    let update = state.windowAttachmentChanged(attached: attached)
    apply(update)
  }

  fileprivate func scheduleReconcileAfterWindowAttach() {
    DispatchQueue.main.async { [weak self] in
      self?.reconcileNow()
    }
    scheduleReconcile(delayMilliseconds: 180)
  }

  fileprivate func handleGuideFrameChanged(_ guideFrame: KeyboardRect) {
    guard let view = anchorView, let window = view.window else { return }
    syncSceneFlags(from: window)
    let covered = Self.isCoveredByPresentedModal(from: view)
    if covered != state.isCoveredByModal {
      apply(state.modalCoverageChanged(covered: covered))
      if covered { return }
    }
    let inset = additionalInset(fromGuideFrame: guideFrame, view: view, window: window)
    let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
    let update = state.guideDidUpdate(
      inset: inset,
      hasTextInputFirstResponder: hasResponder,
      now: ProcessInfo.processInfo.systemUptime
    )
    apply(update)
  }

  /// Reconciles the bottom inset whenever container bounds, window size, or hardware safe area
  /// changes (such as switching between folded/unfolded screens or vertical-bar transitions).
  fileprivate func handleContainerGeometryChanged() {
    reconcileNow()
    scheduleReconcile(delayMilliseconds: 120)
  }

  // MARK: Notification Handlers

  fileprivate func handleKeyboardWillChange(_ notification: Notification) {
    guard let view = anchorView, let window = view.window else {
      apply(state.windowAttachmentChanged(attached: false))
      return
    }
    syncSceneFlags(from: window)
    let covered = Self.isCoveredByPresentedModal(from: view)
    if covered != state.isCoveredByModal {
      apply(state.modalCoverageChanged(covered: covered))
    }
    let animation = Self.animation(from: notification)
    let isLocal = (notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? NSNumber)?.boolValue
    let inset = additionalInset(from: notification, view: view, window: window)
    let update = state.keyboardWillChange(
      inset: inset,
      animation: animation,
      isLocal: isLocal,
      now: ProcessInfo.processInfo.systemUptime
    )
    apply(update)
  }

  fileprivate func handleKeyboardDidChange(_ notification: Notification) {
    guard let view = anchorView, let window = view.window else {
      apply(state.windowAttachmentChanged(attached: false))
      return
    }
    syncSceneFlags(from: window)
    let covered = Self.isCoveredByPresentedModal(from: view)
    if covered != state.isCoveredByModal {
      apply(state.modalCoverageChanged(covered: covered))
    }
    let isLocal = (notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? NSNumber)?.boolValue
    let inset = additionalInset(from: notification, view: view, window: window)
    let update = state.keyboardDidChange(inset: inset, isLocal: isLocal)
    apply(update)
  }

  fileprivate func handleKeyboardWillHide(_ notification: Notification) {
    let animation = Self.animation(from: notification)
    let update = state.keyboardWillHide(animation: animation, now: ProcessInfo.processInfo.systemUptime)
    apply(update)
  }

  fileprivate func handleKeyboardDidHide() {
    let update = state.keyboardDidHide()
    apply(update)
  }

  fileprivate func handleSceneForeground(active: Bool) {
    let hasResponder = anchorView?.window.map(UIResponder.hasActiveTextInputFirstResponder(in:)) ?? false
    let update = state.sceneStateChanged(
      inForeground: true,
      isActive: active,
      hasTextInputFirstResponder: hasResponder
    )
    apply(update)
    scheduleReconcile(delayMilliseconds: 180)
  }

  fileprivate func handleSceneBackground() {
    let hasResponder = anchorView?.window.map(UIResponder.hasActiveTextInputFirstResponder(in:)) ?? false
    let update = state.sceneStateChanged(
      inForeground: false,
      isActive: false,
      hasTextInputFirstResponder: hasResponder
    )
    apply(update)
  }

  fileprivate func handleTextDidEndEditing(_ notification: Notification) {
    guard let window = anchorView?.window else { return }
    if let editedView = notification.object as? UIView, editedView.window !== window {
      return
    }
    // Wait just past the standard 0.25s dismissal curve; if no responder remains and any stale
    // inset survived a dropped hide notification, reconciliation clears it unconditionally.
    scheduleReconcile(delayMilliseconds: 320)
  }

  // MARK: Geometry & Publishing Helpers

  private func syncSceneFlags(from window: UIWindow) {
    let activation = window.windowScene?.activationState
    let inForeground = activation == nil || activation == .foregroundActive || activation == .foregroundInactive
    let isActive = activation == nil || activation == .foregroundActive
    if inForeground != state.isSceneInForeground || isActive != state.isSceneActive {
      let hasResponder = UIResponder.hasActiveTextInputFirstResponder(in: window)
      let update = state.sceneStateChanged(
        inForeground: inForeground,
        isActive: isActive,
        hasTextInputFirstResponder: hasResponder
      )
      apply(update)
    }
  }

  private func additionalInset(
    from notification: Notification,
    view: KeyboardInsetAnchorView,
    window: UIWindow
  ) -> Double {
    guard let screenFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
    else {
      return 0
    }
    let keyboardInWindow = window.convert(screenFrame, from: nil)
    let containerInWindow = view.convert(view.bounds, to: window)
    return KeyboardInsetState.additionalBottomInset(
      keyboardFrame: KeyboardRect(keyboardInWindow),
      containerFrame: KeyboardRect(containerInWindow),
      windowHeight: Double(window.bounds.height),
      windowBottomSafeArea: Double(window.safeAreaInsets.bottom)
    )
  }

  private func additionalInset(
    fromGuideFrame guideFrame: KeyboardRect,
    view: KeyboardInsetAnchorView,
    window: UIWindow
  ) -> Double {
    let containerInWindow = view.convert(view.bounds, to: window)
    return KeyboardInsetState.additionalBottomInset(
      guideFrame: guideFrame,
      containerFrame: KeyboardRect(containerInWindow),
      windowHeight: Double(window.bounds.height),
      windowBottomSafeArea: Double(window.safeAreaInsets.bottom)
    )
  }

  private func apply(_ update: KeyboardInsetUpdate) {
    guard
      update.changed || abs(Double(publishedInset) - update.bottomInset) >= KeyboardInsetState.epsilon
        || publishedVisible != update.isVisible
    else {
      return
    }
    schedulePublish(animation: update.animation)
  }

  /// Defers `@Perceptible` writes out of UIKit layout and window-transition passes to prevent
  /// re-entrant SwiftUI AttributeGraph updates while coalescing burst notifications in the same turn.
  private func schedulePublish(animation: KeyboardInsetAnimation) {
    pendingPublishAnimation = animation
    guard !hasPendingPublish else { return }
    hasPendingPublish = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.hasPendingPublish = false
      let requested = self.pendingPublishAnimation
      self.pendingPublishAnimation = .immediate
      self.publishState(animation: requested)
    }
  }

  private func publishState(animation: KeyboardInsetAnimation) {
    let targetInset = CGFloat(state.bottomInset)
    let targetVisible = state.isKeyboardVisible
    let insetDiffers = abs(publishedInset - targetInset) > 0.25 || (targetInset == 0 && publishedInset != 0)
    guard insetDiffers || publishedVisible != targetVisible else { return }

    publishedInset = targetInset
    publishedVisible = targetVisible

    if let swiftUIAnimation = Self.swiftUIAnimation(for: animation) {
      withAnimation(swiftUIAnimation) {
        bottomInset = targetInset
        isVisible = targetVisible
      }
    } else {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) {
        bottomInset = targetInset
        isVisible = targetVisible
      }
    }
  }

  private static func animation(from notification: Notification) -> KeyboardInsetAnimation {
    let info = notification.userInfo
    let duration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
    let curve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue ?? 7
    return KeyboardInsetAnimation(duration: duration, curveRawValue: curve)
  }

  private static func swiftUIAnimation(for animation: KeyboardInsetAnimation) -> Animation? {
    guard animation.isAnimated else { return nil }
    if UIAccessibility.isReduceMotionEnabled {
      return .easeOut(duration: min(animation.duration, 0.15))
    }
    switch animation.curveRawValue {
    case UIView.AnimationCurve.easeInOut.rawValue:
      return .easeInOut(duration: animation.duration)
    case UIView.AnimationCurve.easeIn.rawValue:
      return .easeIn(duration: animation.duration)
    case UIView.AnimationCurve.easeOut.rawValue:
      return .easeOut(duration: animation.duration)
    case UIView.AnimationCurve.linear.rawValue:
      return .linear(duration: animation.duration)
    default:
      // UIKit posts private curve 7 for the native software keyboard slide transition.
      return .timingCurve(0.22, 1.0, 0.36, 1.0, duration: animation.duration)
    }
  }

  /// Returns true when any ancestor view controller of `view` is presenting another modal view
  /// controller on top of it (such as a sheet, full-screen cover, or system picker).
  private static func isCoveredByPresentedModal(from view: UIView) -> Bool {
    var ancestors: [UIViewController] = []
    var current: UIResponder? = view.next
    while let responder = current {
      if let controller = responder as? UIViewController {
        ancestors.append(controller)
      }
      current = responder.next
    }
    for controller in ancestors {
      if let presented = controller.presentedViewController,
        !ancestors.contains(where: { $0 === presented })
      {
        return true
      }
    }
    return false
  }

  /// Selector-based `NotificationCenter` receiver isolated on `MainActor` to avoid non-Sendable
  /// `Notification` captures across Swift 6 concurrency domains.
  private final class NotificationBridge: NSObject {
    weak var owner: KeyboardInsetObserver?

    @objc func keyboardWillShow(_ notification: Notification) {
      owner?.handleKeyboardWillChange(notification)
    }

    @objc func keyboardDidShow(_ notification: Notification) {
      owner?.handleKeyboardDidChange(notification)
    }

    @objc func keyboardWillChangeFrame(_ notification: Notification) {
      owner?.handleKeyboardWillChange(notification)
    }

    @objc func keyboardDidChangeFrame(_ notification: Notification) {
      owner?.handleKeyboardDidChange(notification)
    }

    @objc func keyboardWillHide(_ notification: Notification) {
      owner?.handleKeyboardWillHide(notification)
    }

    @objc func keyboardDidHide(_ notification: Notification) {
      owner?.handleKeyboardDidHide()
    }

    @objc func willEnterForeground(_ notification: Notification) {
      owner?.handleSceneForeground(active: false)
    }

    @objc func didBecomeActive(_ notification: Notification) {
      owner?.handleSceneForeground(active: true)
    }

    @objc func didEnterBackground(_ notification: Notification) {
      owner?.handleSceneBackground()
    }

    @objc func textDidEndEditing(_ notification: Notification) {
      owner?.handleTextDidEndEditing(notification)
    }
  }
}

/// Invisible full-bleed background probe that connects a SwiftUI screen to `KeyboardInsetObserver`
/// for window attachment, modal coverage, and live `UIKeyboardLayoutGuide` tracking.
struct KeyboardInsetAnchor: UIViewRepresentable {
  let observer: KeyboardInsetObserver

  func makeUIView(context: Context) -> KeyboardInsetAnchorView {
    let view = KeyboardInsetAnchorView()
    observer.attach(to: view)
    return view
  }

  func updateUIView(_ view: KeyboardInsetAnchorView, context: Context) {
    observer.attach(to: view)
  }
}

final class KeyboardInsetAnchorView: UIView {
  weak var observer: KeyboardInsetObserver?
  private let guideSpacer = UIView()
  private var lastReportedGuideFrame: KeyboardRect?
  private var lastBoundsSize: CGSize = .zero
  private var lastWindowSize: CGSize = .zero
  private var lastWindowSafeAreaBottom: CGFloat = -1

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true

    keyboardLayoutGuide.followsUndockedKeyboard = false
    if #available(iOS 17.0, *) {
      keyboardLayoutGuide.usesBottomSafeArea = false
    }

    guideSpacer.backgroundColor = .clear
    guideSpacer.isUserInteractionEnabled = false
    guideSpacer.translatesAutoresizingMaskIntoConstraints = false
    addSubview(guideSpacer)
    NSLayoutConstraint.activate([
      guideSpacer.leadingAnchor.constraint(equalTo: leadingAnchor),
      guideSpacer.widthAnchor.constraint(equalToConstant: 1),
      guideSpacer.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      guideSpacer.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  /// Container-local layout frame of `keyboardLayoutGuide`, or an empty rect when detached.
  var currentGuideFrame: KeyboardRect {
    guard window != nil, bounds.height > 0, bounds.width > 0 else {
      return KeyboardRect(x: 0, y: 0, width: 0, height: 0)
    }
    return KeyboardRect(keyboardLayoutGuide.layoutFrame)
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      resetTrackedGeometry()
      observer?.handleWindowAttachmentChanged(attached: false)
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    let attached = window != nil
    observer?.handleWindowAttachmentChanged(attached: attached)
    if attached {
      resetTrackedGeometry()
      observer?.scheduleReconcileAfterWindowAttach()
    }
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    checkGeometryChanges(reportGuideDelta: false)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    checkGeometryChanges(reportGuideDelta: true)
  }

  private func resetTrackedGeometry() {
    lastReportedGuideFrame = nil
    lastBoundsSize = .zero
    lastWindowSize = .zero
    lastWindowSafeAreaBottom = -1
  }

  private func checkGeometryChanges(reportGuideDelta: Bool) {
    guard let window, bounds.height > 0, bounds.width > 0 else { return }
    let windowSize = window.bounds.size
    let windowBottomSafeArea = window.safeAreaInsets.bottom
    let geometryChanged =
      abs(bounds.width - lastBoundsSize.width) > 0.5
      || abs(bounds.height - lastBoundsSize.height) > 0.5
      || abs(windowSize.width - lastWindowSize.width) > 0.5
      || abs(windowSize.height - lastWindowSize.height) > 0.5
      || abs(windowBottomSafeArea - lastWindowSafeAreaBottom) > 0.5

    if geometryChanged {
      lastBoundsSize = bounds.size
      lastWindowSize = windowSize
      lastWindowSafeAreaBottom = windowBottomSafeArea
      lastReportedGuideFrame = currentGuideFrame
      observer?.handleContainerGeometryChanged()
      return
    }

    guard reportGuideDelta else { return }
    let guideFrame = currentGuideFrame
    if Self.guideFrameChanged(lastReportedGuideFrame, guideFrame) {
      lastReportedGuideFrame = guideFrame
      observer?.handleGuideFrameChanged(guideFrame)
    }
  }

  private static func guideFrameChanged(_ previous: KeyboardRect?, _ next: KeyboardRect) -> Bool {
    guard let previous else { return true }
    if previous.isEmpty && next.isEmpty { return false }
    if previous.isEmpty != next.isEmpty { return true }
    return abs(previous.x - next.x) > 0.5
      || abs(previous.y - next.y) > 0.5
      || abs(previous.width - next.width) > 0.5
      || abs(previous.height - next.height) > 0.5
  }
}

/// Reserves tracked keyboard height at the bottom of a `.safeAreaInset(edge: .bottom)` stack.
/// Kept as a dedicated child view so interactive keyboard frames never force parent screens to
/// re-evaluate their body.
struct KeyboardInsetSpacer: View {
  let observer: KeyboardInsetObserver
  var fill: Color = Palette.app

  var body: some View {
    WithPerceptionTracking {
      Color.clear
        .frame(height: observer.bottomInset)
        .background(fill.ignoresSafeArea(edges: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}

/// Adds tracked keyboard bottom inset to bottom overlays (such as toasts or failure popovers)
/// without subscribing the owning screen's body when those overlays are not visible.
struct KeyboardBottomPadding: ViewModifier {
  let observer: KeyboardInsetObserver
  let base: CGFloat

  func body(content: Content) -> some View {
    WithPerceptionTracking {
      content.padding(.bottom, base + observer.bottomInset)
    }
  }
}

/// Invokes `onShow` once whenever the tracked keyboard transitions from hidden to visible, without
/// subscribing the enclosing screen body to frame-by-frame inset updates.
struct KeyboardShowFollow: View {
  let observer: KeyboardInsetObserver
  let onShow: () -> Void

  var body: some View {
    WithPerceptionTracking {
      Color.clear
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .kettuOnChange(of: observer.isVisible) { wasVisible, isVisible in
          if !wasVisible && isVisible { onShow() }
        }
    }
  }
}

private extension KeyboardRect {
  init(_ rect: CGRect) {
    self.init(
      x: Double(rect.origin.x),
      y: Double(rect.origin.y),
      width: Double(rect.size.width),
      height: Double(rect.size.height)
    )
  }
}

private enum FirstResponderProbe {
  static weak var current: UIResponder?
}

private extension UIResponder {
  /// Returns true when the current first responder inside `window` is an editable text input that
  /// can legitimately host a software or hardware keyboard.
  static func hasActiveTextInputFirstResponder(in window: UIWindow) -> Bool {
    FirstResponderProbe.current = nil
    UIApplication.shared.sendAction(
      #selector(UIResponder.kettu_reportFirstResponder(_:)),
      to: nil,
      from: nil,
      for: nil
    )
    guard let responder = FirstResponderProbe.current else { return false }
    FirstResponderProbe.current = nil

    if let view = responder as? UIView {
      guard view.window === window else { return false }
    } else if let controller = responder as? UIViewController {
      guard controller.viewIfLoaded?.window === window else { return false }
    }

    // Read-only selectable UITextView overlays (such as reply text selection) become first
    // responder for the edit menu without showing a keyboard.
    if let textView = responder as? UITextView {
      return textView.isEditable
    }
    if responder is UITextField || responder is UISearchBar {
      return true
    }
    return responder is UIKeyInput
  }

  @objc private func kettu_reportFirstResponder(_ sender: Any?) {
    FirstResponderProbe.current = self
  }
}

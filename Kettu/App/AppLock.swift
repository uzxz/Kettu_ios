import Foundation
import KettuKit
import LocalAuthentication
import SwiftUI

/// Face ID or the passcode when the user turned it on: before Kettu shows, before an answer that
/// allows an agent's request, and before choosing Full access in the composer.
@Perceptible
final class AppLock {
  static let unlockKey = "faceIDUnlock"
  static let allowKey = "faceIDBeforeAllowing"
  static let fullAccessKey = "faceIDBeforeFullAccess"
  /// How long Kettu may be out of sight before it locks, in seconds; 0 locks as it leaves.
  static let delayKey = "faceIDLockDelay"
  static let delays = [0, 60, 300, 900]

  typealias Cover = AppLockState.Cover

  private var state: AppLockState
  private(set) var unlocking = false
  var failure: String?
  @PerceptionIgnored private let window = LockCoverWindow()

  init() {
    let enabled = UserDefaults.standard.bool(forKey: Self.unlockKey)
    var initialLocked = enabled
    #if DEBUG
      // A gallery shows the pages behind the lock, for pictures of them.
      if UserDefaults.standard.string(forKey: "KettuGallery") != nil { initialLocked = false }
    #endif
    state = AppLockState(isEnabled: enabled, locked: initialLocked)
  }

  var locked: Bool { state.locked }

  /// Whether the user asked for Face ID before Kettu shows.
  var isOn: Bool { UserDefaults.standard.bool(forKey: Self.unlockKey) }

  /// What covers Kettu's main pages: the locked page while locked, or a blur in `.background`
  /// when App Lock is enabled so the App Switcher snapshot stays private.
  var cover: Cover {
    var current = state
    current.setEnabled(isOn)
    return current.cover
  }

  func showsMain(_ shows: Bool) {
    state.setEnabled(isOn)
    let effect = state.setGuardsMain(shows)
    window.show(effect.cover, lock: self, animated: effect.animated)
  }

  /// Applies a change to the "Require Face ID to open Kettu" setting immediately.
  func setEnabled(_ enabled: Bool) {
    let effect = state.setEnabled(enabled)
    if !enabled { failure = nil }
    window.show(effect.cover, lock: self, animated: effect.animated)
  }

  /// The scene moved: Kettu locks on its way to the background, or once back after longer than the
  /// chosen delay, and asks for Face ID as it comes to the front.
  func sceneChanged(from old: ScenePhase, to new: ScenePhase) {
    let effect = state.sceneChanged(
      from: AppLockState.ScenePhase(old),
      to: AppLockState.ScenePhase(new),
      isEnabled: isOn,
      delaySeconds: UserDefaults.standard.integer(forKey: Self.delayKey))
    window.show(effect.cover, lock: self, animated: effect.animated)
    if effect.shouldAutoUnlock { Task { await unlock(automatic: true) } }
  }

  /// `automatic` as Kettu comes to the front, which asks only until the user has declined once, and
  /// only while still in front: locking the phone passes through active on its way to the
  /// background, and an ask from there fails at once and would count as declined.
  func unlock(automatic: Bool = false) async {
    state.setEnabled(isOn)
    guard state.canUnlock(automatic: automatic, unlocking: unlocking) else { return }
    unlocking = true
    defer { unlocking = false }
    switch await Self.confirm(reason: String(localized: "Unlock Kettu")) {
    case .confirmed:
      failure = nil
      let effect = state.didUnlock()
      window.show(effect.cover, lock: self, animated: effect.animated)
    case .cancelled:
      failure = nil
      state.didDeclineUnlock()
    case .failed(let message):
      failure = message
      state.didDeclineUnlock()
    }
  }

  /// Whether an answer that allows a request may go: at once, unless the user asked for Face ID first.
  static func mayAllow() async -> Bool {
    guard UserDefaults.standard.bool(forKey: allowKey) else { return true }
    if case .confirmed = await confirm(reason: String(localized: "Allow the agent's request")) { return true }
    return false
  }

  /// Whether Full access may be chosen: at once, unless the user asked for Face ID first.
  static func mayChooseFullAccess() async -> Bool {
    guard UserDefaults.standard.bool(forKey: fullAccessKey) else { return true }
    if case .confirmed = await confirm(reason: String(localized: "Choose Full access")) { return true }
    return false
  }

  enum Outcome {
    case confirmed, cancelled
    case failed(String)
  }

  /// The biometry currently configured on this device.
  static var biometry: LABiometryType {
    LAContext().biometryKindNow
  }

  static func confirm(reason: String) async -> Outcome {
    let context = LAContext()
    var problem: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
      // A phone with no passcode has no lock to ask for.
      if problem?.code == LAError.passcodeNotSet.rawValue { return .confirmed }
      return .failed(problem?.localizedDescription ?? "")
    }
    do {
      return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        ? .confirmed : .cancelled
    } catch let error as LAError
      where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel
    {
      return .cancelled
    } catch {
      return .failed(error.localizedDescription)
    }
  }
}

extension AppLockState.ScenePhase {
  init(_ phase: ScenePhase) {
    switch phase {
    case .active: self = .active
    case .inactive: self = .inactive
    case .background: self = .background
    @unknown default: self = .background
    }
  }
}

/// Kettu locked: the app's icon and "Kettu is locked", the biometry glyph on a glass disc at the
/// bottom as the only control, with one line under it. Face ID starts by itself as the app comes to
/// the front; tapping the glyph tries again, and iOS falls back to the passcode. The App Switcher
/// shows the same page while locked.
struct AppLockedView: View {
  let lock: AppLock
  @State private var biometry = LAContext().biometryKindNow

  var body: some View {
    WithPerceptionTracking {
      ZStack(alignment: .top) {
        VStack(spacing: 0) {
          AppIconChoice.current.preview
            .resizable()
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color(red: 180 / 255, green: 60 / 255, blue: 10 / 255).opacity(0.3), radius: 15, y: 14)
            .accessibilityHidden(true)
          Text("Kettu is locked")
            .font(.system(size: 22, weight: .semibold))
            .tracking(-0.44)
            .foregroundStyle(Palette.ink)
            .padding(.top, 20)
            .accessibilityAddTraits(.isHeader)
          if let failure = lock.failure {
            Text(failure)
              .font(.system(size: 13))
              .foregroundStyle(Palette.dangerStrong)
              .multilineTextAlignment(.center)
              .padding(.top, 12)
          }
        }
        .padding(.top, 250)
        .padding(.horizontal, 30)
        VStack(spacing: 14) {
          Spacer(minLength: 0)
          Button {
            Task { await lock.unlock() }
          } label: {
            glyph
              .foregroundStyle(Palette.ink)
              .frame(width: 72, height: 72)
              .kettuGlass(in: Circle(), interactive: true)
              .contentShape(Circle())
          }
          // unlock() ignores a tap while Face ID is already up, so the glyph stays at full ink.
          .buttonStyle(.plain)
          .accessibilityLabel(hint)
          Text(hint)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink3)
            .accessibilityHidden(true)
        }
        .padding(.bottom, 74)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .listGround()
      .ignoresSafeArea()
    }
  }

  @ViewBuilder private var glyph: some View {
    switch biometry {
    case .faceID: Image(icon: .face).font(.system(size: 34))
    case .touchID: Image(systemName: "touchid").font(.system(size: 32, weight: .light))
    default: Image(icon: .lock).font(.system(size: 30))
    }
  }

  private var hint: LocalizedStringKey {
    switch biometry {
    case .faceID: "Tap to unlock with Face ID"
    case .touchID: "Tap to unlock with Touch ID"
    default: "Tap to unlock"
    }
  }
}

extension LAContext {
  /// The biometry this device has set up, read once the policy is checked.
  fileprivate var biometryKindNow: LABiometryType {
    _ = canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    return biometryType
  }
}

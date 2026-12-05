import SwiftUI

extension EnvironmentValues {
  private enum AppModelKey: EnvironmentKey {
    static var defaultValue: AppModel? { nil }
  }

  /// Root `AppModel` injected by `KettuApp` (and debug galleries), matching iOS 17+
  /// type-keyed environment lookup semantics for non-optional reads.
  ///
  /// Read-only by design: on iOS 16, `swift_setAtWritableKeyPath` invokes a computed
  /// property's getter before its setter when projecting a mutable address for
  /// `.environment(\.appModel, ...)`, which would hit `preconditionFailure` on launch.
  /// Inject via `View.kettuAppEnvironment(_:)` or `.environment(\.appModelOptional, ...)` instead.
  var appModel: AppModel {
    guard let model = self[AppModelKey.self] else {
      preconditionFailure("AppModel was not injected into the SwiftUI environment.")
    }
    return model
  }

  /// Optional `AppModel` lookup matching iOS 17+ optional type-keyed environment reads.
  var appModelOptional: AppModel? {
    get { self[AppModelKey.self] }
    set { self[AppModelKey.self] = newValue }
  }
}

extension View {
  /// Injects `AppModel` into the SwiftUI environment through the optional key path so iOS 16
  /// `WritableKeyPath` projection never triggers `EnvironmentValues.appModel`'s non-optional getter.
  func kettuAppEnvironment(_ app: AppModel) -> some View {
    environment(\.appModelOptional, app)
  }
}

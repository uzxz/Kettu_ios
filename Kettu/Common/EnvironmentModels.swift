import SwiftUI

extension EnvironmentValues {
  private enum AppModelKey: EnvironmentKey {
    static var defaultValue: AppModel? { nil }
  }

  /// Root `AppModel` injected by `KettuApp` (and debug galleries), matching iOS 17+
  /// type-keyed environment lookup semantics for non-optional reads.
  var appModel: AppModel {
    get {
      guard let model = self[AppModelKey.self] else {
        preconditionFailure("AppModel was not injected into the SwiftUI environment.")
      }
      return model
    }
    set { self[AppModelKey.self] = newValue }
  }

  /// Optional `AppModel` lookup matching iOS 17+ optional type-keyed environment reads.
  var appModelOptional: AppModel? {
    get { self[AppModelKey.self] }
    set { self[AppModelKey.self] = newValue }
  }
}

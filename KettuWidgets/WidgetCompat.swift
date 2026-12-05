import SwiftUI
import WidgetKit

extension View {
  /// iOS 16.4+ compatible widget container background: uses native `.containerBackground(for: .widget)`
  /// on iOS 17+ and falls back to an inset background container on iOS 16.
  @ViewBuilder
  func widgetCardBackground<Background: View>(
    family: WidgetFamily,
    @ViewBuilder _ background: () -> Background
  ) -> some View {
    if #available(iOS 17.0, *) {
      self.containerBackground(for: .widget) {
        background()
      }
    } else {
      switch family {
      case .systemSmall, .systemMedium, .systemLarge:
        self
          .padding(14)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background { background() }
      default:
        self
          .background { background() }
      }
    }
  }
}

import SwiftUI
import UIKit

/// The app's icon: the fox-orange Kettu, or one of the brand's five plain versions. The bots' colors
/// are not offered; they belong to the bots.
enum AppIconChoice: String, CaseIterable, Identifiable {
  case kettu, ink, paper, orangeFlat, inkSheets, paperSheets

  var id: String { rawValue }

  /// The one iOS shows now.
  static var current: AppIconChoice {
    allCases.first { $0.alternateName == UIApplication.shared.alternateIconName } ?? .kettu
  }

  /// The alternate icon's name in the asset catalog; nil for the primary one.
  var alternateName: String? {
    switch self {
    case .kettu: nil
    case .ink: "AppIcon-Ink"
    case .paper: "AppIcon-Paper"
    case .orangeFlat: "AppIcon-OrangeFlat"
    case .inkSheets: "AppIcon-InkSheets"
    case .paperSheets: "AppIcon-PaperSheets"
    }
  }

  var name: String {
    switch self {
    case .kettu: "Kettu"
    case .ink: "Ink"
    case .paper: "Paper"
    case .orangeFlat: "Orange Flat"
    case .inkSheets: "Ink Sheets"
    case .paperSheets: "Paper Sheets"
    }
  }

  /// A small copy to show, since iOS gives no image of an app icon.
  var preview: Image {
    switch self {
    case .kettu: Image(.appIconPreviewKettu)
    case .ink: Image(.appIconPreviewInk)
    case .paper: Image(.appIconPreviewPaper)
    case .orangeFlat: Image(.appIconPreviewOrangeFlat)
    case .inkSheets: Image(.appIconPreviewInkSheets)
    case .paperSheets: Image(.appIconPreviewPaperSheets)
    }
  }
}

/// Picks the app's icon from the six as tiles, the chosen one ringed and checked. iOS confirms each
/// change with a notice of its own.
struct AppIconView: View {
  @State private var choice = AppIconChoice.current
  @State private var failure: String?

  var body: some View {
    Form {
      Section {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 20) {
          ForEach(AppIconChoice.allCases) { cell($0) }
        }
        .formRowInsets(EdgeInsets(top: 22, leading: 12, bottom: 18, trailing: 12))
      } footer: {
        FormFootnoteMark {
          Text("Kettu follows the Home Screen's dark and tinted icon styles. The five plain ones stay as they are.")
          Text(
            "It changes on the Home Screen, in the App Switcher and on notifications at once. iOS shows a short notice."
          )
          .padding(.top, 2)
        }
      }
    }
    .formPage(Text("App icon"))
    .alert(
      "Couldn't change the icon", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  private func cell(_ item: AppIconChoice) -> some View {
    let chosen = item == choice
    let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
    return Button {
      pick(item)
    } label: {
      VStack(spacing: 9) {
        item.preview
          .resizable()
          .frame(width: 78, height: 78)
          .clipShape(shape)
          // An edge on both grounds: the Ink icon is nearly the dark card's color.
          .overlay(shape.strokeBorder(Color(light: 0x000000, 0.12, dark: 0xFFFFFF, 0.16), lineWidth: 0.5))
          .shadow(color: .black.opacity(0.18), radius: 6, y: 5)
          .padding(3)
          .overlay {
            if chosen {
              RoundedRectangle(cornerRadius: 22, style: .continuous)
                .inset(by: -2)
                .strokeBorder(Palette.control, lineWidth: 2)
            }
          }
        HStack(spacing: 4) {
          if chosen {
            Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.control)
          }
          Text(verbatim: item.name)
            .fontWeight(chosen ? .medium : .regular)
            .foregroundStyle(chosen ? Palette.ink : Palette.ink2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .frame(height: 18)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.name)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func pick(_ item: AppIconChoice) {
    guard item != choice else { return }
    Task {
      do {
        try await UIApplication.shared.setAlternateIconName(item.alternateName)
        withAnimation(.kettuSnappy) { choice = item }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

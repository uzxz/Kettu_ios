import KettuKit
import SwiftUI
import UIKit

/// Squircle 风格 Bot 头像：渲染内置折纸动物预设、字母单字或自定义上传图片（`bots.readAvatar`），
/// 右下角按高保真规范展示简洁状态圆点（审批橙点 / 活跃绿点 / 暂停灰点）。
struct BotAvatarView: View {
  let avatar: BotAvatar
  var size: CGFloat = 44
  var status: BotStatus? = nil
  var host: HostModel? = nil
  var botId: String? = nil
  var fallbackName: String = ""
  /// 状态圆点外圈切割色，应与所在容器背景色保持一致。
  var ground: Color = Palette.app
  /// 空闲但在线活跃 Bot 是否显示右下角绿色就绪圆点。
  var showReadyDot: Bool = false

  @State private var loadedImage: UIImage?

  private var cornerRadius: CGFloat { size * 0.265 }

  var body: some View {
    WithPerceptionTracking {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      ZStack {
        content
          .frame(width: size, height: size)
          .clipShape(shape)
          .overlay {
            shape.strokeBorder(Palette.line, lineWidth: 0.5)
          }
      }
      .overlay(alignment: .bottomTrailing) {
        if let status {
          statusBadge(status)
        }
      }
      .task(id: imageLoadKey) {
        await loadCustomImageIfNeeded()
      }
      .accessibilityHidden(true)
    }
  }

  private var imageLoadKey: String? {
    guard case .image(let file, _) = avatar, let host, let botId, !file.isEmpty else { return nil }
    return "\(host.id)/\(botId)/\(file)"
  }

  @ViewBuilder private var content: some View {
    switch avatar {
    case .preset(let preset, let palette):
      ZStack {
        palette.gradient
        Image(preset.assetName)
          .resizable()
          .interpolation(.high)
          .scaledToFill()
      }
    case .monogram(let text, let palette):
      monogramTile(text: text, palette: palette)
    case .image(_, let crop):
      if let loadedImage {
        let scale = max(1.0, min(4.0, crop?.scale ?? 1.0))
        let offsetX = (crop?.x ?? 0) * size
        let offsetY = (crop?.y ?? 0) * size
        Image(uiImage: loadedImage)
          .resizable()
          .interpolation(.high)
          .scaledToFill()
          .scaleEffect(scale)
          .offset(x: offsetX, y: offsetY)
      } else {
        monogramTile(text: fallbackInitials, palette: .slate)
      }
    }
  }

  private func monogramTile(text: String, palette: BotAvatarPalette) -> some View {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let display = trimmed.isEmpty ? fallbackInitials : String(trimmed.prefix(2)).uppercased()
    return ZStack {
      palette.gradient
      Text(verbatim: display)
        .font(.system(size: size * (display.count > 1 ? 0.36 : 0.44), weight: .bold, design: .rounded))
        .foregroundStyle(palette.ink)
        .minimumScaleFactor(0.7)
        .lineLimit(1)
    }
  }

  private var fallbackInitials: String {
    let trimmed = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return "B" }
    return String(first).uppercased()
  }

  @ViewBuilder private func statusBadge(_ status: BotStatus) -> some View {
    let dotSize = max(8, min(11, size * 0.24))
    let offset = max(1.5, size * 0.045)
    switch status {
    case .needsYou:
      Circle()
        .fill(Palette.attDot)
        .frame(width: dotSize, height: dotSize)
        .padding(2)
        .background(ground, in: Circle())
        .offset(x: offset, y: offset)
    case .running:
      Circle()
        .fill(Palette.online)
        .frame(width: dotSize, height: dotSize)
        .padding(2)
        .background(ground, in: Circle())
        .offset(x: offset, y: offset)
    case .paused:
      Circle()
        .fill(Palette.disabled)
        .frame(width: dotSize, height: dotSize)
        .padding(2)
        .background(ground, in: Circle())
        .offset(x: offset, y: offset)
    case .idle:
      if showReadyDot {
        Circle()
          .fill(Palette.online)
          .frame(width: dotSize, height: dotSize)
          .padding(2)
          .background(ground, in: Circle())
          .offset(x: offset, y: offset)
      }
    }
  }

  private func loadCustomImageIfNeeded() async {
    guard case .image(let file, _) = avatar, !file.isEmpty, let host, let botId else {
      loadedImage = nil
      return
    }
    loadedImage = await host.botAvatarImage(botId)
  }
}

extension BotAvatarPalette {
  /// 适配浅色与暗黑模式的柔和渐变色板。
  var gradient: LinearGradient {
    LinearGradient(colors: [topColor, bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing)
  }

  var topColor: Color {
    switch self {
    case .fox: Color(light: 0xFFE8DB, dark: 0x4A2616)
    case .slate: Color(light: 0xE7EBF0, dark: 0x2B3038)
    case .sage: Color(light: 0xDFEFE6, dark: 0x1D392C)
    case .indigo: Color(light: 0xE5E8FF, dark: 0x252B4D)
    case .amber: Color(light: 0xFCEFD6, dark: 0x453216)
    case .rose: Color(light: 0xFBE4EA, dark: 0x47232E)
    case .cyan: Color(light: 0xDFF3F7, dark: 0x1A3840)
    case .plum: Color(light: 0xEFE4F8, dark: 0x38244A)
    }
  }

  var bottomColor: Color {
    switch self {
    case .fox: Color(light: 0xFAD3BF, dark: 0x33190E)
    case .slate: Color(light: 0xD3DBE4, dark: 0x1E2228)
    case .sage: Color(light: 0xC8E3D5, dark: 0x14291F)
    case .indigo: Color(light: 0xCFD6FC, dark: 0x1A1F3B)
    case .amber: Color(light: 0xF5DDAD, dark: 0x30220E)
    case .rose: Color(light: 0xF5C9D4, dark: 0x331720)
    case .cyan: Color(light: 0xC1E6EE, dark: 0x12282E)
    case .plum: Color(light: 0xDFC9F2, dark: 0x281836)
    }
  }

  var ink: Color {
    switch self {
    case .fox: Color(light: 0xB33F0E, dark: 0xFFA47A)
    case .slate: Color(light: 0x334155, dark: 0xCBD5E1)
    case .sage: Color(light: 0x1F6B48, dark: 0x7ED8AD)
    case .indigo: Color(light: 0x3730A3, dark: 0xA5B4FC)
    case .amber: Color(light: 0x925400, dark: 0xF6C775)
    case .rose: Color(light: 0xBE123C, dark: 0xFDA4AF)
    case .cyan: Color(light: 0x0E7490, dark: 0x67E8F9)
    case .plum: Color(light: 0x7E22CE, dark: 0xD8B4FE)
    }
  }
}

import KettuKit
import SwiftUI

/// 跨主机场景下将 Bot 与其归属 Home Host 配对的轻量引用模型。
struct HostBot: Identifiable, Equatable {
  let host: HostModel
  let bot: BotView

  var id: String { "\(host.id)/\(bot.id)" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.bot == rhs.bot
  }

  /// 按优先级排序：待审批 > 正在运行 > 近期活跃 > 暂停。
  @MainActor static func ordered(from hosts: [HostModel]) -> [HostBot] {
    let all = hosts.flatMap { host in host.bots.map { HostBot(host: host, bot: $0) } }
    return all.sorted { a, b in
      if a.bot.homePriority != b.bot.homePriority { return a.bot.homePriority < b.bot.homePriority }
      if a.bot.needsYouCount != b.bot.needsYouCount { return a.bot.needsYouCount > b.bot.needsYouCount }
      if a.bot.sortTimestamp != b.bot.sortTimestamp { return a.bot.sortTimestamp > b.bot.sortTimestamp }
      return a.bot.name.localizedStandardCompare(b.bot.name) == .orderedAscending
    }
  }
}

/// Home 首页置顶 Bots 区域（对齐高保真设计稿帧 01）：
/// - 0 个 Bot 时严格渲染为空（零占位）；
/// - 去掉外围上下硬分割线，白纸平铺紧凑 Bot 行，与下方 Projects / Sessions 无缝融合；
/// - 顶部显示 `Bots N` + 右侧 `All M ›` 快捷跳转 Bots 主列表。
struct HomeBotsSection: View {
  let hosts: [HostModel]
  let filteredHostId: String?
  @Environment(\.appModel) private var app

  private static let maxVisible = 3

  var body: some View {
    WithPerceptionTracking {
      let ordered = HostBot.ordered(from: hosts)
      if !ordered.isEmpty {
        let shown = Array(ordered.prefix(Self.maxVisible))
        SectionTitle(text: Text("Bots"), count: shown.count) {
          Button {
            app.selection = nil
            app.section = .bots
          } label: {
            HStack(spacing: 2) {
              Text("All \(ordered.count)")
                .monospacedDigit()
              Image(icon: .chevronRight)
                .font(Typography.icon(12, .semibold))
            }
            .font(Typography.scaled(13, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        VStack(spacing: 0) {
          ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
            BotCompactRow(host: item.host, bot: item.bot, showFolderIcon: false)
              .overlay(alignment: .top) {
                if index > 0 {
                  Rectangle()
                    .fill(Palette.lineSubtle)
                    .frame(height: 0.5)
                    .padding(.leading, 76)
                    .padding(.trailing, 20)
                }
              }
          }
        }
      }
    }
  }
}

/// 首页与 Bots 主列表共用的 66pt 白纸平铺紧凑 Bot 行（对齐帧 01 / 02 / 03）：
/// - 44pt 折纸头像 + 右下状态圆点；
/// - 第 1 行：名称 + 最多 2 枚极简灰底微点渠道标签 + 相对时间；
/// - 第 2 行：状态副标题 + 审批红点徽标或狐狸橙 `DotMatrix`；
/// - 第 3 行：直显受管项目范围（`host · 📁 proj1, proj2` 或 `host · Any project`）。
struct BotCompactRow: View {
  let host: HostModel
  let bot: BotView
  /// 在 Bots 主列表中在项目名前附带蓝色小文件夹标，首页中保持更轻盈文字。
  var showFolderIcon: Bool = true
  var onEdit: (() -> Void)? = nil
  var onEditProjects: (() -> Void)? = nil
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let requests = host.requests(forBot: bot.id)
      let channels = BotDisplay.activeChannels(for: bot, allChannels: host.botChannels)
      let subtitle = BotDisplay.contactSubtitle(for: bot, requests: requests)
      let needsCount = max(bot.needsYouCount, host.waitingBotWorkCount(for: bot.id))
      let isWorking = bot.activeCount > 0 || bot.status == .running
      let scope = BotDisplay.managedProjectsSummary(for: bot, host: host)
      let hasConnectedChannel = channels.contains { $0.state == .connected }

      Button {
        app.open(BotRef(hostId: host.id, botId: bot.id))
      } label: {
        HStack(alignment: .center, spacing: 12) {
          BotAvatarView(
            avatar: bot.avatar,
            size: 44,
            status: needsCount > 0 ? .needsYou : bot.status,
            host: host,
            botId: bot.id,
            fallbackName: bot.name,
            ground: Palette.app,
            showReadyDot: hasConnectedChannel && !bot.paused && host.state.isConnected
          )

          VStack(alignment: .leading, spacing: 2.5) {
            // 第 1 行：名称 + 极简微点渠道标 + 最近时间
            HStack(alignment: .center, spacing: 6) {
              Text(verbatim: bot.name)
                .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)

              ForEach(channels.prefix(2)) { ch in
                BotChannelMicroTag(channel: ch)
              }

              Spacer(minLength: 4)

              if bot.sortTimestamp > 0 {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                  Text(verbatim: RelativeTime.short(bot.sortTimestamp, now: context.date))
                    .font(Typography.scaled(12, relativeTo: .caption2))
                    .foregroundStyle(Palette.faint)
                    .monospacedDigit()
                }
                .fixedSize()
              }
            }

            // 第 2 行：状态副标题 + 审批红标或运行点阵
            HStack(alignment: .center, spacing: 8) {
              subtitleText(subtitle)
                .font(Typography.scaled(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

              if needsCount > 0 {
                Text(needsCount, format: .number)
                  .font(Typography.scaled(11.5, .bold, relativeTo: .caption2))
                  .monospacedDigit()
                  .foregroundStyle(.white)
                  .padding(.horizontal, 6)
                  .frame(minWidth: 20, minHeight: 20)
                  .background(Palette.dangerStrong, in: Capsule())
                  .accessibilityLabel(Text("\(needsCount) waiting for approval"))
              } else if isWorking {
                DotMatrix(phase: .chase, size: 14)
                  .frame(width: 18, height: 18)
                  .accessibilityLabel(Text("Running"))
              }
            }

            // 第 3 行：直显宿主机与受管项目范围
            HStack(spacing: 5) {
              Text(verbatim: scope.hostName)
                .fixedSize()
              Text(verbatim: "·")
                .fixedSize()
              if showFolderIcon && !scope.isAny {
                Image(icon: .folder)
                  .font(Typography.icon(11))
                  .foregroundStyle(Palette.folder)
                  .fixedSize()
              }
              Text(verbatim: scope.projectsText)
                .lineLimit(1)
            }
            .font(Typography.scaled(12, relativeTo: .caption2))
            .foregroundStyle(Palette.faint)
            .padding(.top, 0.5)
          }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
        .opacity(host.isOffline ? 0.52 : (bot.paused ? 0.72 : 1))
      }
      .buttonStyle(RowPressStyle())
      .contextMenu {
        Button {
          host.setBotPaused(bot.id, paused: !bot.paused)
        } label: {
          Label(bot.paused ? "Resume Bot" : "Pause Bot", icon: bot.paused ? .play : .pause)
        }
        .disabled(!host.state.isConnected)
        if let onEditProjects {
          Button(action: onEditProjects) {
            Label("Managed projects", icon: .folder)
          }
          .disabled(!host.state.isConnected)
        }
        if let onEdit {
          Button(action: onEdit) {
            Label("Edit Bot", icon: .edit)
          }
          .disabled(!host.state.isConnected)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }

  @ViewBuilder private func subtitleText(_ subtitle: (prefix: String?, text: String, attention: Bool)) -> some View {
    if let prefix = subtitle.prefix {
      let prefixColor = subtitle.attention ? Palette.att : Palette.ink2
      Text("\(Text(verbatim: "[\(prefix)]").fontWeight(.semibold).foregroundStyle(prefixColor)) \(subtitle.text)")
    } else {
      Text(verbatim: subtitle.text)
    }
  }
}

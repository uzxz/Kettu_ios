import KettuKit
import SwiftUI

/// A message another session's agent sent, or one Kettu wrote, as a quoted card on the agent's
/// side, headed by the sender's mark and title; only the user's own messages are bubbles. A tap on
/// the head opens the sender's session.
struct QuotedMessage: View {
  let entry: UserEntry
  let model: SessionModel
  /// Across the column, as a sub-agent's instructions are.
  var wide = false
  /// The head's words in place of the sender's title.
  var heading: String?
  /// The agent whose mark heads it, when no sender names one.
  var markAgent: String?

  var body: some View {
    WithPerceptionTracking {
      let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
      let text = entry.content.plainText
      VStack(alignment: .leading, spacing: 6) {
        QuotedMessageHead(entry: entry, host: model.host, heading: heading, markAgent: markAgent)
        MarkdownText(markdown: text, font: .system(size: 15.5), projectPath: model.folder, selectsText: false)
          .foregroundStyle(Palette.prose)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .padding(.bottom, 12)
      .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
      .raised(.card, in: shape)
      .contentShape(.contextMenuPreview, shape)
      .contextMenu {
        Button {
          UIPasteboard.general.string = text
        } label: {
          Label {
            Text("Copy")
          } icon: {
            Image(icon: .copy)
          }
        }
      }
      .padding(.trailing, wide ? 0 : 30)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// The head of a quoted message, a view of its own so that only it reads the sender's summary,
/// which changes with the sender's every step, and the text under it is not drawn again with it.
private struct QuotedMessageHead: View {
  let entry: UserEntry
  let host: HostModel
  let heading: String?
  let markAgent: String?
  @Environment(\.appModel) private var app

  private var sender: SessionSummary? { entry.from.flatMap { host.summary($0.sessionId) } }

  var body: some View {
    WithPerceptionTracking {
      let row = HStack(spacing: 7) {
        if entry.kettu == true {
          Image(.appIconPreviewKettu).resizable().frame(width: 18, height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
        } else if let agentId = sender?.agentId ?? markAgent {
          AgentMark(agentId, size: 14)
        }
        Text(verbatim: title)
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.threadInk)
          .lineLimit(1)
        if entry.from != nil && heading == nil {
          Image(icon: .reply).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint).accessibilityHidden(true)
        }
      }
      if let from = entry.from, sender != nil, heading == nil {
        Button {
          app.open(.session(SessionRef(hostId: host.id, sessionId: from.sessionId)))
        } label: {
          row.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens that session"))
      } else {
        row
      }
    }
  }

  private var title: String {
    if let heading { return heading }
    if entry.kettu == true { return "Kettu" }
    return sender?.title ?? entry.from?.title ?? String(localized: "Another session")
  }
}

/// Kettu's report that a turn this session asked another one for has ended, as one muted line:
/// how it ended, the agent and the sender's title, which opens it. Its text is not shown.
struct ReportLine: View {
  let from: FromSession
  let ended: FromSession.Ended
  let host: HostModel
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let summary = host.summary(from.sessionId)
      let title = summary?.title ?? from.title
      Button {
        app.open(.session(SessionRef(hostId: host.id, sessionId: from.sessionId)))
      } label: {
        HStack(spacing: 7) {
          Image(icon: mark.icon).font(Typography.icon(14)).foregroundStyle(mark.color).accessibilityHidden(true)
          Text(verbatim: words).fixedSize()
          if let title {
            Text(verbatim: "·")
            Text(verbatim: title).fontWeight(.medium).foregroundStyle(Palette.threadText).lineLimit(1)
            Image(icon: .external).font(Typography.icon(12)).foregroundStyle(Palette.threadFaint)
              .padding(.leading, -3)
              .accessibilityHidden(true)
          }
        }
        .threadFont(13.5, relativeTo: .footnote)
        .foregroundStyle(Palette.threadMuted)
        .frame(minHeight: 24)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(summary == nil)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var words: String {
    switch ended.stopReason {
    case .endTurn: String(localized: "\(ended.agent) finished")
    case .cancelled: String(localized: "\(ended.agent) was stopped")
    case nil: String(localized: "\(ended.agent) failed")
    case .maxTokens, .maxTurnRequests, .refusal: String(localized: "\(ended.agent) stopped")
    }
  }

  private var mark: (icon: ImageResource, color: Color) {
    switch ended.stopReason {
    case .endTurn: (.checkCircle, Palette.ok)
    case nil: (.alertCircle, Palette.dangerStrong)
    default: (.stopCircle, Palette.threadFaint)
    }
  }
}

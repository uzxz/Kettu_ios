import KettuKit
import SwiftUI

// What a listing's page is drawn with (`.lcard`, `.kv2`, `.kvl`, `.glassbar`): the head card with
// its tile, name and kind, who publishes it, one line and its facts; the bar at the foot with the
// page's one action, or Installed with its switch and the rest in a menu; and the rows that ask
// which agents get it.

/// A listing's head (`.card.lcard`): the 64-point tile, the name with its kind, who publishes it,
/// its line, and the facts under a hairline.
struct MarketHeadCard<By: View, Facts: View>: View {
  let art: MarketTileArt
  let title: String
  var kind: MarketKind?
  var line: String?
  @ViewBuilder var by: By
  @ViewBuilder var facts: Facts

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 14) {
        MarketTile(art: art, size: .xlarge)
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .center, spacing: 8) {
            Text(verbatim: title)
              .font(Typography.scaled(20, .semibold, relativeTo: .title3))
              .tracking(-0.4)
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
            if let kind { kind }
          }
          by
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if let line, !line.isEmpty {
        Text(verbatim: line)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineSpacing(3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 13)
      }
      facts
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .kitCard(padding: nil)
    .padding(.top, 6)
    .formBareRow()
  }
}

/// Who publishes a listing, then the seal and Official for an official one (`.lhead-by`).
struct MarketByLine: View {
  let parts: [Text]
  var official = false
  /// Kettu's own icon before the part at this index, the publisher's.
  var markAt: Int?

  var body: some View {
    // Too narrow, the last of three or more parts goes before the publisher is cut.
    ViewThatFits(in: .horizontal) {
      line(parts).fixedSize(horizontal: true, vertical: false)
      if parts.count > 2 { line(Array(parts.dropLast())).fixedSize(horizontal: true, vertical: false) }
      line(parts)
    }
    .tracking(-0.135)
  }

  private func line(_ shown: [Text]) -> some View {
    HStack(spacing: 5) {
      ForEach(Array(shown.enumerated()), id: \.offset) { index, part in
        if index > 0 { Text(verbatim: "·") }
        if index == markAt { KettuPublisherMark() }
        part
      }
      if official {
        if !shown.isEmpty { Text(verbatim: "·") }
        MarketVerified()
        Text("Official")
      }
    }
  }
}

/// A listing's facts in two or three columns (`.kv2`): each its name over its value.
struct MarketFactGrid: View {
  struct Fact {
    let name: Text
    let value: AnyView
  }

  var columns = 2
  let facts: [Fact]

  var body: some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading), count: columns),
      alignment: .leading, spacing: 13.5
    ) {
      ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
        // The spacing stands in for the frame's 1.4 line height.
        VStack(alignment: .leading, spacing: 4) {
          fact.name.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
          fact.value.font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.top, 15.5)
    .padding(.bottom, 1.5)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 15.5)
  }
}

/// A listing's facts as rows (`.kvl`): the name at the left, the value at the right.
struct MarketFactRows: View {
  let facts: [(Text, Text)]

  var body: some View {
    VStack(spacing: 10) {
      ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          fact.0.foregroundStyle(Palette.ink3)
          Spacer(minLength: 8)
          fact.1.foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.85)
        }
      }
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .padding(.top, 15.5)
    .padding(.bottom, 1.5)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 15.5)
  }
}

/// The agents' marks before what they say, as "Works with" shows them.
struct MarketAgentMarks: View {
  let agentIds: [String]
  var size: CGFloat = 15
  let text: Text

  var body: some View {
    HStack(spacing: 5) {
      HStack(spacing: 3) {
        ForEach(Self.harnesses(agentIds).prefix(3), id: \.self) { AgentMark($0, size: size) }
      }
      text
    }
  }

  /// One mark per harness, in order.
  static func harnesses(_ ids: [String]) -> [String] {
    ids.map(AgentMark.harness).reduce(into: [String]()) { list, id in
      if !list.contains(id) { list.append(id) }
    }
  }
}

/// The bar at a listing's foot once it is here (`.gb-state`): the round check, Installed with a
/// line under it, its switch and the menu of the rest.
struct MarketInstalledBar<Items: View>: View {
  var title: Text = Text("Installed")
  var note: Text?
  var on: Binding<Bool>?
  var switchLabel: Text = Text("On")
  @ViewBuilder var items: Items

  var body: some View {
    MarketBar {
      MarketInstalledState(title: title, note: note)
      if let on {
        Toggle(isOn: on) { switchLabel }
          .kettuLabelsHidden()
          .toggleStyle(.soft)
      }
      MarketBarMore { items }
    }
  }
}

/// The round check on the success tint, with what is here and a line under it.
struct MarketInstalledState: View {
  var title: Text = Text("Installed")
  var note: Text?

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: .check).font(Typography.icon(20, .semibold)).foregroundStyle(Palette.success)
        .frame(width: 40, height: 40)
        .background(Palette.successTint, in: Circle())
        .overlay(Circle().strokeBorder(Palette.successEdge, lineWidth: 0.5))
      VStack(alignment: .leading, spacing: 0) {
        title.font(Typography.scaled(16, .semibold, relativeTo: .callout)).foregroundStyle(Palette.ink)
        if let note {
          note.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.leading, 4)
    .accessibilityElement(children: .combine)
  }
}

/// The bar's one wide action (`.btn.lg.pri`), turning while it runs.
struct MarketBarAction: View {
  let title: Text
  var icon: ImageResource?
  var prominent = true
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        if busy {
          ProgressView()
        } else {
          HStack(spacing: 6) {
            if let icon { Image(icon: icon).font(Typography.icon(18)) }
            title
          }
        }
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(prominent ? .primary(.large, fill: true) : .secondary(.large, fill: true))
    .disabled(busy)
  }
}

/// An agent to tick (`.frow` with `.cbx`): its mark, its name, a note when it can't take it.
struct MarketAgentTick: View {
  let agent: AgentStatus
  let on: Bool
  var note: Text?
  var enabled = true
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 12) {
        AgentMark(agent.id, size: 20).frame(width: 22)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: agent.name).foregroundStyle(Palette.ink).lineLimit(1)
          if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1) }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        Spacer(minLength: 8)
        MarketCheckbox(on: on && enabled)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.5)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// Which agents get it (`Choose agents  3 of 4`), each ticked or not; a change goes to the host
/// at once.
struct MarketChooseAgents: View {
  let model: MarketplaceModel
  let agents: MarketAgents
  var skills = false
  let set: (MarketAgents) -> Void

  var body: some View {
    WithPerceptionTracking {
      let chosen = Set(agents.ids(in: model, skills: skills))
      Section {
        ForEach(model.agents, id: \.id) { agent in
          let takes = !skills || MarketplaceModel.takesSkills(agent.id)
          MarketAgentTick(
            agent: agent, on: chosen.contains(agent.id),
            note: takes
              ? (AgentMark.harness(agent.id) == "opencode" ? Text("Takes it from its next start") : nil)
              : Text("Takes no Skills folder yet"),
            enabled: takes
          ) {
            set(agents.setting(agent.id, !chosen.contains(agent.id), in: model, skills: skills))
          }
        }
      } header: {
        MarketCountHeader(
          title: Text("Choose agents"),
          trailing: AnyView(
            MarketOfCount(
              count: chosen.count, total: model.agents.count { !skills || MarketplaceModel.takesSkills($0.id) })))
      }
    }
  }
}

/// What a server runs and what it needs (`.frow` with a second line).
struct MarketRunsAndNeeds: View {
  let host: HostModel
  let title: String
  let spec: McpSpec

  // The kit's two-line rows (`.frow` with `small`) are 3 points taller than the system's lines.
  var body: some View {
    WithPerceptionTracking {
      Section {
        if spec.isRemote {
          TwoLineLabel(
            title: Text("Runs nothing on \(host.displayName)"),
            note: Text("Connects to \(URL(string: spec.runs)?.host() ?? spec.runs)"), icon: .cloud
          )
          .padding(.vertical, 3)
        } else {
          TwoLineLabel(
            title: Text("Runs on \(host.displayName)"),
            note: Text(verbatim: spec.runs).font(Typography.mono(12.5, relativeTo: .footnote)), icon: .terminal
          )
          .padding(.vertical, 3)
        }
        if let flow = spec.oauthFlow {
          TwoLineLabel(
            title: flow == "device"
              ? Text("Connects with a code at \(title)") : Text("Signs in with a browser on \(host.displayName)"),
            note: Text("Kettu keeps the sign-in; no agent sees the token"), icon: .key
          )
          .padding(.vertical, 3)
        }
        ForEach(spec.inputs, id: \.name) { input in
          TwoLineLabel(
            title: Text("Needs \(Text(verbatim: input.name).font(Typography.mono(15, relativeTo: .callout)))"),
            note: input.description.map { Text(verbatim: $0) }
              ?? (input.secret ? Text("Kept in \(host.displayName)'s keychain") : nil),
            icon: .key
          )
          .padding(.vertical, 3)
        }
      } header: {
        Text("Runs and needs")
      }
    }
  }
}

/// "3 of 4", at the end of a group's title.
struct MarketOfCount: View {
  let count: Int
  let total: Int

  var body: some View {
    Text("\(count) of \(total)").fontWeight(.regular).foregroundStyle(Palette.ink3).monospacedDigit()
  }
}

extension MarketAgents {
  /// The agents ids it names, every agent the host lists for `.all`.
  @MainActor func ids(in model: MarketplaceModel, skills: Bool = false) -> [String] {
    let all = model.agents.filter { !skills || MarketplaceModel.takesSkills($0.id) }.map(\.id)
    switch self {
    case .all: return all
    case .some(let list): return all.filter(list.contains)
    }
  }

  /// This choice with one agent ticked or not; every agent ticked is `.all`.
  @MainActor func setting(_ agentId: String, _ on: Bool, in model: MarketplaceModel, skills: Bool = false)
    -> MarketAgents
  {
    let all = model.agents.filter { !skills || MarketplaceModel.takesSkills($0.id) }.map(\.id)
    var ids = Set(self.ids(in: model, skills: skills))
    if on { ids.insert(agentId) } else { ids.remove(agentId) }
    return Set(all).isSubset(of: ids) ? .all : .some(all.filter(ids.contains))
  }
}

/// "Every agent", or the agents named.
@MainActor func marketAgentWords(_ agents: MarketAgents, model: MarketplaceModel) -> Text {
  switch agents {
  case .all: Text("Every agent")
  case .some(let ids):
    ids.isEmpty
      ? Text("No agent") : Text(verbatim: ids.map(model.host.agentName).formatted(.list(type: .and)))
  }
}

/// Dates as a listing's facts show them: "Nov 14".
enum MarketDay {
  static func text(_ iso: String?) -> String? {
    guard let iso, let date = MarketDates.parse(iso) else { return nil }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

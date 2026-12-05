import KettuKit
import SwiftUI

// Adding your own to a computer: what follows adding an MCP server that signs in, and a skill from
// a folder on it.

/// What follows Add for a server that signs in: GitHub's device code entered here, or a browser
/// sign-in finished on the computer, where its callback lands; or that it could not be checked.
struct AddedServerSheet: View {
  let model: MarketplaceModel
  let added: AddedServer
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  private var host: HostModel { model.host }
  private var server: MarketServer { added.server }

  /// Who it signs in with: GitHub for the device code Kettu has an app for, else the service
  /// named by the URL.
  private var service: String {
    if added.flow == "device" { return "GitHub" }
    let parts = URL(string: server.spec.url ?? "")?.host()?.split(separator: ".").map(String.init) ?? []
    let named = parts.dropLast().last { !["mcp", "api", "www", "app"].contains($0) } ?? parts.first ?? server.name
    return MarketText.title(named)
  }

  var body: some View {
    WithPerceptionTracking {
      VStack(alignment: .leading, spacing: 0) {
        MarketSheetHead(title: String(localized: "Connect \(server.name)"))
        MarketSheetCard {
          HStack(spacing: 12) {
            MarketTile(art: .glyph(MarketTileArt.server))
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: server.name).font(Typography.mono(15, relativeTo: .body).weight(.medium))
              Text(verbatim: shortURL).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text("Added").font(.subheadline.weight(.medium)).foregroundStyle(Palette.ok)
          }
          .frame(minHeight: 60)
        }
        if let unchecked = added.unchecked {
          note(
            Text(
              "Couldn't check whether \(server.name) needs a sign-in: \(unchecked). Agents get it as you entered it."))
          done
        } else if added.flow == "device" {
          note(Text("It answered that it needs a sign-in with \(service), so Kettu connects it now."))
          device
        } else {
          note(Text("It answered that it needs a sign-in with \(service), which finishes in a browser."))
          MarketSheetCard {
            HStack(alignment: .top, spacing: 12) {
              Image(icon: .laptop).font(Typography.icon(22)).foregroundStyle(Palette.iconInk).frame(width: 30)
              VStack(alignment: .leading, spacing: 3) {
                Text("Finish connecting on \(host.displayName)").font(.headline)
                Text("Signing in to \(server.name) opens a browser on \(host.displayName). Connect it from Kettu there.")
                  .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
              }
            }
            .padding(.vertical, 12)
          }
          .padding(.top, 4)
          note(Text("It stays in Installed as Not connected until then, since you typed it in."))
          done
        }
      }
      .kettuOnChange(of: model.connecting) { _, now in
        // Connected: the sheet closes and the page's toast says who can use it.
        if now == nil, added.flow == "device", model.toast != nil { dismiss() }
      }
    }
  }

  private var shortURL: String {
    let url = server.spec.url ?? server.spec.runs
    return url.replacing(/^https?:\/\//, with: "").replacing(/\/$/, with: "")
  }

  private func note(_ text: Text) -> some View {
    text.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 10)
  }

  private var done: some View {
    Button {
      dismiss()
    } label: {
      Text("Done")
    }
    .buttonStyle(.primary(.large, fill: true))
    .padding(.top, 6)
  }

  @ViewBuilder private var device: some View {
    let state = model.connecting?.serverId == server.id ? model.connecting?.phase : nil
    switch state {
    case .waiting(.device(_, let code, let uri, _))?:
      Text("Enter this code at \(service)").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 4).padding(.bottom, 6)
      MarketSheetCard {
        CodeTiles(code: code).padding(.vertical, 8)
        Button {
          UIPasteboard.general.string = code
          if let url = URL(string: uri) { openURL(url) }
        } label: {
          Text("Copy code and open \(service)")
        }
        .buttonStyle(.primary(.large, fill: true))
        .padding(.vertical, 10)
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("Waiting for \(service)…").foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        .frame(minHeight: 46)
      }
      note(
        Text(
          "You enter a code at \(service). Kettu on \(host.displayName) keeps the sign-in, and its agents reach the server through Kettu."
        ))
    case .failed(let why)?:
      VStack(alignment: .leading, spacing: 2) {
        Label("It didn't connect", icon: .alertCircle)
          .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.danger)
        Text(why).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        Task { await model.connect(nil, kept: server, agents: .all) }
      } label: {
        Text("Get a new code")
      }
      .buttonStyle(.primary(.large, fill: true))
      .padding(.top, 14)
      done
    default:
      HStack(spacing: 8) {
        ProgressView()
        Text("Starting the sign-in on \(host.displayName)…").foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 18)
    }
  }
}

// MARK: A skill from a folder

/// The folder browser on the computer, its folders with a SKILL.md marked; Choose goes on to the
/// skill and the agents to give it to.
struct SkillFolderSheet: View {
  let model: MarketplaceModel

  var body: some View {
    WithPerceptionTracking {
      HostFolderBrowser(
        host: model.host, action: "Choose", verb: "Adds",
        note: Text(
          "Kettu copies the folder into its data on \(model.host.displayName) and hands it to the agents you choose. When the folder changes, update it from the skill's page."
        ),
        mark: { listing in
          listing.entries.contains { $0.kind == "file" && $0.name == "SKILL.md" } ? "SKILL.md" : nil
        },
        next: { path, close in AnyView(FolderSkillPage(model: model, path: path, close: close)) },
        choose: { _ in })
    }
  }
}

/// The skill a folder holds, as the computer read it, and the agents to give it to.
private struct FolderSkillPage: View {
  let model: MarketplaceModel
  let path: String
  let close: () -> Void
  @State private var skill: MarketSkill?
  @State private var failure: String?
  @State private var chosen: Set<String> = []
  @State private var busy = false

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          if let skill {
            HStack(spacing: 12) {
              MarketTile(art: .glyph(.sparkles))
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: skill.name).font(Typography.mono(16, relativeTo: .body).weight(.medium))
                if !skill.description.isEmpty {
                  Text(verbatim: skill.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
              }
            }
            .padding(.vertical, 4)
          } else if let failure {
            Label {
              Text(verbatim: failure).fixedSize(horizontal: false, vertical: true)
            } icon: {
              Image(icon: .alert).foregroundStyle(Palette.warning)
            }
          } else {
            FormLoadingRow()
          }
          LabeledContent {
            Text(verbatim: InstalledList.homeShort(path)).font(Typography.mono(13.5, relativeTo: .footnote))
              .lineLimit(1).truncationMode(.head)
          } label: {
            Label("Folder", icon: .folder)
          }
        }
        Section {
          ForEach(model.agents, id: \.id) { agent in
            let takes = MarketplaceModel.takesSkills(agent.id)
            Button {
              if chosen.contains(agent.id) { chosen.remove(agent.id) } else { chosen.insert(agent.id) }
            } label: {
              HStack(spacing: 12) {
                Bubble(size: 32) { AgentMark(agent.id, size: 19) }
                VStack(alignment: .leading, spacing: 1) {
                  Text(agent.name).foregroundStyle(.primary)
                  if !takes {
                    Text("Takes no Skills folder yet").font(.subheadline).foregroundStyle(.secondary)
                  }
                }
                Spacer(minLength: 8)
                MarketCheck(on: takes && chosen.contains(agent.id))
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!takes)
            .opacity(takes ? 1 : 0.5)
          }
        } header: {
          Text("Agents")
        } footer: {
          FormFootnoteMark {
            if let skill {
              Text(
                "As kettu:\(skill.name). Kettu keeps a copy, so a change in the folder needs Update on the skill's page.")
            }
          }
        }
      }
      .formPage(Text("Add a skill"))
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            ProgressView()
          } else {
            Button("Add", icon: .check, action: add)
              .disabled(skill == nil || chosen.isEmpty)
          }
        }
      }
      .task {
        chosen = Set(model.agents.filter { MarketplaceModel.takesSkills($0.id) }.map(\.id))
        do {
          skill = try await model.host.client.addSkill(.local(path: path))
        } catch {
          failure = error.localizedDescription
        }
      }
    }
  }

  private func add() {
    guard let skill else { return }
    let all = model.agents.filter { MarketplaceModel.takesSkills($0.id) }.map(\.id)
    let agents: MarketAgents = Set(all).isSubset(of: chosen) ? .all : .some(all.filter(chosen.contains))
    busy = true
    Task {
      defer { busy = false }
      if await model.keepSkill(skill, agents: agents) { close() }
    }
  }
}

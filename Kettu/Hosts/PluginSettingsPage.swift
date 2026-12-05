import KettuKit
import SwiftUI

// A computer's Plugins in its Settings: each installed Kettu plugin has a page with what it
// declares to set, its secrets, what its script may do, and Turn off and Uninstall. A secret can be
// entered here and goes to the computer over the encrypted channel; it is never read back.

/// The group in a computer's Settings that lists its plugins, each opening its own page.
struct PluginSettingsGroup: View {
  let host: HostModel

  private var plugins: HostPlugins { HostPlugins.of(host) }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if !plugins.installed.isEmpty {
          Section {
            ForEach(plugins.installed) { plugin in
              NavigationLink {
                PluginSettingsPage(host: host, pluginId: plugin.id)
              } label: {
                LabeledContent {
                  plugin.stateText.lineLimit(1)
                } label: {
                  Label {
                    Text(verbatim: title(plugin))
                  } icon: {
                    Image(icon: .puzzle)
                  }
                }
              }
            }
          } header: {
            Text("Plugins")
          }
        }
      }
    }
  }

  private func title(_ plugin: InstalledKettuPlugin) -> String {
    plugin.contents.shownTitle(locale: WorkflowLocale.code)
  }
}

struct PluginSettingsPage: View {
  let host: HostModel
  let pluginId: String
  @Environment(\.dismiss) private var dismiss
  @State private var failure: String?
  @State private var busy = false
  @State private var confirmRemove = false
  @State private var secret: PluginSetting?

  private var plugins: HostPlugins { HostPlugins.of(host) }
  private var plugin: InstalledKettuPlugin? { plugins.plugin(pluginId) }

  var body: some View {
    WithPerceptionTracking {
      Form {
        if let plugin {
          content(plugin)
        } else {
          Section {
            MarketNote(text: Text("This plugin isn't installed on \(host.displayName)."))
          }
        }
      }
      .formPage(
        Text(verbatim: plugin?.contents.shownTitle(locale: WorkflowLocale.code) ?? ""), computer: host, density: .compact
      )
      .failureAlert($failure)
      .alert(
        Text("Uninstall \(plugin?.contents.shownTitle(locale: WorkflowLocale.code) ?? "")?"),
        isPresented: $confirmRemove
      ) {
        Button("Cancel", role: .cancel) {}
        Button("Uninstall", role: .destructive) { uninstall() }
      } message: {
        Text("It leaves with everything it brought: its skills, MCP servers, commands, roles and Workflows.")
      }
      .sheet(item: $secret) { setting in
        PluginSecretSheet(host: host, pluginId: pluginId, setting: setting)
      }
      .task { await plugins.follow() }
    }
  }

  @ViewBuilder private func content(_ plugin: InstalledKettuPlugin) -> some View {
    let contents = plugin.contents
    Section {
      MarketRow(
        tile: MarketTile(art: .kettuPlugin(name: contents.name, icon: contents.icon), size: .list),
        title: contents.shownTitle(locale: WorkflowLocale.code), tight: true
      ) {
        MarketFacts(
          kind: MarketKind(text: String(localized: "Plugin"), icon: .puzzle),
          parts: facts(plugin))
      } trailing: {
        EmptyView()
      }
      .marketRowInsets(tight: true)
    }
    if let held = plugin.held {
      Section {
        Banner(tone: .warn, icon: .alert) {
          (held.version.map { Text("\($0) asks for more") } ?? Text("An update asks for more"))
            + Text(" — ") + Text("Review it in the Marketplace.")
        }
        .formBareRow()
      }
    }
    if !contents.settings.isEmpty {
      Section {
        ForEach(contents.settings) { setting in row(plugin, setting) }
      } header: {
        Text("Settings")
      } footer: {
        FormFootnoteMark {
          Text("Kept on \(host.displayName). Only you can change them.")
        }
      }
    }
    if contents.script != nil {
      let rows = PluginPermission.listed(contents.permissions)
      Section {
        if rows.isEmpty {
          PluginLine(icon: .info, title: Text("Asks for nothing beyond its own settings and storage"))
        } else {
          ForEach(rows) { PluginPermissionLine(permission: $0) }
        }
      } header: {
        Text("What its script can do")
      } footer: {
        FormFootnoteMark {
          Text("Read only. A script can't read your files, run commands or reach sites that aren't listed.")
        }
      }
    }
    Section {
      Toggle(isOn: Binding(get: { plugin.enabled }, set: { setEnabled($0) })) {
        Label("Turn on", icon: .power)
      }
      .disabled(busy)
      DestructiveRow(title: Text("Uninstall…")) { confirmRemove = true }
    }
  }

  /// "@lena · 1.2.0 · Script idle".
  private func facts(_ plugin: InstalledKettuPlugin) -> [Text] {
    var parts = [Text(verbatim: publisher(plugin))]
    if let version = plugin.contents.version { parts.append(Text(verbatim: version)) }
    parts.append(plugin.stateText)
    return parts
  }

  private func publisher(_ plugin: InstalledKettuPlugin) -> String {
    switch plugin.source {
    case .kettu:
      plugin.origin?.firstMatch(of: /^@([^\/]+)\//).map { "@\($0.1)" } ?? String(localized: "Kettu Marketplace")
    case .github(let url): githubShort(url)
    case .local: plugin.contents.author ?? String(localized: "A folder on this computer")
    }
  }

  @ViewBuilder private func row(_ plugin: InstalledKettuPlugin, _ setting: PluginSetting) -> some View {
    switch setting.type {
    case "boolean":
      Toggle(isOn: Binding(get: { flag(plugin, setting) }, set: { set(setting, .bool($0)) })) {
        label(setting)
      }
    case "select":
      LabeledContent {
        Menu {
          Picker(
            setting.title,
            selection: Binding(get: { text(plugin, setting) }, set: { set(setting, .text($0)) })
          ) {
            ForEach(setting.options ?? [], id: \.value) { Text(verbatim: $0.title).tag($0.value) }
          }
        } label: {
          MenuValue(
            text: Text(
              verbatim: setting.options?.first { $0.value == text(plugin, setting) }?.title ?? text(plugin, setting)))
        }
      } label: {
        label(setting)
      }
    case "secret":
      Button {
        secret = setting
      } label: {
        LabeledContent {
          HStack(spacing: 6) {
            if plugin.secretIsSet(setting.key) {
              Text("Set").foregroundStyle(Palette.success)
            } else {
              Text("Not set")
            }
            Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
          }
        } label: {
          label(setting)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    default:
      PluginTextRow(host: host, plugin: plugin, setting: setting, label: label(setting)) { failure = $0 }
    }
  }

  private func label(_ setting: PluginSetting) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(verbatim: setting.title)
      if let note = setting.description, !note.isEmpty {
        Text(verbatim: note).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
  }

  private func flag(_ plugin: InstalledKettuPlugin, _ setting: PluginSetting) -> Bool {
    if case .bool(let value)? = plugin.setting(setting.key) { return value }
    if case .bool(let value)? = setting.defaultValue { return value }
    return false
  }

  private func text(_ plugin: InstalledKettuPlugin, _ setting: PluginSetting) -> String {
    if case .text(let value)? = plugin.setting(setting.key) { return value }
    if case .text(let value)? = setting.defaultValue { return value }
    return ""
  }

  private func set(_ setting: PluginSetting, _ value: PluginSettingValue) {
    let client = host.client
    let plugins = plugins
    let id = pluginId
    Task {
      do {
        try await client.setPluginSetting(id: id, key: setting.key, value: value)
        await plugins.load()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func setEnabled(_ on: Bool) {
    busy = true
    let client = host.client
    let plugins = plugins
    let id = pluginId
    Task {
      defer { busy = false }
      do {
        plugins.keep(try await client.setPluginEnabled(id: id, enabled: on))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func uninstall() {
    busy = true
    let client = host.client
    let plugins = plugins
    let id = pluginId
    Task {
      defer { busy = false }
      do {
        try await client.uninstallPlugin(id: id)
        plugins.drop(id)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A short text setting: edited in place and saved when the keyboard is done.
private struct PluginTextRow<Label: View>: View {
  let host: HostModel
  let plugin: InstalledKettuPlugin
  let setting: PluginSetting
  let label: Label
  let fail: (String) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    WithPerceptionTracking {
      LabeledContent {
        TextField(setting.title, text: $draft)
          .multilineTextAlignment(.trailing)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .focused($focused)
          .onSubmit(save)
          .frame(maxWidth: 190)
      } label: {
        label
      }
      .onAppear { draft = current }
      .kettuOnChange(of: current) { if !focused { draft = current } }
      .kettuOnChange(of: focused) { _, now in if !now { save() } }
    }
  }

  private var current: String {
    if case .text(let value)? = plugin.setting(setting.key) { return value }
    if case .text(let value)? = setting.defaultValue { return value }
    return ""
  }

  private func save() {
    guard draft != current else { return }
    let client = host.client
    let id = plugin.id
    let key = setting.key
    let value = draft
    Task {
      do {
        try await client.setPluginSetting(id: id, key: key, value: .text(value))
        await HostPlugins.of(host).load()
      } catch {
        fail(error.localizedDescription)
        draft = current
      }
    }
  }
}

/// A secret a plugin declares: typed here, sent over the encrypted channel, kept on the computer.
private struct PluginSecretSheet: View {
  let host: HostModel
  let pluginId: String
  let setting: PluginSetting
  @Environment(\.dismiss) private var dismiss
  @State private var value = ""
  @State private var shown = false
  @State private var saving = false
  @State private var failure: String?

  private var plugin: InstalledKettuPlugin? { HostPlugins.of(host).plugin(pluginId) }
  private var isSet: Bool { plugin?.secretIsSet(setting.key) ?? false }
  private var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    WithPerceptionTracking {
      VStack(spacing: 0) {
        SheetHeader(title: Text(verbatim: setting.title), note: Text(verbatim: host.displayName))
        Form {
          Section {
            HStack(spacing: 8) {
              Group {
                if shown {
                  TextField(setting.title, text: $value)
                } else {
                  SecureField(setting.title, text: $value)
                }
              }
              .font(Typography.scaled(16, relativeTo: .body))
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .privacySensitive()
              Button {
                shown.toggle()
              } label: {
                Image(icon: shown ? .eye : .eyeOff).font(Typography.icon(17)).foregroundStyle(Palette.faint)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(shown ? "Hide the value" : "Show the value")
            }
            if isSet {
              Button(role: .destructive) {
                save(nil)
              } label: {
                Text("Clear it").foregroundStyle(Palette.dangerStrong)
              }
              .disabled(saving)
            }
          } footer: {
            FormFootnoteMark {
              Label {
                Text(
                  "Sent to \(host.displayName) over the encrypted channel and kept in its keychain. This \(UIDevice.current.model) keeps nothing, and the value is never shown again."
                )
              } icon: {
                Image(icon: .lock)
              }
            }
          }
        }
        .deskForm()
        SheetFooter {
          Button("Cancel") { dismiss() }.buttonStyle(.secondary(.large, fill: true))
          Button(isSet ? "Change" : "Save", action: { save(trimmed) })
            .buttonStyle(.primary(.large, fill: true))
            .kettuContainerRelativeFrame(.horizontal) { width, _ in width * 0.58 }
            .disabled(trimmed.isEmpty || saving)
        }
      }
      .background(Palette.desk.ignoresSafeArea())
      .failureAlert($failure)
      .interactiveDismissDisabled(saving)
      .onDisappear { value = "" }
      .presentationDetents([.height(340), .large])
      .kettuSheet(desk: true)
    }
  }

  private func save(_ next: String?) {
    saving = true
    let client = host.client
    let id = pluginId
    let key = setting.key
    Task {
      defer { saving = false }
      do {
        HostPlugins.of(host).keep(try await client.setPluginSecret(id: id, key: key, value: next))
        value = ""
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

import CoreImage.CIFilterBuiltins
import KettuKit
import SwiftUI

/// Remote access on a host: read-only status of host-managed security controls (switch,
/// permissions, relays, direct connections and local web client), paired devices, host rename,
/// and connection retry. Security settings and device management are changed on the host itself.
struct RemoteAccessPage: View {
  let host: HostModel
  @Environment(\.appModel) private var app
  @State private var failure: String?
  @State private var renaming = false
  @State private var measuringRelays = false

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    WithPerceptionTracking {
      Form {
        if let settings = admin.settings, let status = admin.remote {
          content(settings, status)
        } else {
          Section { LoadingRow(host: host) }
        }
      }
      .formPage(Text("Remote access"), computer: host)
      .sheet(isPresented: $renaming) {
        WithPerceptionTracking {
          NavigationStack {
            NameEditPage(
              title: String(localized: "Rename"), initial: admin.remote?.hostName ?? host.info.name,
              note: String(localized: "Every device of yours shows this name for the computer.")
            ) { name in
              try await admin.update(HostSettingsPatch().hostName(name))
            }
          }
        }
      }
      .failureAlert($failure)
    }
  }

  /// The host lets its owner choose among the Kettu relay, the owner's own relay and none.
  private var choosesRelay: Bool { admin.details?.ownRelay == true }

  @ViewBuilder private func content(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let alwaysOn = admin.details?.remoteSwitch == false
    let main = app.account.services.relay
    let line = StatusLine(status: status) { app.account.regionStatus.name(for: $0, main: main) }
    Section {
      LabeledContent {
        statusBadge(on: settings.remote.enabled)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Remote access")
          HStack(spacing: 5) {
            ConnectionMark(signal: status.state == "on" ? .online : .offline, size: 8)
            Text(verbatim: [line.title, line.detail].compactMap { $0 }.joined(separator: " · ")).lineLimit(2)
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
      }
      if let retry = line.retry {
        Button {
          change {
            switch retry {
            case .relay: try await host.client.retryRelay()
            case .direct: try await host.client.retryDirect()
            }
          }
        } label: {
          Label("Retry", icon: .refresh)
        }
      }
      Button {
        renaming = true
      } label: {
        ChevronRow {
          Text("This computer’s name").foregroundStyle(Palette.ink)
          Spacer()
          Text(verbatim: status.hostName).foregroundStyle(Palette.ink2).lineLimit(1)
        }
      }
    } footer: {
      FormFootnoteMark {
        if alwaysOn {
          Text(
            "\(host.displayName) runs as a daemon, which is always reachable. Security settings below are changed on \(host.displayName) itself."
          )
        } else {
          Text("Security settings below are changed on \(host.displayName) itself.")
        }
      }
    }

    Section {
      ForEach(status.devices) { device in
        NavigationLink(value: AppRoute.manage(host.id, .device(device.id))) {
          deviceRow(device, status)
        }
      }
      if status.devices.isEmpty {
        Text("No devices yet.").foregroundStyle(Palette.ink3)
      }
    } header: {
      CountedHeader(title: Text("Devices"), count: status.devices.count)
    } footer: {
      FormFootnoteMark {
        if status.service {
          Text(
            "Add or manage devices on \(host.displayName) with kettu pair. A device that doesn’t connect for 90 days is removed."
          )
        } else {
          Text(
            "Add or manage devices on \(host.displayName) in Settings › Remote access or with kettu pair. A device that doesn’t connect for 90 days is removed."
          )
        }
      }
    }

    Section {
      LabeledContent {
        Text(settings.remote.terminal ? "On" : "Off")
          .foregroundStyle(settings.remote.terminal ? Palette.warning : Palette.ink3)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Allow terminal")
          Text("Devices can run any command on \(host.displayName) as you.")
            .font(Typography.facts)
            .foregroundStyle(settings.remote.terminal ? Palette.warning : Palette.ink3)
        }
      }
      if let discoverable = settings.remote.discoverable {
        // Only the Kettu relay tells devices of the account about this computer.
        let noOfficial =
          admin.details?.dualRelay == true
          ? !settings.remote.kettuRelayEnabled : (choosesRelay && settings.remote.choice == .own)
        let isDiscoverable = discoverable && !noOfficial
        LabeledContent {
          statusBadge(on: isDiscoverable)
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text("Let devices on your account find this computer")
            Group {
              if noOfficial {
                Text("Only with the Kettu relay.")
              } else {
                Text("They can ask to connect. Approve each one on \(host.displayName) or on a paired phone.")
              }
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }
      }
    } header: {
      Text("Permissions")
    } footer: {
      FormFootnoteMark {
        Text("Change these permissions on \(host.displayName).")
      }
    }

    if admin.details?.dualRelay == true {
      dualRelaySections(settings, status)
    } else if choosesRelay {
      relayChoices(settings, status)
    } else {
      kettuRelayOnly(settings, status)
    }

    // Held on while devices have no relay to use, since they are then the only way in.
    let free: Bool =
      if admin.details?.dualRelay == true {
        settings.remote.kettuRelayEnabled || settings.remote.isOwnRelayEnabled
      } else if case .on = status.relay {
        true
      } else {
        false
      }
    Section {
      LabeledContent {
        if free {
          statusBadge(on: settings.remote.direct.enabled)
        } else {
          Text("Always on").foregroundStyle(Palette.ink2)
        }
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Direct connections")
          Text("Devices on your network or VPN connect without the relay.").font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
      LabeledContent {
        statusBadge(on: settings.remote.direct.webEnabled)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Local web client")
          Text("Serve the web client on the direct port.").font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      }
      LabeledContent {
        Text(verbatim: settings.remote.direct.port.map(String.init) ?? "—")
          .font(Typography.mono(14))
          .foregroundStyle(Palette.ink2)
      } label: {
        Text("Port")
      }
      NavigationLink {
        AddressesPage(host: host, own: settings.remote.direct.addresses)
      } label: {
        LabeledContent {
          Text(
            found(status, own: settings.remote.direct.addresses).count + settings.remote.direct.addresses.count,
            format: .number)
        } label: {
          Text("Addresses devices try")
        }
      }
    } header: {
      Text("Direct connections")
    } footer: {
      FormFootnoteMark {
        if free {
          Text(
            "Plain TCP, so a tunnel that only forwards HTTPS can't carry them. Change direct connection settings on \(host.displayName)."
          )
        } else {
          Text(
            "Always on while devices have no relay to use. Plain TCP, so a tunnel that only forwards HTTPS can't carry them. Change direct connection settings on \(host.displayName)."
          )
        }
      }
    }

    if admin.details?.remoteReset != false {
      Section {
        Text("To reset remote access and replace keys, open Settings › Remote access on \(host.displayName).")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
      } header: {
        Text("Host-only settings")
      }
    }
  }

  private func statusBadge(on: Bool) -> some View {
    Text(on ? "On" : "Off").foregroundStyle(on ? Palette.ink2 : Palette.ink3)
  }

  /// The device's tile, its name with This iPhone, how it is connected, and what it is.
  private func deviceRow(_ device: PairedDevice, _ status: RemoteAccessStatus) -> some View {
    let me = device.id == app.deviceId
    let online = status.online.contains(device.id)
    return HStack(alignment: .top, spacing: 12) {
      MarkTile(size: .small, white: true) { DeviceIcon(device: device, size: 16) }.padding(.top, 2)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(verbatim: device.name).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
          if me { KindTag(Text("This \(model)")) }
          if status.isOtherAccount(device) { KindTag(Text("Another account")) }
        }
        HStack(spacing: 6) {
          ConnectionMark(signal: online ? .online : .offline, size: 8)
          Text(verbatim: connectedLine(device, online: online, me: me, otherAccount: status.isOtherAccount(device)))
            .lineLimit(1)
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink2)
        Text(verbatim: aboutLine(device)).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      }
    }
    .accessibilityElement(children: .combine)
  }

  /// "Online · direct, local network", "Connected yesterday at 18:20", or that a device of another
  /// account cannot connect.
  private func connectedLine(_ device: PairedDevice, online: Bool, me: Bool, otherAccount: Bool) -> String {
    if otherAccount { return String(localized: "Can't connect while signed in to another account") }
    if online {
      guard me else { return String(localized: "Online") }
      let main = app.account.services.relay
      switch host.reach {
      case .direct?: return String(localized: "Online · direct, LAN")
      case .relay(let origin, let region)? where RelayUse.isOwnReach(origin: origin, region: region, main: main):
        return String(localized: "Online · Own relay · \(OwnRelay.name(origin))")
      case .relay(let origin, _)?:
        let regionName = app.account.regionStatus.name(origin, main: main)
        return String(localized: "Online · Official relay · \(regionName)")
      default: return String(localized: "Online")
      }
    }
    guard let at = device.lastConnectedAt else { return String(localized: "Never connected") }
    return String(localized: "Connected \(ActivityTime.text(at))")
  }

  /// "iOS app · joined Nov 8".
  private func aboutLine(_ device: PairedDevice) -> String {
    let app: String =
      switch device.kind {
      case "ios": String(localized: "iOS app")
      case "android": String(localized: "Android app")
      case "harmonyos": String(localized: "HarmonyOS app")
      case "web": String(localized: "Web client")
      case "desktop": String(localized: "Desktop app")
      default: device.kind.isEmpty ? String(localized: "Desktop app") : device.kind
      }
    let joined = Date(timeIntervalSince1970: device.addedAt / 1000).formatted(.dateTime.month(.abbreviated).day())
    return [app, device.systemLine, String(localized: "joined \(joined)")].compactMap { $0 }.joined(separator: " · ")
  }

  private func relayNote(_ status: RemoteAccessStatus) -> Text {
    if case .signedOut = status.relay { return Text("\(host.displayName) is signed out of Kettu") }
    return Text("Your devices reach \(host.displayName) from anywhere")
  }

  // MARK: Changes

  private func change(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }

  /// Triggers a host-side probe across official relay regions when supported by the host.
  private func measureHostRelays() {
    guard !measuringRelays else { return }
    measuringRelays = true
    Task {
      defer { measuringRelays = false }
      do {
        try await host.client.measureRelays()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private var model: String { UIDevice.current.model }

  // MARK: Relay

  /// The Kettu relay as a read-only row, on a host from before the owner's own relay.
  @ViewBuilder private func kettuRelayOnly(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    Section {
      LabeledContent {
        statusBadge(on: settings.remote.relay)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Use the Kettu relay")
          relayNote(status).font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      }
      regionRows(status)
    } header: {
      regionsHeader(showMeasure: settings.remote.relay && admin.details?.relayMeasure != false)
    } footer: {
      FormFootnoteMark {
        if case .on(let relays) = status.relay, !relays.isEmpty, status.ownRelay == nil {
          Text(
            "Automatically connects to the main relay, the fastest regions for \(host.displayName), and regions preferred by your paired devices. Change relay settings on \(host.displayName)."
          )
        } else {
          Text("Change relay settings on \(host.displayName).")
        }
      }
    }
  }

  /// Read-only status for the official Kettu relay and the owner's own relay.
  @ViewBuilder private func dualRelaySections(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let officialOn = settings.remote.kettuRelayEnabled
    let ownOn = settings.remote.isOwnRelayEnabled
    let keptOwn = settings.remote.ownRelay
    let disableWarning = RelayDisableWarning.evaluate(
      target: .official, officialEnabled: officialOn, ownEnabled: ownOn, status: status, excluding: app.deviceId)

    Section {
      LabeledContent {
        statusBadge(on: officialOn)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Official Kettu relay")
          Group {
            if officialOn, case .signedOut = status.relay {
              Text("\(host.displayName) is signed out of Kettu")
            } else {
              Text("Automatically joins the main relay and fastest regions.")
            }
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
      }

      LabeledContent {
        statusBadge(on: ownOn)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Your own relay")
          Group {
            if let keptOwn {
              Text(verbatim: OwnRelay.name(keptOwn.url))
            } else {
              Text("Not configured")
            }
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
      }
    } header: {
      Text("Relays")
    } footer: {
      FormFootnoteMark {
        if officialOn && ownOn {
          Text(
            "Both relays run at once; pairing codes carry both routes. Change relay switches on \(host.displayName)."
          )
        } else if !officialOn && !ownOn {
          Text("Local network, a VPN or SSH only. Change relay settings on \(host.displayName).")
        } else {
          Text("Change relay settings on \(host.displayName).")
        }
      }
    }

    if let disableWarning {
      let count = disableWarning.offlineDevices.count
      let names = disableWarning.offlineDevices.prefix(3).map(\.name).formatted(.list(type: .and))
      Section {
        Banner(tone: .warn, icon: .alert) {
          Text(
            "^[\(count) paired device](inflect: true) (\(names)) is currently offline. Before turning off either relay on \(host.displayName), let offline devices reconnect to sync both routes or update their pairing link."
          )
        }
        .formBareRow()
      }
    }

    if officialOn, case .on(let relays) = status.relay, !relays.isEmpty {
      Section {
        ForEach(relays) { relay in RegionRow(relay: relay) }
      } header: {
        regionsHeader(showMeasure: admin.details?.relayMeasure != false)
      } footer: {
        FormFootnoteMark {
          Text(
            "Automatically connects to the main relay, the fastest regions for \(host.displayName), and regions preferred by your paired devices."
          )
        }
      }
    }

    if ownOn, let own = status.ownRelay {
      Section {
        OwnRelayRow(report: own, link: own.connection ?? status.relay.flatMap(Self.ownLink))
        LabeledContent {
          Text(verbatim: "krk_••••\(own.keyEnd ?? "")")
            .font(Typography.mono(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        } label: {
          Text("Access key")
        }
      } header: {
        Text("Your own relay")
      } footer: {
        FormFootnoteMark {
          Text("Manage your own relay and access key on \(host.displayName).")
        }
      }
    }
  }

  /// Read-only summary of the single relay choice on legacy hosts before dual-relay support.
  @ViewBuilder private func relayChoices(_ settings: HostSettings, _ status: RemoteAccessStatus) -> some View {
    let chosen = settings.remote.choice
    Section {
      LabeledContent {
        relayChoiceLabel(chosen).foregroundStyle(chosen == .off ? Palette.ink3 : Palette.ink2)
      } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text("Relay")
          relayChoiceNote(chosen).font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      }
    } header: {
      Text("Relay")
    } footer: {
      FormFootnoteMark {
        if chosen == .kettu, case .signedOut = status.relay {
          Text("\(host.displayName) is signed out of Kettu. Change relay settings on \(host.displayName).")
        } else {
          Text("Change relay settings on \(host.displayName).")
        }
      }
    }
    switch chosen {
    case .kettu:
      if case .on(let relays) = status.relay, !relays.isEmpty {
        Section {
          regionRows(status)
        } header: {
          regionsHeader(showMeasure: admin.details?.relayMeasure != false)
        } footer: {
          regionsNote(status)
        }
      }
    case .own:
      if let own = status.ownRelay {
        Section {
          OwnRelayRow(report: own, link: status.relay.flatMap(Self.ownLink))
          LabeledContent {
            Text(verbatim: "krk_••••\(own.keyEnd ?? "")")
              .font(Typography.mono(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          } label: {
            Text("Access key")
          }
        } header: {
          Text("Your own relay")
        } footer: {
          FormFootnoteMark {
            Text("Manage your own relay and access key on \(host.displayName).")
          }
        }
      }
    case .off:
      EmptyView()
    }
  }

  private func relayChoiceLabel(_ choice: HostSettings.RelayChoice) -> Text {
    switch choice {
    case .kettu: Text("Kettu relay")
    case .own: Text("Your own relay")
    case .off: Text("No relay")
    }
  }

  private func relayChoiceNote(_ choice: HostSettings.RelayChoice) -> Text {
    switch choice {
    case .kettu: Text("Run by Kettu, with your Kettu account.")
    case .own: Text("One you run on your own server. No account needed.")
    case .off: Text("Same network, a VPN or SSH only.")
    }
  }

  @ViewBuilder private func regionsHeader(showMeasure: Bool) -> some View {
    HStack {
      Text("Automatic regions")
      Spacer(minLength: 8)
      if showMeasure {
        Button {
          measureHostRelays()
        } label: {
          HStack(spacing: 5) {
            if measuringRelays {
              DotMatrix(phase: .fetch, size: 12, tint: Palette.primaryInk)
              Text("Testing…")
            } else {
              Image(icon: .refresh).font(Typography.icon(13))
              Text("Test")
            }
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .disabled(measuringRelays)
      }
    }
  }

  @ViewBuilder private func regionRows(_ status: RemoteAccessStatus) -> some View {
    if case .on(let relays) = status.relay, status.ownRelay == nil {
      ForEach(relays) { relay in RegionRow(relay: relay) }
    }
  }

  @ViewBuilder private func regionsNote(_ status: RemoteAccessStatus) -> some View {
    FormFootnoteMark {
      if case .on(let relays) = status.relay, !relays.isEmpty, status.ownRelay == nil {
        Text(
          "Automatically connects to the main relay, the fastest regions for \(host.displayName), and regions preferred by your paired devices."
        )
      }
    }
  }

  /// The owner's relay's one connection, as the host reports it.
  private static func ownLink(_ report: RelayReport) -> RelayLink? {
    if case .on(let relays) = report { return relays.first?.connection }
    return nil
  }
}

/// The addresses the host found itself, after the owner's own, which devices are told first.
private func found(_ status: RemoteAccessStatus, own: [DirectAddress]) -> [DirectAddress] {
  guard case .listening(_, let addresses) = status.direct else { return [] }
  return addresses.filter { !own.contains($0) }
}

/// One official relay region the host automatically connects to, showing only its localized
/// display name, live connection state, and host-measured round-trip latency.
private struct RegionRow: View {
  let relay: KettuKit.RelayRegionStatus
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let (state, color) = look
      let title = app.account.regionStatus.name(for: relay, main: app.account.services.relay)
      HStack(spacing: 10) {
        Circle().fill(color).frame(width: 7, height: 7).frame(width: 20)
        Text(verbatim: title).lineLimit(1)
        Spacer(minLength: 8)
        if let rtt = relay.rtt, relay.connection.state == "connected" {
          Pill(Text(verbatim: "\(rtt) ms"), tone: rtt < 80 ? .ok : .neutral)
        }
        state
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(color == Palette.ok ? AnyShapeStyle(Palette.ink3) : AnyShapeStyle(color))
      }
      .accessibilityElement(children: .combine)
    }
  }

  private var look: (Text, Color) {
    switch relay.connection.state {
    case "connected": (Text("Connected"), Palette.ok)
    case "connecting": (Text("Connecting"), TaskInk.amberText)
    case "conflict": (Text("Identity in use"), TaskInk.amberText)
    default:
      switch relay.connection.error {
      case "unauthorized", "forbidden": (Text("Refused"), Palette.dangerStrong)
      case "too_many": (Text("Too many connections"), TaskInk.amberText)
      default: (Text("Cannot reach"), Palette.dangerStrong)
      }
    }
  }
}

/// Remote access's state in one line: on the relay, listening directly, or why not, with Retry.
private struct StatusLine {
  enum Retry { case relay, direct }

  var title: String
  var detail: String?
  var retry: Retry?

  init(status: RemoteAccessStatus, regionName: (KettuKit.RelayRegionStatus) -> String) {
    let online = status.online.count
    let devices = Inflected.text("^[\(online) device](inflect: true) online")
    switch status.state {
    case "off":
      self.init(title: String(localized: "Off"))
      return
    case "starting":
      self.init(title: String(localized: "Starting…"))
      return
    case "failed":
      self.init(
        title: String(localized: "Can't start"), detail: String(localized: "The system can't read its key."))
      return
    default: break
    }
    let ownConn = status.ownRelay?.connection ?? (status.relay?.summary != "off" ? nil : nil)
    if let own = status.ownRelay {
      let name = OwnRelay.name(own.url)
      let officialOn: Bool = if case .on = status.relay { true } else { false }
      let ownState = own.connection?.state ?? (!officialOn ? status.relay?.summary : nil)
      if !officialOn || status.relay == nil || status.relay == .off || status.relay == .signedOut {
        switch ownState {
        case "connected":
          self.init(
            title: String(localized: "On"),
            detail: [devices, String(localized: "Own relay · \(name)")].joined(separator: " · "))
        case "failed", "refused", "retrying", "conflict":
          self.init(title: String(localized: "Can't reach \(name)"), detail: devices, retry: .relay)
        default:
          self.init(title: String(localized: "Connecting to \(name)…"), detail: devices)
        }
        return
      }
      var targets: [String] = []
      if case .on(let relays) = status.relay {
        targets.append(contentsOf: relays.filter { $0.connection.state == "connected" }.map(regionName))
      }
      if ownConn?.state == "connected" { targets.append(name) }
      if !targets.isEmpty {
        self.init(
          title: String(localized: "Connected to the relay"),
          detail: ([devices] + targets).joined(separator: " · "))
        return
      }
      if status.relay?.summary == "conflict" {
        self.init(
          title: String(localized: "Can't reach the relay"),
          detail: String(localized: "Another copy of Kettu signs in as this computer."), retry: .relay)
        return
      }
      if status.relay?.summary == "connecting" || ownConn?.state == "connecting" {
        self.init(title: String(localized: "Connecting to the relay…"), detail: devices)
        return
      }
      self.init(title: String(localized: "Can't reach the relay"), detail: devices, retry: .relay)
      return
    }
    switch status.relay?.summary {
    case "connected":
      var regions: [String] = []
      if case .on(let relays) = status.relay {
        regions = relays.filter { $0.connection.state == "connected" }.map(regionName)
      }
      self.init(
        title: String(localized: "Connected to the relay"), detail: ([devices] + regions).joined(separator: " · "))
    case "connecting":
      self.init(title: String(localized: "Connecting to the relay…"), detail: devices)
    case "failed", "conflict":
      self.init(
        title: String(localized: "Can't reach the relay"),
        detail: status.relay?.summary == "conflict"
          ? String(localized: "Another copy of Kettu signs in as this computer.") : devices, retry: .relay)
    default:
      switch status.direct {
      case .listening(let port, _):
        self.init(title: String(localized: "Listening on port \(String(port))"), detail: devices)
      case .failed(let port, let reason):
        let why =
          reason == "port_in_use"
          ? String(localized: "Port \(String(port)) is in use.")
          : String(localized: "Port \(String(port)) can't be opened.")
        self.init(
          title: String(localized: "Can't listen for devices"), detail: why, retry: .direct)
      case .off:
        self.init(title: String(localized: "On"), detail: devices)
      }
    }
  }

  init(title: String, detail: String? = nil, retry: Retry? = nil) {
    self.title = title
    self.detail = detail
    self.retry = retry
  }
}

extension PairedDevice {
  /// Its model and its system, as "iPhone 17 Pro · iOS 26.1".
  var platformLine: String {
    [model.isEmpty ? nil : model, systemLine].compactMap { $0 }.joined(separator: " · ")
  }

  /// Its system alone, as "iOS 26.1"; nil when it named none.
  var systemLine: String? {
    let system = DevicePlatform.name(platform)
    return system.isEmpty ? nil : system
  }
}

/// A device's shape, or its system's logo for a computer or a browser.
struct DeviceIcon: View {
  let device: PairedDevice
  var size: CGFloat = 18

  var body: some View {
    if device.kind == "ios" || device.kind == "android" || device.kind == "harmonyos" {
      icon(isTablet ? .tablet : .phone)
    } else if let system {
      HostIcon(HostInfo(id: device.id, name: device.name, kind: .desktop, system: system.name), size: size)
    } else {
      icon(device.kind == "web" ? .globe : .laptop)
    }
  }

  private func icon(_ icon: ImageResource) -> some View {
    Image(icon: icon).font(Typography.icon(size))
  }

  private var isTablet: Bool {
    if DevicePlatform.name(device.platform).lowercased().hasPrefix("ipados") { return true }
    return device.model.localizedCaseInsensitiveContains("ipad")
      || device.model.localizedCaseInsensitiveContains("tablet")
      || device.model.localizedCaseInsensitiveContains("matepad")
  }

  private var system: HostSystem? {
    HostSystem(device.platform) ?? HostSystem(device.model)
  }
}

// MARK: One device

/// A device's page: its name, platform and dates, what it did on the host lately, and removing
/// this device itself; removing other devices is restricted to the host computer.
struct DevicePage: View {
  let host: HostModel
  let deviceId: String
  @Environment(\.appModel) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var activity: [DeviceActivity]?
  @State private var renaming = false
  @State private var confirm: Confirmation?
  @State private var failure: String?

  private var device: PairedDevice? { host.admin.remote?.devices.first { $0.id == deviceId } }
  private var isThis: Bool { deviceId == app.deviceId }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let device {
          page(device)
        } else {
          KettuContentUnavailableView("This device was removed", image: .close)
        }
      }
      .formPage(Text(verbatim: device?.name ?? ""))
      .confirmation($confirm)
      .failureAlert($failure)
      .sheet(isPresented: $renaming) {
        WithPerceptionTracking {
          NavigationStack {
            NameEditPage(
              title: String(localized: "Name"), initial: device?.name ?? "",
              note: String(localized: "\(host.displayName) and every device of yours show this name.")
            ) { name in
              try await host.client.renameDevice(deviceId, name: name)
            }
          }
        }
      }
      .task(id: deviceId) { activity = try? await host.client.deviceActivity(deviceId) }
    }
  }

  private func page(_ device: PairedDevice) -> some View {
    let online = host.admin.remote?.online.contains(device.id) == true
    return Form {
      Section {
        HStack(spacing: 14) {
          Bubble(size: 56) { DeviceIcon(device: device, size: 26) }
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: device.name).font(.title3.weight(.semibold))
            HStack(spacing: 6) {
              ConnectionMark(signal: online ? .online : .offline, size: 8)
              Text(online ? onlineLine : lastSeen(device))
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        Button {
          renaming = true
        } label: {
          LabeledContent {
            HStack(spacing: 6) {
              Text(verbatim: device.name).lineLimit(1)
              Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
            }
          } label: {
            Label("Name", icon: .edit)
          }
        }
        .foregroundStyle(.primary)
        fact("Platform", .info, device.platformLine)
        fact(
          "Added", .calendar,
          Date(timeIntervalSince1970: device.addedAt / 1000).formatted(date: .abbreviated, time: .omitted))
        if let last = device.lastConnectedAt { fact("Last connected", .clock, ActivityTime.text(last)) }
      } header: {
        ComputerHeader(info: host.info, name: host.displayName)
      }
      Section {
        if let activity {
          if activity.isEmpty {
            Text("Nothing in the last 30 days.").font(Typography.facts).foregroundStyle(Palette.ink3)
          }
          ForEach(Array(activity.prefix(4).enumerated()), id: \.offset) { _, event in
            ActivityRow(event: event, host: host)
          }
          if activity.count > 4 {
            NavigationLink(value: AppRoute.manage(host.id, .activity(deviceId))) {
              Text("Last 30 days · ^[\(activity.count) event](inflect: true)")
            }
          }
        } else {
          DotMatrix(phase: .think, size: 15, tint: Palette.ink3).frame(maxWidth: .infinity)
        }
      } header: {
        Text("Activity")
      }
      if isThis {
        Section {
          DestructiveRow(title: Text("Remove this \(UIDevice.current.model)")) {
            askRemoveSelf(device)
          }
        } footer: {
          FormFootnoteMark {
            Text("This \(UIDevice.current.model) is cut off at once and has to pair again.")
          }
        }
      } else {
        Section {
          Text("To remove \(device.name), open Settings › Remote access on \(host.displayName).")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
    }
  }

  private var onlineLine: String {
    guard isThis else { return String(localized: "Online") }
    let main = app.account.services.relay
    switch host.reach {
    case .relay(let origin, let region) where RelayUse.isOwnReach(origin: origin, region: region, main: main):
      return String(localized: "Online · Own relay")
    case .relay(let origin, _):
      return String(localized: "Online · Official relay · \(app.account.regionStatus.name(origin, main: main))")
    case .direct: return String(localized: "Online · Direct")
    default: return String(localized: "Online")
    }
  }

  private func lastSeen(_ device: PairedDevice) -> String {
    guard let last = device.lastConnectedAt else { return String(localized: "Never connected") }
    return String(localized: "Last connected \(ActivityTime.text(last))")
  }

  private func fact(_ title: LocalizedStringKey, _ icon: ImageResource, _ value: String) -> some View {
    LabeledContent {
      Text(verbatim: value).lineLimit(1)
    } label: {
      Label(title, icon: icon)
    }
  }

  private func askRemoveSelf(_ device: PairedDevice) {
    confirm = Confirmation(
      title: String(localized: "Remove this \(UIDevice.current.model)?"),
      message: String(
        localized:
          "This \(UIDevice.current.model) is cut off from \(host.displayName) at once. To use it here again, pair again."
      ),
      action: String(localized: "Remove")
    ) { removeSelf(device) }
  }

  private func removeSelf(_ device: PairedDevice) {
    Task {
      do {
        try await host.client.removeDevice(device.id)
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A moment in a device's history: "9:14" today, "Sun" this week, else "Nov 2".
enum ActivityTime {
  static func text(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
    if now.timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// One thing a device did: what, by session title or project, and when; never content.
private struct ActivityRow: View {
  let event: DeviceActivity
  let host: HostModel

  var body: some View {
    WithPerceptionTracking {
      LabeledContent {
        Text(verbatim: ActivityTime.text(event.at))
      } label: {
        Label {
          Text(verbatim: text).lineLimit(1)
        } icon: {
          Image(icon: icon)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }

  private var title: String { event.title ?? String(localized: "New session") }
  private var project: String { event.projectPath.map(host.projectName) ?? "" }

  private var icon: ImageResource {
    switch event.kind {
    case "paired": .link
    case "connected": .plug
    case "renamed": .rename
    case "removed", "session-deleted": .trash
    case "session-created": .newSession
    case "session-archived": .archive
    default: .terminal
    }
  }

  private var text: String {
    switch event.kind {
    case "paired": String(localized: "Paired")
    case "connected": String(localized: "Connected")
    case "renamed": String(localized: "Renamed to \(event.to ?? "")")
    case "removed": String(localized: "Removed")
    case "session-created": String(localized: "Started \(title)")
    case "session-archived": String(localized: "Archived \(title)")
    case "session-deleted": String(localized: "Deleted \(title)")
    case "terminal-opened": String(localized: "Opened a terminal in \(project)")
    case "terminal-closed": String(localized: "Closed a terminal in \(project)")
    default: event.kind
    }
  }
}

/// Everything a device did in the last 30 days, newest first.
struct DeviceActivityPage: View {
  let host: HostModel
  let deviceId: String
  @State private var activity: [DeviceActivity]?

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          if let activity {
            ForEach(Array(activity.enumerated()), id: \.offset) { _, event in
              ActivityRow(event: event, host: host)
            }
          } else {
            DotMatrix(phase: .think, size: 15, tint: Palette.ink3).frame(maxWidth: .infinity)
          }
        } header: {
          ComputerHeader(info: host.info, name: host.displayName)
        } footer: {
          FormFootnoteMark {
            Text("Kept for 30 days: connections, terminals, and sessions by their titles, never what was said or run.")
          }
        }
      }
      .formPage(Text("Activity"))
      .task { activity = try? await host.client.deviceActivity(deviceId) }
    }
  }
}

// MARK: Adding a device

/// Host-only guidance shown if this route is reached; pairing codes can only be opened on the
/// host computer itself.
struct AddDevicePage: View {
  let host: HostModel

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          VStack(spacing: 10) {
            Image(icon: .computer).font(Typography.icon(32)).foregroundStyle(Palette.ink2)
            Text("Add devices on \(host.displayName)")
              .font(.subheadline.weight(.semibold))
              .multilineTextAlignment(.center)
            Text(
              "Open Settings › Remote access on \(host.displayName), or run kettu pair on it, to generate a pairing code."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.vertical, 16)
          .frame(maxWidth: .infinity)
        } header: {
          ComputerHeader(info: host.info, name: host.displayName)
        }
      }
      .formPage(Text("Add a device"))
    }
  }
}

/// A QR code drawn sharp at any size, always dark on white so scanners read it in dark mode too.
struct QRCodeImage: View {
  let text: String

  /// Reuse a single CIContext and cached UIImage per text to avoid re-creating the rendering pipeline.
  private static let context = CIContext()
  private static var cache: [String: UIImage] = [:]

  var body: some View {
    if let image = Self.image(text) {
      Image(uiImage: image).interpolation(.none).resizable().scaledToFit().accessibilityLabel("Pairing code")
    }
  }

  private static func image(_ text: String) -> UIImage? {
    if let cached = cache[text] { return cached }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage,
      let cgImage = context.createCGImage(output, from: output.extent)
    else { return nil }
    let image = UIImage(cgImage: cgImage)
    if cache.count > 16 { cache.removeAll(keepingCapacity: true) }
    cache[text] = image
    return image
  }
}

// MARK: Direct connections

/// Read-only list of direct addresses reported by the host and custom addresses configured on it.
private struct AddressesPage: View {
  let host: HostModel
  let own: [DirectAddress]

  var body: some View {
    WithPerceptionTracking {
      let status = host.admin.remote
      Form {
        Section {
          if let status, case .listening = status.direct {
            let list = found(status, own: own)
            if list.isEmpty {
              Text("No private or VPN address found yet.").foregroundStyle(.secondary)
            }
            ForEach(list, id: \.self) { address in
              Text(verbatim: "\(address.host):\(address.port)").font(Typography.mono(14.5, relativeTo: .body))
                .textSelection(.enabled)
            }
          } else {
            Text("Shown once the port is listening.").foregroundStyle(.secondary)
          }
        } header: {
          Text("Found on \(host.displayName)")
        } footer: {
          FormFootnoteMark {
            Text("Private and VPN addresses found on \(host.displayName).")
          }
        }

        Section {
          if own.isEmpty {
            Text("None configured.").foregroundStyle(.secondary)
          }
          ForEach(own, id: \.self) { address in
            Text(verbatim: "\(address.host):\(address.port)").font(Typography.mono(14.5, relativeTo: .body))
              .textSelection(.enabled)
          }
        } header: {
          Text("Your own addresses")
        } footer: {
          FormFootnoteMark {
            Text("Such as a public address that frp forwards here. Edit custom addresses on \(host.displayName).")
          }
        }
      }
      .formPage(Text("Addresses devices try"))
    }
  }
}

import KettuKit
import SwiftUI

// The device parts of the terminals and devices page: a device's stage, opening one when the
// session holds none, and its hardware keys.

/// A device the session holds: what it still needs, then its live screen in its outline once it
/// runs, or how it is starting and why it is off.
struct DeviceStage: View {
  let host: HostModel
  let model: MobileDevicesModel
  let device: MobileDevice
  let sessionId: String
  @Binding var keyboard: Bool

  var body: some View {
    WithPerceptionTracking {
      VStack(spacing: 0) {
        checklist
        stage
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.vertical, 8)
      }
    }
  }

  @ViewBuilder private var stage: some View {
    if device.state == .booted || device.state == .connected {
      if let stream = model.stream, stream.deviceId == device.id {
        DeviceScreenView(
          stream: stream, device: device, pictureSize: stream.pictureSize, seed: stream.decoded ? nil : stream.seed,
          orientation: stream.orientation, chrome: stream.chrome, chromeRead: stream.chromeRead, keyboard: $keyboard
        )
        // A stream draws into its own view, so another tab or a reopened device gets a new one.
        .id(ObjectIdentifier(stream))
        .overlay { streamStatus(stream) }
      } else {
        ProgressView()
      }
    } else {
      VStack(spacing: 14) {
        switch device.state {
        case .booting:
          ProgressView()
          Text("Starting \(device.name)…").font(.headline).foregroundStyle(Palette.ink)
        case .unavailable:
          Text("This device isn't connected.").font(.headline).foregroundStyle(Palette.ink)
        default:
          Text("This device is shut down.").font(.headline).foregroundStyle(Palette.ink)
          Button("Start device") { Task { await model.open(device.id, in: sessionId) } }
            .buttonStyle(.secondary(pill: true))
        }
      }
      .multilineTextAlignment(.center)
      .padding(32)
    }
  }

  /// The stream's state over the screen, or the connection's while the host is away: in the
  /// picture's place before there is any, else at its foot.
  @ViewBuilder private func streamStatus(_ stream: DeviceStream) -> some View {
    let away = !model.connection.isConnected
    let text: String? =
      if away {
        host.statusLabel
      } else {
        switch stream.phase {
        case .starting: stream.decoded ? nil : String(localized: "Waiting for the screen…")
        case .live: nil
        case .stopped: String(localized: "The stream stopped.")
        case .failed(let error): error ?? String(localized: "The screen can't be shown.")
        }
      }
    let ended = !away && stream.phase.ended
    if let text {
      let label = VStack(spacing: 12) {
        if !ended { ProgressView().tint(.white) }
        Text(text).font(.subheadline).multilineTextAlignment(.center)
        if ended {
          Button("Try again") { stream.start() }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
      }
      .foregroundStyle(.white.opacity(0.9))
      .padding(.horizontal, 18)
      .padding(.vertical, 12)
      if stream.decoded || stream.seed != nil {
        label
          .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
          .frame(maxHeight: .infinity, alignment: .bottom)
          .padding(.bottom, 32)
      } else {
        label.frame(maxWidth: 260)
      }
    }
  }

  /// What the device still needs, one step a line.
  @ViewBuilder private var checklist: some View {
    if !device.problems.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Text("Before this device can be used")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Palette.ink)
        ForEach(device.problems, id: \.self) { problem in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(icon: .circle).font(Typography.icon(11)).foregroundStyle(Palette.ink3)
            Text(problem.text).font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.vertical, 10)
      .background(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
  }

}

/// Opening a device while the session holds none: what the computer has, or why it has none.
struct DevicePicker: View {
  let host: HostModel
  let model: MobileDevicesModel
  let sessionId: String

  var body: some View {
    WithPerceptionTracking {
      if let opening = model.opening[sessionId] {
        VStack(spacing: 12) {
          ProgressView()
          Text("Starting \(model.devices.first { $0.id == opening }?.name ?? String(localized: "the device"))…")
            .font(.headline)
            .foregroundStyle(Palette.ink)
          Text("A simulator or emulator can take a minute to boot.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(32)
      } else if model.offered == false {
        PanelEmpty(
          icon: .phone, title: Text("Mobile devices aren't available"),
          detail: Text("This computer doesn't offer its mobile devices to this \(UIDevice.current.model)."))
      } else if !model.connection.isConnected && model.offered == nil {
        PanelEmpty(
          icon: .phone, title: Text("Waiting for \(host.displayName)"),
          detail: Text("Devices come back on their own once the computer is online."))
      } else if model.offered == nil {
        ProgressView()
      } else if let environment = model.environment, !environment.runsDevices {
        PanelEmpty(
          icon: .phone, title: Text("This computer can't run mobile devices"),
          detail: Text(environment.problems.map(\.text).joined(separator: " ")))
      } else {
        picker
      }
    }
  }

  /// With nothing open yet, what can be opened, as Add device lists it.
  @ViewBuilder private var picker: some View {
    let groups: [(title: String, devices: [MobileDevice])] = [
      ("iOS", model.available(to: sessionId, on: .ios)),
      ("Android", model.available(to: sessionId, on: .android)),
    ].filter { !$0.devices.isEmpty }
    if groups.isEmpty {
      PanelEmpty(
        icon: .phone, title: Text("No devices found"),
        detail: Text(
          "Install Xcode for iOS simulators, or the Android SDK for emulators, and connect a phone with a cable."))
    } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text("Open a device for this session. Simulators that are shut down start when you choose them.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.top, 4)
          ForEach(groups, id: \.title) { group in
            SectionTitle(text: Text(verbatim: group.title), count: group.devices.count) { EmptyView() }
            ForEach(group.devices) { device in
              Button {
                Task { await model.open(device.id, in: sessionId) }
              } label: {
                Row(title: Text(device.name), note: Text(device.detail)) {
                  Bubble {
                    Image(icon: .phone).font(Typography.icon(16)).foregroundStyle(Palette.ink2)
                  }
                }
              }
              .buttonStyle(PanelRowStyle())
            }
          }
        }
        .padding(.bottom, 24)
      }
    }
  }

}

/// The device's hardware keys in a sheet over the foot of the page, the device live above it.
struct DeviceKeysPanel: View {
  let device: MobileDevice
  let press: (MobileDeviceButton) -> Void

  var body: some View {
    let buttons = MobileDeviceButton.of(device.platform)
    let order: [MobileDeviceButton] = [.home, .lock, .rotate, .volumeDown, .volumeUp, .back, .recents]
    // One row while the keys fit it, as a simulator's six do; Android's seven take two.
    let columns = buttons.count > 6 ? 4 : max(buttons.count, 1)
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: columns), spacing: 14
    ) {
      ForEach(order.filter(buttons.contains), id: \.self) { button in
        Button {
          press(button)
        } label: {
          VStack(spacing: 6) {
            Tile(icon: button.icon, size: .large, white: true)
            Text(button.title)
              .font(Typography.scaled(11.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .multilineTextAlignment(.center)
              .lineLimit(2)
          }
          .frame(maxWidth: .infinity)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 8)
    .padding(.top, 26)
    .frame(maxHeight: .infinity, alignment: .top)
    .presentationDetents([.height(buttons.count > 6 ? 230 : 140)])
    .presentationDragIndicator(.visible)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(verbatim: "\(device.name) · \(device.kindName)"))
  }
}

/// The logo of a device's system, as the computers' marks are drawn.
struct PlatformMark: View {
  let platform: MobileDevice.Platform
  var size: CGFloat = 17

  // Apple and Android: Simple Icons, https://simpleicons.org (CC0).
  private static let apple = SVGPath.parse(
    "M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"
  )
  private static let android = SVGPath.parse(
    "M18.4395 5.5586c-.675 1.1664-1.352 2.3318-2.0274 3.498-.0366-.0155-.0742-.0286-.1113-.043-1.8249-.6957-3.484-.8-4.42-.787-1.8551.0185-3.3544.4643-4.2597.8203-.084-.1494-1.7526-3.021-2.0215-3.4864a1.1451 1.1451 0 0 0-.1406-.1914c-.3312-.364-.9054-.4859-1.379-.203-.475.282-.7136.9361-.3886 1.5019 1.9466 3.3696-.0966-.2158 1.9473 3.3593.0172.031-.4946.2642-1.3926 1.0177C2.8987 12.176.452 14.772 0 18.9902h24c-.119-1.1108-.3686-2.099-.7461-3.0683-.7438-1.9118-1.8435-3.2928-2.7402-4.1836a12.1048 12.1048 0 0 0-2.1309-1.6875c.6594-1.122 1.312-2.2559 1.9649-3.3848.2077-.3615.1886-.7956-.0079-1.1191a1.1001 1.1001 0 0 0-.8515-.5332c-.5225-.0536-.9392.3128-1.0488.5449zm-.0391 8.461c.3944.5926.324 1.3306-.1563 1.6503-.4799.3197-1.188.0985-1.582-.4941-.3944-.5927-.324-1.3307.1563-1.6504.4727-.315 1.1812-.1086 1.582.4941zM7.207 13.5273c.4803.3197.5506 1.0577.1563 1.6504-.394.5926-1.1038.8138-1.584.4941-.48-.3197-.5503-1.0577-.1563-1.6504.4008-.6021 1.1087-.8106 1.584-.4941z"
  )

  var body: some View {
    VectorShape(
      path: platform == .android ? Self.android : Self.apple,
      viewBox: CGRect(x: -2.4, y: -2.4, width: 28.8, height: 28.8)
    )
    .fill(style: FillStyle(eoFill: true))
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

extension MobileDevice {
  var icon: ImageResource { kind == .physical ? .phone : .devices }

  /// The kind in a word, after the name on its tab.
  var tabNote: String {
    kind == .physical ? String(localized: "Phone") : kindName
  }

  var kindName: String {
    switch kind {
    case .simulator: String(localized: "Simulator")
    case .emulator: String(localized: "Emulator")
    case .physical: String(localized: "Physical device")
    }
  }

  /// Its kind, system version and state, joined by middle dots.
  var detail: String {
    var parts = [kindName]
    if let osVersion { parts.append(osVersion) }
    if state == .shutdown { parts.append(String(localized: "Powered off")) }
    if state == .unavailable { parts.append(String(localized: "Not connected")) }
    if connection == .network { parts.append(String(localized: "Wi-Fi")) }
    return parts.joined(separator: " · ")
  }
}

extension MobileDeviceButton {
  var title: String {
    switch self {
    case .back: String(localized: "Back")
    case .home: String(localized: "Home")
    case .recents: String(localized: "Recent apps")
    case .lock: String(localized: "Lock")
    case .volumeDown: String(localized: "Volume down")
    case .volumeUp: String(localized: "Volume up")
    case .rotate: String(localized: "Rotate")
    }
  }

  var icon: ImageResource {
    switch self {
    case .back: .chevronLeft
    case .home: .home
    case .recents: .layers
    case .lock: .lock
    case .volumeDown: .volumeDown
    case .volumeUp: .volumeUp
    case .rotate: .screenRotate
    }
  }
}

extension MobileDeviceProblem {
  /// The step, said for the user.
  var text: String {
    switch self {
    case .xcodeMissing: String(localized: "Install Xcode from the App Store to use iOS simulators and iPhones.")
    case .appleSiliconRequired:
      String(localized: "Simulator video needs a Mac with Apple silicon; agents can still use the simulator.")
    case .androidSDKMissing:
      String(
        localized:
          "Install the Android SDK (Android Studio, or its command-line tools) for emulators and Android phones.")
    case .developerModeOff:
      String(localized: "Turn on Developer Mode on the device: Settings › Privacy & Security › Developer Mode.")
    case .notPaired: String(localized: "Unlock the device and tap Trust on the prompt about this computer.")
    case .ddiNotMounted:
      String(localized: "Kettu mounts the developer disk image when the device is unlocked; keep it unlocked.")
    case .usbRequired: String(localized: "Connect the device with a USB cable to see and control its screen.")
    case .ios27ForInput:
      String(localized: "Touch input from here needs iOS 27; before that, only agents can operate the device.")
    case .runnerUnsigned: String(localized: "Sign in to Xcode with your Apple ID so Kettu can sign the automation app.")
    case .runnerUntrusted:
      String(localized: "On the device, trust the developer in Settings › General › VPN & Device Management.")
    case .uiAutomationOff: String(localized: "On the device, turn on Settings › Developer › Enable UI Automation.")
    case .usbDebuggingUnauthorized: String(localized: "Unlock the phone and allow USB debugging for this computer.")
    case .offline: String(localized: "The phone is offline. Reconnect its cable.")
    }
  }
}

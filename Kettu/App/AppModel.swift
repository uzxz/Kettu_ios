import KettuKit
import Network
import SwiftUI
import UIKit
import os

/// A session on one of the hosts, as the list and the navigation name it.
struct SessionRef: Hashable, Codable {
  var hostId: String
  var sessionId: String
}

/// A workflow task on one of the hosts, as the navigation names it.
struct TaskRef: Hashable, Codable {
  var hostId: String
  var taskId: String
}

@Perceptible
final class AppModel {
  enum Phase { case welcome, main }

  private(set) var phase: Phase = .welcome
  /// Every host this device knows, those of another account than the one signed in now included.
  private(set) var allHosts: [HostModel] = []
  /// The hosts the app shows: those of the account signed in now and those of none. The others
  /// stay known and come back once that account is signed in again.
  var hosts: [HostModel] {
    let signedIn = account.account?.profile.id
    return allHosts.filter { !$0.belongsElsewhere(signedIn: signedIn) }
  }
  /// The hosts kept for another account, folded into one line of Computers.
  var otherAccountHosts: [HostModel] {
    let signedIn = account.account?.profile.id
    return allHosts.filter { $0.belongsElsewhere(signedIn: signedIn) }
  }
  /// The session open beside the list on iPad.
  var selection: SessionRef?
  /// The section in front: the iPhone's tab, the iPad sidebar's choice.
  var section: AppSection = .sessions
  /// The pages pushed on each stack: one for each tab on iPhone; the iPad's one detail column
  /// keeps its pages under `.sessions`.
  var paths: [AppSection: NavigationPath] = [:]
  /// The language chosen for Kettu, which the whole interface is drawn again in when it changes.
  var language = AppLanguage.stored(in: .standard, domain: Bundle.main.bundleIdentifier ?? "") {
    didSet { language.store(in: .standard) }
  }
  /// The computer the tabs' lists are filtered to; nil shows every computer.
  var hostFilter: String?
  /// The menu the computer pill opens over the tabs.
  let computerMenu = ComputerMenu()
  /// Which parents on Home are folded, as the user left them.
  let folds = HomeFolds()
  /// New session while it is open as the iPad's sheet; the iPhone pushes it as a page.
  var newSession: NewSessionTarget?
  /// The iPad's layout, where every page is pushed on the detail column.
  var regular = false
  /// The pairing page over the tabs, when it is open.
  var pairing: PairingStart?
  /// A pairing link another app opened Kettu with, until the welcome page or the tabs open it.
  var openedPairing: PairingStart?
  /// Face ID before Kettu shows, when the user turned it on.
  let lock = AppLock()
  /// The Kettu account, which reaches hosts through the relay while signed in.
  let account = AccountModel()
  /// What the Overview read of its sessions and tasks, kept while it is closed.
  let overview = OverviewReads()
  /// Starring Kettu on GitHub, and when to ask.
  let star = StarPrompt()
  /// Requests of the account to join one of these computers, which this iPhone answers too.
  let pairingRequests = PairingRequests()
  /// Coordinates one-click updates across all paired computers from this device.
  let fleetUpdates = FleetUpdateModel()
  /// The note at the bottom of the screen, such as an archive the user can still undo.
  var toast: Toast?
  /// Where something shared from another app went, for the navigation to open and then clear.
  var shared: SharedDestination?

  /// The explanation before the first direct connection, which comes before the system's own
  /// local network prompt.
  private(set) var needsLocalNetworkNote = false
  /// The name chosen in Settings for this device on the hosts it pairs with from now on; nil for
  /// the suggested one.
  var chosenDeviceName = UserDefaults.standard.string(forKey: "deviceName") {
    didSet { defaults.set(chosenDeviceName, forKey: "deviceName") }
  }
  /// Local, chosen in the onboarding: this device goes through none of Kettu's servers, so it
  /// signs in to no account and gives its hosts no push target. Signing in ends it.
  var localMode = UserDefaults.standard.bool(forKey: "localMode") {
    didSet {
      defaults.set(localMode, forKey: "localMode")
      NotificationsModel.shared.syncAll()
    }
  }

  @PerceptionIgnored private let defaults = UserDefaults.standard
  @PerceptionIgnored let knownHosts = KnownHostStore()
  @PerceptionIgnored private let deviceKeys = DeviceKeyStore.shared
  @PerceptionIgnored let deviceCache = DeviceCache()
  @PerceptionIgnored let draftStore = DraftStore()
  @PerceptionIgnored private let network = NWPathMonitor()
  /// The interfaces and gateways of the last network path, empty while there is none.
  @PerceptionIgnored private var lastNetwork: [String]?
  /// 当前是否仅处于蜂窝移动网络（无 Wi-Fi/有线且无 VPN），用于跳过局域网私有直连地址。
  @PerceptionIgnored private var cellularOnly = false
  /// Off until the scene first says the app is in front, so a launch in the background, as for a
  /// push or a notification's action, reaches no host of its own accord.
  @PerceptionIgnored private var foreground = false
  /// The time iOS gives the app after it leaves the foreground, held until it runs out or the app is back.
  @PerceptionIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
  /// Visible `SessionScreen` instances ordered by most recent appearance so Live Activities follow
  /// the session the user is viewing when moving to the background.
  @PerceptionIgnored private var sessionFocusStack: [(screen: UUID, ref: SessionRef)] = []

  /// The session currently on screen, if any.
  var focusedSession: SessionRef? { sessionFocusStack.last?.ref }

  /// Records that `screen` is showing `ref` in the window and refreshes the Live Activity immediately.
  func sessionFocused(_ screen: UUID, ref: SessionRef) {
    let before = focusedSession
    sessionFocusStack.removeAll { $0.screen == screen }
    sessionFocusStack.append((screen: screen, ref: ref))
    if focusedSession != before, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
  }

  /// Updates an already-visible `screen` when its session identity changes in place.
  func sessionRefChanged(_ screen: UUID, ref: SessionRef) {
    guard let index = sessionFocusStack.firstIndex(where: { $0.screen == screen }) else { return }
    let before = focusedSession
    sessionFocusStack[index].ref = ref
    if focusedSession != before, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
  }

  /// Removes `screen` from the visible focus stack when it leaves the window.
  func sessionUnfocused(_ screen: UUID) {
    let before = focusedSession
    sessionFocusStack.removeAll { $0.screen == screen }
    if focusedSession != before, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
  }

  /// What this device says it is in each hello.
  private var client: ClientInfo {
    ClientInfo(
      version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
      platform: UIDevice.current.canonicalPlatform)
  }

  init() {
    pairingRequests.app = self
    LegacyDefaults.remove(from: defaults)
    ShownLanguage.show(language.localization)
    if defaults.bool(forKey: "welcomeFinished") { phase = .main }
    startKnownHosts()
    followAccount()
    followNetwork()
    Task { await syncAppGroup() }
    NotificationsModel.shared.attach(self)
    CrashReports.shared.start()
    MetricReports.shared.start()
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.allHosts.forEach { $0.client.artifactCache.clearMemory() }
        ArtifactThumbnails.shared.trimMemory()
        self?.allHosts.forEach { $0.releaseThreads(all: true) }
        ConversationItem.trimMemory()
        MarkdownText.trimMemory()
        BlockRenderer.shared.trimMemory()
        MediaLoading.trimMemory()
      }
    }
  }

  /// A connection of its own to a known host that saves nothing, as to answer a notification in
  /// the background.
  func channel(to host: KnownHost) -> RemoteChannel {
    let deviceKeys = deviceKeys
    return RemoteChannel(
      host: host, client: client, deviceKey: { try deviceKeys.key() }, relay: account.relayAccess,
      account: account.signedInId.read, cellularOnly: cellularOnly)
  }

  /// Reads the account at launch once the app is in front, and once signed in tries every host
  /// again at once, the relay now within reach.
  private func followAccount() {
    let statuses = account.statuses()
    Task { [weak self] in
      var signedIn: Bool?
      var accountId = self?.account.signedInId.value
      for await status in statuses {
        guard let self else { return }
        let now = status.account != nil
        if now && localMode { localMode = false }
        await account.regions.setActive(now && account.relayOn)
        if signedIn == false && now { allHosts.forEach { host in Task { await host.remote?.retry() } } }
        // Hosts of another account than this one end their connections; the others are tried again.
        let id = status.account?.profile.id
        if status != .signingIn && id != accountId {
          accountId = id
          allHosts.forEach { host in Task { await host.remote?.accountChanged() } }
        }
        if now {
          allHosts.forEach { $0.maybeBackfillDaemonAccount() }
        }
        // In the background the first return to the foreground reads it.
        if signedIn == nil && now && foreground { await account.refresh() }
        signedIn = now
      }
    }
  }

  /// Turns the Kettu relay on or off on this iPhone: the regions stop being timed while off, and
  /// each host leaves the official relay or tries it again.
  func setRelay(_ on: Bool) {
    guard account.relayOn != on else { return }
    account.relayOn = on
    let active = account.isSignedIn && on
    Task { await account.regions.setActive(active) }
    allHosts.forEach { host in Task { await host.remote?.relayChanged() } }
  }

  /// Updates the user's preferred relay selection across official regions and owner-hosted relays.
  func setPreferredRelay(_ preference: RelayPreference) {
    guard account.preferredRelay != preference else { return }
    account.preferredRelay = preference
  }

  /// Registers paired host own-relay endpoints with the region service for latency probing.
  func syncOwnRelays() {
    let endpoints = allHosts.compactMap(\.ownRelayEndpoint)
    Task { await account.regions.registerOwnRelays(endpoints) }
  }

  /// Refreshes latency measurements across all official regions and known owner-hosted relays.
  func refreshRelaySpeeds() async {
    let endpoints = allHosts.compactMap(\.ownRelayEndpoint)
    await account.regions.registerOwnRelays(endpoints)
    await account.regions.measureAll()
  }

  /// Once this iPhone's network changes, as when it joins or leaves a Wi-Fi, its cellular network
  /// changes or a VPN goes on or off, each host compares its paths again.
  private func followNetwork() {
    network.pathUpdateHandler = { [weak self] path in
      MainActor.assumeIsolated { self?.networkChanged(path) }
    }
    network.start(queue: .main)
  }

  private func networkChanged(_ path: NWPath) {
    let cellular = Self.isCellularOnly(path)
    cellularOnly = cellular
    let now =
      path.status == .satisfied ? path.availableInterfaces.map(\.name) + path.gateways.map(\.debugDescription) : []
    defer { lastNetwork = now }
    // 首次拿到网络路径仅同步“仅蜂窝”标志，不额外触发重连；后续路径改变才通知各主机切网验证与并行重拨。
    guard let lastNetwork else {
      allHosts.forEach { host in Task { await host.remote?.setCellularOnly(cellular) } }
      return
    }
    guard now != lastNetwork else { return }
    allHosts.forEach { host in Task { await host.remote?.networkChanged(cellularOnly: cellular) } }
  }

  /// 判断当前系统网络路径是否仅为蜂窝移动网络（无 Wi-Fi、无有线网且无 VPN 隧道接口）。
  private static func isCellularOnly(_ path: NWPath) -> Bool {
    guard path.status == .satisfied else { return false }
    guard path.usesInterfaceType(.cellular) || path.isExpensive else { return false }
    if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) { return false }
    // iOS 上 Tailscale / WireGuard / OpenVPN / IPSec 等 VPN 隧道通常使用 `.other` 或 `utun`/`ipsec`/`ppp` 接口。
    if path.usesInterfaceType(.other) { return false }
    let hasVPN = path.availableInterfaces.contains { interface in
      interface.type == .other || interface.name.hasPrefix("utun") || interface.name.hasPrefix("ipsec")
        || interface.name.hasPrefix("ppp")
    }
    return !hasVPN
  }

  /// Makes the hosts this device knows, which connect once the app is in front, after the local
  /// network note the first time.
  private func startKnownHosts() {
    #if DEBUG
      if WelcomeGallery.isOn {
        allHosts = WelcomeGallery.hosts()
        allHosts.forEach { $0.app = self }
        WelcomeGallery.stage(self)
        return
      }
      if PairingGallery.isOn {
        allHosts = PairingGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        PairingGallery.stage(self)
        return
      }
      if MarketplaceGallery.isOn {
        allHosts = MarketplaceGallery.hosts()
        allHosts.forEach { $0.app = self }
        phase = .main
        MarketplaceGallery.open(in: self)
        return
      }
      if BotsGallery.isOn {
        allHosts = BotsGallery.hosts()
        allHosts.forEach { $0.app = self }
        section = .bots
        phase = .main
        return
      }
      if ComputersGallery.isOn || HomeGallery.isOn || UsageGallery.isOn || FlowGallery.isOn || ArtifactsGallery.isOn
        || RoutinesGallery.isOn || PanelGallery.isOn || YouGallery.isOn
      {
        allHosts =
          YouGallery.isOn
          ? YouGallery.hosts()
          : PanelGallery.isOn
            ? PanelGallery.hosts()
            : RoutinesGallery.isOn
              ? RoutinesGallery.hosts()
              : ArtifactsGallery.isOn
                ? ArtifactsGallery.hosts()
                : UsageGallery.isOn
                  ? UsageGallery.hosts()
                  : FlowGallery.isOn
                    ? FlowGallery.hosts() : HomeGallery.isOn ? HomeGallery.hosts() : ComputersGallery.hosts()
        if UsageGallery.isOn { section = .usage }
        if ArtifactsGallery.isOn { section = .artifacts }
        allHosts.forEach { $0.app = self }
        phase = .main
        if RoutinesGallery.isOn { open(.routines(hostId: nil)) }
        if YouGallery.isOn { YouGallery.stage(self) }
        if SessionBench.isOn { SessionBench.shared.start(in: self) }
        return
      }
    #endif
    let known = knownHosts.hosts
    guard !known.isEmpty else { return }
    let deviceKeys = deviceKeys
    allHosts = known.map { host in
      let channel = RemoteChannel(
        host: host, client: client, deviceKey: { try deviceKeys.key() }, store: knownHosts,
        relay: account.relayAccess, account: account.signedInId.read, cellularOnly: cellularOnly)
      let model = HostModel(
        info: host.info, channel: channel, deviceName: host.deviceName, deviceCache: deviceCache,
        drafts: draftStore)
      model.app = self
      model.remember(host)
      return model
    }
    syncOwnRelays()
    phase = .main
    if !localNetworkNoteShown { needsLocalNetworkNote = true }
    #if DEBUG
      MarketplaceGallery.open(in: self)
    #endif
  }

  func continueAfterLocalNetworkNote() {
    defaults.set(true, forKey: "localNetworkNoteShown")
    needsLocalNetworkNote = false
    startHosts()
  }

  /// Whether the local network note was shown, which it is once, before the first direct connection.
  var localNetworkNoteShown: Bool { defaults.bool(forKey: "localNetworkNoteShown") }

  func markLocalNetworkNoteShown() {
    defaults.set(true, forKey: "localNetworkNoteShown")
  }

  /// The name this device gives a host it pairs with: the one chosen in Settings, else the
  /// suggested one.
  var deviceName: String { chosenDeviceName ?? suggestedDeviceName }

  /// The account's name with the model, as "Amigoer's iPhone", or the model alone: iOS gives apps
  /// the user's own name for the device only with an entitlement.
  var suggestedDeviceName: String {
    let model = UIDevice.current.model
    guard let name = account.account?.profile.name else { return model }
    return String(localized: "\(name)'s \(model)")
  }

  /// A channel that pairs with the host of `code`, as this device; the host is kept once it adds
  /// the device.
  func pairingChannel(_ code: PairingCode) -> RemoteChannel {
    let deviceKeys = deviceKeys
    return RemoteChannel(
      pairing: code, device: PairingDevice(name: deviceName, model: UIDevice.current.model), client: client,
      deviceKey: { try deviceKeys.key() }, store: knownHosts, relay: account.relayAccess,
      account: account.signedInId.read, cellularOnly: cellularOnly)
  }

  /// 为未登录 daemon 代签发并挂载账号凭证的执行结果。
  enum DaemonAttachOutcome {
    case notNeeded
    case attached(accountId: String)
    case deviceLimit(devices: Int?, maxDevices: Int?)
    case otherAccount
    case failed
  }

  /// 判断当前客户端是否需要为目标未登录 daemon 代签发账号并纳入设备额度（纯自建中继豁免）。
  func needsDaemonAccountAttach(_ snapshot: DaemonAttachSnapshot?) -> Bool {
    guard !localMode, account.isSignedIn, let snapshot else { return false }
    guard snapshot.account == nil else { return false }
    guard snapshot.features.contains(accountAttachFeature) else { return false }
    guard let daemon = snapshot.daemon, !daemon.ownRelayOnly else { return false }
    return true
  }

  /// 为目标未登录 daemon 申请独立凭证并通过加密通道挂载；任一失败、并发撞车或取消场景均立即吊销 refresh token。
  func attachDaemonAccount(
    on channel: RemoteChannel,
    snapshot: DaemonAttachSnapshot,
    mode: DaemonDelegationMode
  ) async -> DaemonAttachOutcome {
    guard needsDaemonAccountAttach(snapshot), let daemon = snapshot.daemon else { return .notNeeded }
    let delegated: DelegatedDaemon
    do {
      delegated = try await account.delegateDaemon(clientInfo: daemon.clientInfo, mode: mode)
    } catch let error as AccountServiceError where error.code == "device_limit" {
      return .deviceLimit(devices: error.devices, maxDevices: error.maxDevices)
    } catch {
      return .failed
    }

    var keepToken = false
    defer {
      if !keepToken {
        account.revokeDaemonInBackground(delegated.refreshToken)
      }
    }

    do {
      let result = try await HostClient(channel: channel).accountAttach(delegated)
      switch result.status {
      case .attached:
        keepToken = true
        await channel.markDaemonAccountAttached(delegated.account.id)
        Task { await account.refresh() }
        return .attached(accountId: delegated.account.id)
      case .alreadySignedIn:
        if let existingAccount = result.accountId {
          await channel.markDaemonAccountAttached(existingAccount)
        }
        return .notNeeded
      case .otherAccount:
        return .otherAccount
      case .unsupported:
        return .notNeeded
      }
    } catch {
      return .failed
    }
  }

  /// Adds the host a pairing channel was welcomed by, in place of the one with its key, and goes on
  /// on that channel.
  func added(_ host: KnownHost, on channel: RemoteChannel) -> HostModel {
    if let old = allHosts.first(where: { $0.id == host.id }) {
      old.stop()
      allHosts.removeAll { $0.id == old.id }
    }
    let model = HostModel(
      info: host.info, channel: channel, deviceName: host.deviceName, deviceCache: deviceCache,
      drafts: draftStore)
    model.app = self
    model.remember(host)
    allHosts.append(model)
    syncOwnRelays()
    model.start()
    model.setForeground(foreground)
    return model
  }

  /// The account's computers the relay lists, the ones this device has among them.
  /// Queries `main` plus active verified regional nodes (including SPKI-pinned bare-IP nodes)
  /// and automatically heals offline already-paired hosts whose public key matches.
  func accountHosts() async -> AccountHosts {
    #if DEBUG
      if PairingGallery.isOn { return .listed(PairingGallery.listed) }
    #endif
    let access = account.relayAccess
    guard account.relayOn else { return .unavailable }
    guard let token = await access.token(nil) else { return .signedOut }
    var endpoints = await account.regions.discoveryEndpoints()
    var result = await Discovery.accountHosts(endpoints: endpoints, token: token, paired: [])
    if result == .signedOut, let fresh = await access.token(token), fresh != token {
      endpoints = await account.regions.discoveryEndpoints()
      result = await Discovery.accountHosts(endpoints: endpoints, token: fresh, paired: [])
    }
    if case .listed(let discovered) = result {
      await healOfflineHosts(from: discovered)
    }
    return result
  }

  /// Auto-heals already-paired offline hosts discovered under the current account by updating
  /// their stored official relay metadata, seeding verified regional endpoints, and waking them.
  private func healOfflineHosts(from discovered: [AccountHost]) async {
    guard !discovered.isEmpty else { return }
    let main = account.services.relay
    let byHostId = Dictionary(
      discovered.map { (KnownHost.deviceId($0.publicKey), $0) },
      uniquingKeysWith: { first, _ in first })
    for host in allHosts where host.state != .connected {
      guard let match = byHostId[host.id], let remote = host.remote else { continue }
      await remote.healDiscoveredRelay(from: match, main: main)
    }
  }

  /// Every computer of the account with its state: the relay's list and the account's clients
  /// read at once; nil when the account's clients could not be read.
  func accountComputers() async -> (rows: [AccountComputer], relay: AccountHosts)? {
    async let listing = accountHosts()
    async let reading = account.clients()
    let relay = await listing
    guard let clients = try? await reading else { return nil }
    let listed: [AccountHost]? = if case .listed(let hosts) = relay { hosts } else { nil }
    var known = knownHosts.hosts
    #if DEBUG
      // A gallery's hosts are drawn from fixtures, not kept.
      if PairingGallery.isOn {
        known = PairingGallery.known
      } else if known.isEmpty {
        known = allHosts.map { KnownHost(name: $0.info.name, publicKey: Data($0.id.utf8), addresses: []) }
      }
    #endif
    return (
      AccountComputer.merge(listed: listed, clients: clients, known: known, account: account.signedInId.value), relay
    )
  }

  /// Pairs with one of the account's computers through the relay, comparing a code; the computer
  /// is kept once its owner adds this device. With `group`, its code is one of several shown as one.
  func accountPairing(_ host: AccountHost, group: PairGroup? = nil) -> AccountPairing {
    let deviceKeys = deviceKeys
    var client = client
    client.account = account.signedInId.value
    return AccountPairing(
      host: host, group: group, device: PairingDevice(name: deviceName, model: UIDevice.current.model),
      client: client, deviceKey: { try deviceKeys.key() }, store: knownHosts, relay: account.relayAccess)
  }

  /// Connects to a computer an account pairing added, in place of one with its key.
  @discardableResult
  func added(_ host: KnownHost) -> HostModel {
    let deviceKeys = deviceKeys
    let channel = RemoteChannel(
      host: host, client: client, deviceKey: { try deviceKeys.key() }, store: knownHosts, relay: account.relayAccess,
      account: account.signedInId.read, cellularOnly: cellularOnly)
    return added(host, on: channel)
  }

  /// Shows the hosts once a pairing that started on the welcome page is done.
  func showHosts() {
    if !hosts.isEmpty { finishWelcome() }
  }

  /// Leaves the welcome pages for the tabs, with or without a host, where the next launch opens too.
  func finishWelcome() {
    defaults.set(true, forKey: "welcomeFinished")
    phase = .main
  }

  /// Connects to every host not yet connecting, once the app is in front and the local network
  /// note was shown.
  private func startHosts() {
    guard foreground, localNetworkNoteShown else { return }
    allHosts.forEach { $0.start() }
  }

  /// In the background a dropped connection waits for the foreground before it is made again.
  func setForeground(_ foreground: Bool) {
    guard self.foreground != foreground else { return }
    self.foreground = foreground
    // While iOS still runs the app after it leaves, the hosts hear the background pace and their
    // pings are answered, so a quick switch keeps the connections.
    if foreground { endBackgroundTask() } else { holdBackgroundTask() }
    // Written before the app is suspended; back in front, what a locked phone refused is tried again.
    deviceCache.flush()
    draftStore.flush()
    if !foreground {
      // Flush host signing keys, ensure dedicated Live Activity key, write the final local Live
      // Activity snapshot, and lock local writes BEFORE informing hosts that the app entered the
      // background so incoming APNs handover updates never race local writes.
      NotificationsModel.shared.prepareForBackground()
    }
    allHosts.forEach { $0.setForeground(foreground) }
    Task { [regions = account.regions] in await regions.setForeground(foreground) }
    if foreground {
      startHosts()
      receiveShares()
      if account.isSignedIn { Task { await account.refresh() } }
      Task.detached(priority: .utility) { DeviceKeyStore.shared.ensureSharedKeychain() }
      Task { await NotificationsModel.shared.cameForward() }
      NotificationsModel.shared.syncLiveActivitiesNow(force: false)
    }
  }

  private func holdBackgroundTask() {
    guard backgroundTask == .invalid else { return }
    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Keep connections") { [weak self] in
      self?.endBackgroundTask()
    }
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  func host(_ id: String) -> HostModel? { hosts.first { $0.info.id == id } }

  /// This device's id on every host, which the hosts derive from its key.
  var deviceId: String? { (try? deviceKeys.key()).map { KnownHost.deviceId($0.publicKey) } }

  /// The requests waiting for the user on every host, those of sub-sessions, sub-agents and tasks
  /// included, and the sessions and tasks that failed: the sidebar's count.
  var waitingCount: Int {
    hosts.reduce(0) { $0 + $1.cachedWaitingCount }
  }

  /// The requests waiting for the user on every host, as Home's Needs you counts them: the
  /// Sessions tab's badge.
  var needsYouCount: Int {
    hosts.reduce(0) { $0 + $1.cachedNeedsYouCount }
  }

  /// Pending Bot approvals across all visible paired computers: the Bots tab and sidebar badge.
  var botNeedsYouCount: Int {
    hosts.reduce(0) { $0 + $1.cachedBotNeedsYouCount }
  }

  /// The stack that pages are pushed on: the tab's in front on iPhone, the detail column's on iPad.
  private var stack: AppSection { regular ? .sessions : section }

  /// Pushes a page on the stack in front.
  func open(_ route: AppRoute) {
    computerMenu.close()
    // Dismiss any active keyboard before pushing so it does not linger over the pushed screen
    // or collide with SwiftUI keyboard safe-area layout when popping back.
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    paths[stack, default: NavigationPath()].append(route)
  }

  /// Pops the stack in front to its root.
  func popToRoot() {
    computerMenu.close()
    paths[stack] = NavigationPath()
  }

  /// Opens New session: a pushed page on iPhone, a sheet over the page in front on iPad.
  func startNewSession(_ target: NewSessionTarget = NewSessionTarget()) {
    computerMenu.close()
    if regular { newSession = target } else { open(.newSession(target)) }
  }

  /// Opens the session New session started, in place of New session itself.
  func openStarted(_ ref: SessionRef) {
    computerMenu.close()
    prefetch(ref)
    if regular {
      newSession = nil
      open(ref, regular: true)
    } else {
      var path = paths[stack] ?? NavigationPath()
      if !path.isEmpty { path.removeLast() }
      path.append(AppRoute.session(ref))
      paths[stack] = path
    }
  }

  /// Opens a session: beside the list on iPad, pushed on the section in front on iPhone.
  func open(_ ref: SessionRef, regular: Bool) {
    computerMenu.close()
    prefetch(ref)
    if regular {
      paths[.sessions] = NavigationPath()
      selection = ref
    } else {
      open(.session(ref))
    }
  }

  /// Asks the host for a session as soon as it is tapped, before its screen is laid out.
  func prefetch(_ ref: SessionRef) {
    star.countOpen()
    host(ref.hostId)?.session(ref.sessionId).prefetch()
  }

  /// Opens a task's page on the stack in front.
  func open(_ task: TaskRef) {
    open(.task(task))
  }

  /// Opens a Bot's main coordinator chat on the stack in front.
  func open(_ bot: BotRef) {
    open(.bot(bot))
  }

  /// Total number of Bots across all visible paired computers.
  var totalBotCount: Int {
    hosts.reduce(0) { $0 + $1.bots.count }
  }

  /// Opens the document a round of a task handed in, for review, over the page in front.
  func openDocument(of task: TaskRef, roundId: String) {
    open(.taskDocument(task, roundId: roundId))
  }

  /// Follows a link from a widget or a notification: `kettu://usage?host=<id>`,
  /// `kettu://session?host=<id>&id=<id>` or `kettu://task?host=<id>&id=<id>`; or a pairing link.
  func handle(_ url: URL, regular: Bool) {
    if openPairing(url) { return }
    guard url.scheme == "kettu", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
    computerMenu.close()
    let query = Dictionary(
      (parts.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
      uniquingKeysWith: { a, _ in a })
    switch url.host() {
    case "usage":
      popToRoot()
      selection = nil
      open(.usage(hostId: query["host"]))
    case "session":
      guard let hostId = query["host"], let id = query["id"], host(hostId) != nil else { return }
      section = .sessions
      paths[.sessions] = NavigationPath()
      open(SessionRef(hostId: hostId, sessionId: id), regular: regular)
    case "task":
      guard let hostId = query["host"], let id = query["id"], host(hostId) != nil else { return }
      section = .sessions
      selection = nil
      paths[.sessions] = NavigationPath()
      open(TaskRef(hostId: hostId, taskId: id))
    case "new-session":
      section = .sessions
      startNewSession()
    default: break
    }
  }

  /// Takes a pairing link, `https://kettu.sh/pair#<code>`, which iOS opens Kettu with in place of
  /// Safari; false for any other URL. The pairing page reads the code from the fragment, or opens
  /// the scanner when there is none.
  @discardableResult
  func openPairing(_ url: URL) -> Bool {
    guard url.scheme == "https", url.host() == "kettu.sh", url.path() == "/pair" || url.path().hasPrefix("/pair/")
    else { return false }
    computerMenu.close()
    openedPairing = PairingStart(link: url.fragment().flatMap { $0.isEmpty ? nil : $0 })
    return true
  }

  /// Stops reaching a host and forgets it on this device; on the host only the notifications to
  /// this device stop. With no host left and no account, the app starts over at the welcome page,
  /// as on first launch.
  func remove(_ host: HostModel) {
    // The host stops notifying this device first, while it can still be told.
    Task {
      await NotificationsModel.shared.forget(host)
      host.stop()
    }
    host.deleteCache()
    allHosts.removeAll { $0.id == host.id }
    let removedId = host.id
    let remainingOwnRelays = allHosts.compactMap(\.ownRelayEndpoint)
    Task {
      await account.regions.removeHost(removedId)
      await account.regions.registerOwnRelays(remainingOwnRelays)
    }
    if selection?.hostId == host.id { selection = nil }
    if hostFilter == host.id { hostFilter = nil }
    let beforeFocus = focusedSession
    sessionFocusStack.removeAll { $0.ref.hostId == host.id }
    if focusedSession != beforeFocus, foreground {
      NotificationsModel.shared.syncLiveActivitiesNow(force: true)
    }
    if allHosts.isEmpty && !account.isSignedIn {
      defaults.set(false, forKey: "welcomeFinished")
      phase = .welcome
    }
    if host.remote != nil {
      do {
        try knownHosts.remove(host.id)
      } catch {
        // It comes back on the next launch; there is nothing on screen to retry from.
        Logger(subsystem: "sh.kettu.ios", category: "hosts").error(
          "Could not forget a host: \(error.localizedDescription)")
      }
    }
  }

  /// Archives a session, closes it if it is open, and offers to undo for a few seconds; with
  /// `subSessions` false what hangs under it stays in the list.
  func archive(_ host: HostModel, _ summary: SessionSummary, subSessions: Bool = true) {
    let note = Toast(message: String(localized: "Archived \u{201C}\(summary.shownTitle)\u{201D}")) {
      host.unarchive(summary.id)
    }
    host.archive(summary.id, subSessions: subSessions) { [weak self] in
      if self?.toast?.id == note.id { self?.toast = nil }
    }
    if selection == SessionRef(hostId: host.id, sessionId: summary.id) { selection = nil }
    toast = note
  }
}

extension UIDevice {
  /// Canonical OS platform string reported in remote hellos, account client registration, and
  /// problem reports (e.g. `"iOS 27.3"` or `"iPadOS 27.3"`).
  var canonicalPlatform: String {
    DevicePlatform.appleClient(
      systemName: systemName, systemVersion: systemVersion, isPad: userInterfaceIdiom == .pad)
  }
}

extension KnownHost {
  /// The host as the lists show it; the protocol does not say whether a Mac is a laptop.
  var info: HostInfo {
    let system = platform.map(DevicePlatform.name).flatMap { $0.isEmpty ? nil : $0 }
    let isLinux = platform.flatMap(DevicePlatform.family) == .linux
    let main = CloudServices.current.relay
    return HostInfo(
      id: id, name: name, kind: isLinux ? .server : .desktop, system: system, version: version,
      ownRelay: relay?.ownEndpoint(main: main)?.url)
  }
}

/// A short note at the bottom of the screen, with an action that undoes what it reports.
struct Toast: Identifiable {
  let id = UUID()
  let message: String
  /// The action's name; Undo unless it says.
  var action: String?
  /// How long it stays.
  var seconds: Double = 5
  let undo: () -> Void
}

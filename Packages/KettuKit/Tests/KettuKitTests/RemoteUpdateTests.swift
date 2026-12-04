import Foundation
import Testing

@testable import KettuKit

// 远程更新全生命周期协议解码、RPC 请求与状态机和解测试，严格对齐主机端 `src/shared/updates.ts`
// 与 `src/main/host-admin.ts`。

private final class UpdateRecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0 } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let deviceA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
private let deviceB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

@Suite struct RemoteUpdateDecoding {
  @Test func decodesFullRemoteUpdateLifecyclePayloadsAndHostInfo() throws {
    let infoJSON: JSONValue = [
      "name": "Win-PC", "version": "0.1.32", "system": "Windows 11 (x64)",
      "sharing": true, "updates": true, "remoteUpdateFlow": true, "remoteSwitch": true, "remoteReset": true,
    ]
    let details = try infoJSON.decode(as: HostDetails.self)
    #expect(details.remoteUpdateFlow == true)

    let confirmationJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33", "notes": ["en": ["Faster startup"], "zh-CN": ["启动更快"]]],
      "mode": "install", "readOnly": false, "current": "0.1.32", "updatedFrom": nil, "dismissed": nil,
      "restartWhenIdle": nil, "phase": "awaiting_confirmation", "requestId": "req-1",
      "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
      "confirmation": [
        "requestId": "req-1", "version": "0.1.33",
        "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
        "busy": ["sessions": 2, "waitableSessions": 1, "terminals": 1, "unsavedFiles": 0],
        "choices": ["now", "whenIdle", "cancel"], "requestedAt": 1_764_000_000_000,
      ],
      "hostConfirmation": nil, "outcome": nil, "progress": nil,
    ]
    let awaiting = try confirmationJSON.decode(as: HostUpdateStatus.self)
    #expect(awaiting.effectivePhase == .awaitingConfirmation)
    #expect(awaiting.requestId == "req-1")
    #expect(awaiting.targetVersion == "0.1.33")
    let confirmation = try #require(awaiting.confirmation)
    #expect(confirmation.requestId == "req-1")
    #expect(
      confirmation.busy == HostUpdateStatus.BusySummary(sessions: 2, waitableSessions: 1, terminals: 1, unsavedFiles: 0)
    )
    #expect(confirmation.choices == [.now, .whenIdle, .cancel])
    #expect(confirmation.allowsWhenIdle)
    #expect(confirmation.allowsNow)
    #expect(confirmation.allowsCancel)
    #expect(confirmation.canAnswer(deviceId: deviceA))
    #expect(!confirmation.canAnswer(deviceId: deviceB))
    #expect(!confirmation.canAnswer(deviceId: nil))
    #expect(awaiting.canCancel(deviceId: deviceA))
    #expect(!awaiting.canCancel(deviceId: deviceB))

    let waitingJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"], "mode": "install", "readOnly": false,
      "current": "0.1.32", "updatedFrom": nil, "dismissed": nil,
      "restartWhenIdle": ["sessions": 1, "terminals": 2], "phase": "waiting_for_idle", "requestId": "req-1",
      "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
    ]
    let waiting = try waitingJSON.decode(as: HostUpdateStatus.self)
    #expect(waiting.effectivePhase == .waitingForIdle)
    #expect(waiting.restartWhenIdle == HostUpdateStatus.RestartWhenIdle(sessions: 1, terminals: 2))
    #expect(waiting.restartWhenIdle?.total == 3)
    #expect(waiting.canCancel(deviceId: deviceA))
    #expect(!waiting.canCancel(deviceId: deviceB))

    let hostConfirmJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"], "mode": "install", "readOnly": false,
      "current": "0.1.32", "updatedFrom": nil, "dismissed": nil, "restartWhenIdle": nil,
      "phase": "awaiting_host_confirmation", "requestId": "req-1",
      "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
      "hostConfirmation": [
        "platform": "win32", "kind": "windows_system", "version": "0.1.33",
        "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
        "startedAt": 1_764_000_005_000,
      ],
    ]
    let hostConfirm = try hostConfirmJSON.decode(as: HostUpdateStatus.self)
    #expect(hostConfirm.effectivePhase == .awaitingHostConfirmation)
    #expect(hostConfirm.hostConfirmation?.platform == "win32")
    #expect(hostConfirm.hostConfirmation?.kind == .windowsSystem)
    #expect(hostConfirm.hostConfirmation?.version == "0.1.33")

    let failedJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"], "mode": "install", "readOnly": false,
      "current": "0.1.32", "updatedFrom": nil, "dismissed": nil, "restartWhenIdle": nil,
      "phase": "failed", "requestId": "req-1",
      "outcome": [
        "kind": "failed", "code": "host_confirmation_failed", "message": "Elevation timed out",
        "requestId": "req-1", "by": "host", "at": 1_764_000_020_000,
      ],
    ]
    let failed = try failedJSON.decode(as: HostUpdateStatus.self)
    #expect(failed.effectivePhase == .failed)
    #expect(failed.outcome?.code == .hostConfirmationFailed)
    #expect(failed.outcome?.message == "Elevation timed out")
    #expect(failed.outcome?.by == .host)
  }

  @Test func decodesLegacyPayloadsAndToleratesUnknownFutureValues() throws {
    // 旧版主机不含 phase、confirmation、hostConfirmation、outcome、terminals 等字段。
    let legacyIdleWaitJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.31"], "mode": "install", "readOnly": false,
      "current": "0.1.30", "updatedFrom": nil, "dismissed": nil,
      "restartWhenIdle": ["sessions": 2],
    ]
    let legacyWait = try legacyIdleWaitJSON.decode(as: HostUpdateStatus.self)
    #expect(legacyWait.phase == nil)
    #expect(legacyWait.effectivePhase == .waitingForIdle)
    #expect(legacyWait.restartWhenIdle == HostUpdateStatus.RestartWhenIdle(sessions: 2, terminals: 0))
    // 旧版主机无 initiator 时允许授权设备取消等待。
    #expect(legacyWait.canCancel(deviceId: deviceA))

    let legacyErrorJSON: JSONValue = [
      "state": ["kind": "error", "message": "Move failed", "manual": true, "move": true, "githubUnreachable": true],
      "current": "0.1.30",
    ]
    let legacyError = try legacyErrorJSON.decode(as: HostUpdateStatus.self)
    #expect(legacyError.effectivePhase == .failed)
    #expect(legacyError.moveFailed)
    #expect(legacyError.githubUnreachable)

    // 未来主机新增未知 phase / action / outcome code 时不抛错且优雅保留。
    let futureJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.2.0"], "mode": "install", "current": "0.1.99",
      "phase": "verifying_signature",
      "confirmation": [
        "requestId": "req-future", "version": "0.2.0",
        "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
        "busy": ["sessions": 0, "waitableSessions": 0, "terminals": 0, "unsavedFiles": 2],
        "choices": ["now", "scheduleTomorrow", "cancel"], "requestedAt": 1_764_000_000_000,
      ],
      "outcome": ["kind": "cancelled", "code": "future_code", "by": "policy", "at": 1_764_000_000_001],
    ]
    let future = try futureJSON.decode(as: HostUpdateStatus.self)
    #expect(future.phase == .unknown("verifying_signature"))
    // 带有结构化 confirmation 时优先识别为 awaitingConfirmation，同时过滤掉未知 choice。
    #expect(future.effectivePhase == .awaitingConfirmation)
    #expect(future.confirmation?.choices == [.now, .cancel])
    #expect(future.confirmation?.allowsWhenIdle == false)
    #expect(future.outcome?.code == .unknown("future_code"))
    #expect(future.outcome?.by == .unknown("policy"))

    let pureUnknownPhaseJSON: JSONValue = [
      "state": ["kind": "idle", "checkedAt": nil], "mode": "install", "current": "0.2.0",
      "phase": "custom_future_phase",
    ]
    let pureUnknown = try pureUnknownPhaseJSON.decode(as: HostUpdateStatus.self)
    #expect(pureUnknown.effectivePhase == .unknown("custom_future_phase"))

    // 通过 updates.changed 事件同样能完整解码新版 payload。
    let event = HostAdminEvent(json: ["type": "updates.changed", "status": pureUnknownPhaseJSON])
    #expect(event == .updatesChanged(pureUnknown))
  }
}

@Suite struct RemoteUpdateRequests {
  @Test func encodesConfirmAndReadsSynchronousStatusFromModernAndLegacyHosts() async throws {
    let acceptedJSON: JSONValue = [
      "state": ["kind": "available", "version": "0.1.33", "mode": "install"],
      "mode": "install", "readOnly": false, "current": "0.1.32", "phase": "accepted", "requestId": "req-dl",
    ]
    let restartingJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"],
      "mode": "install", "readOnly": false, "current": "0.1.32", "phase": "restarting", "requestId": "req-rs",
    ]
    let waitingJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"],
      "mode": "install", "readOnly": false, "current": "0.1.32", "phase": "waiting_for_idle",
      "restartWhenIdle": ["sessions": 1, "terminals": 0], "requestId": "req-rs",
    ]
    let cancelledJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"],
      "mode": "install", "readOnly": false, "current": "0.1.32", "phase": "cancelled",
      "outcome": ["kind": "cancelled", "code": "user_cancelled", "by": "remote", "at": 1_764_000_000_000],
    ]

    let modernChannel = UpdateRecordingChannel([
      "updates.download": acceptedJSON,
      "updates.restart": restartingJSON,
      "updates.confirm": waitingJSON,
      "updates.cancel": cancelledJSON,
    ])
    let modernClient = HostClient(channel: modernChannel)
    let dl = try await modernClient.downloadUpdate()
    let rs = try await modernClient.restartToUpdate()
    let cf = try await modernClient.confirmUpdate(requestId: "req-rs", action: .whenIdle)
    let cn = try await modernClient.cancelUpdate()

    #expect(dl?.effectivePhase == .accepted)
    #expect(rs?.effectivePhase == .restarting)
    #expect(cf.effectivePhase == .waitingForIdle)
    #expect(cn?.effectivePhase == .cancelled)
    #expect(
      modernChannel.requests.map(\.method) == [
        "updates.download", "updates.restart", "updates.confirm", "updates.cancel",
      ])
    #expect(modernChannel.requests[2].params == ["requestId": "req-rs", "action": "whenIdle"])

    // 旧版主机对 download / restart / cancel 返回 null，客户端必须安全返回 nil 而不抛解码错误。
    let legacyChannel = UpdateRecordingChannel([:])
    let legacyClient = HostClient(channel: legacyChannel)
    #expect(try await legacyClient.downloadUpdate() == nil)
    #expect(try await legacyClient.restartToUpdate() == nil)
    #expect(try await legacyClient.cancelUpdate() == nil)
  }
}

@Suite struct RemoteUpdateTrackerFlow {
  @Test func tracksFullLifecycleThroughConfirmationWaitingHostApprovalRestartAndReconnect() {
    let t0 = Date(timeIntervalSince1970: 1_764_000_000)
    var tracker = HostUpdateTracker()

    // 1. 初始可用状态
    tracker.apply(
      status: HostUpdateStatus(
        state: .available(version: "0.1.33", mode: "install", downloadURL: nil),
        current: "0.1.32", mode: "install", phase: .available),
      now: t0)
    #expect(tracker.status?.effectivePhase == .available)

    // 2. 点击更新 -> 瞬时提交态 -> 主机同步返回 accepted
    tracker.beginAction(.downloading)
    #expect(tracker.pendingAction == .downloading)
    tracker.finishAction(
      returnedStatus: HostUpdateStatus(
        state: .available(version: "0.1.33", mode: "install", downloadURL: nil),
        current: "0.1.32", mode: "install", phase: .accepted, requestId: "req-1"),
      now: t0.addingTimeInterval(1))
    #expect(tracker.pendingAction == nil)
    #expect(tracker.status?.effectivePhase == .accepted)

    // 3. 下载进度推送
    tracker.apply(
      status: HostUpdateStatus(
        state: .downloading(version: "0.1.33", percent: 55),
        current: "0.1.32", mode: "install", manual: true, phase: .downloading, requestId: "req-1", progress: 55),
      now: t0.addingTimeInterval(5))
    #expect(tracker.status?.downloadPercent == 55)

    // 4. 下载完毕进入时机确认
    let confirmReq = HostUpdateStatus.ConfirmationRequest(
      requestId: "req-1", version: "0.1.33",
      initiator: .init(kind: .remote, deviceId: deviceA, deviceName: "iPhone"),
      busy: .init(sessions: 1, waitableSessions: 1, terminals: 0, unsavedFiles: 0),
      choices: [.now, .whenIdle, .cancel], requestedAt: 1_764_000_010_000)
    tracker.apply(
      status: HostUpdateStatus(
        state: .ready(version: "0.1.33", notes: [:]), current: "0.1.32", mode: "install",
        phase: .awaitingConfirmation, requestId: "req-1", initiator: confirmReq.initiator, confirmation: confirmReq),
      now: t0.addingTimeInterval(10))
    #expect(tracker.status?.effectivePhase == .awaitingConfirmation)
    #expect(tracker.status?.confirmation?.allowsWhenIdle == true)

    // 5. 选择等待空闲 -> 进入 waiting_for_idle
    tracker.beginAction(.confirming(.whenIdle))
    #expect(tracker.pendingAction == .confirming(.whenIdle))
    tracker.finishAction(
      returnedStatus: HostUpdateStatus(
        state: .ready(version: "0.1.33", notes: [:]), current: "0.1.32", mode: "install",
        restartWhenIdle: .init(sessions: 1, terminals: 0), phase: .waitingForIdle, requestId: "req-1",
        initiator: confirmReq.initiator),
      now: t0.addingTimeInterval(11))
    #expect(tracker.pendingAction == nil)
    #expect(tracker.status?.effectivePhase == .waitingForIdle)

    // 6. 空闲后在 Windows 弹出 UAC -> awaiting_host_confirmation
    let winConfirm = HostUpdateStatus.HostConfirmation(
      platform: "win32", kind: .windowsSystem, version: "0.1.33",
      initiator: confirmReq.initiator, startedAt: 1_764_000_020_000)
    tracker.apply(
      status: HostUpdateStatus(
        state: .ready(version: "0.1.33", notes: [:]), current: "0.1.32", mode: "install",
        phase: .awaitingHostConfirmation, requestId: "req-1", initiator: confirmReq.initiator,
        hostConfirmation: winConfirm),
      now: t0.addingTimeInterval(20))
    #expect(tracker.status?.effectivePhase == .awaitingHostConfirmation)
    #expect(!tracker.isRestarting)

    // 7. 电脑上点击允许 -> 进入 restarting -> 预期断连
    tracker.apply(
      status: HostUpdateStatus(
        state: .ready(version: "0.1.33", notes: [:]), current: "0.1.32", mode: "install",
        phase: .restarting, requestId: "req-1"),
      now: t0.addingTimeInterval(25))
    #expect(tracker.isRestarting)
    #expect(tracker.restartSession?.fromVersion == "0.1.32")
    #expect(tracker.restartSession?.targetVersion == "0.1.33")
    #expect(tracker.restartSession?.sawDisconnect == false)

    tracker.connectionChanged(connected: false, now: t0.addingTimeInterval(26))
    #expect(tracker.isRestarting)
    #expect(tracker.restartSession?.sawDisconnect == true)
    #expect(!tracker.isRestartTimedOut(now: t0.addingTimeInterval(40)))
    #expect(tracker.isRestartTimedOut(now: t0.addingTimeInterval(330)))

    // 8. 重连后主机升级到 0.1.33 -> 清理重启态并生成升级完成提示
    let upgraded = HostUpdateStatus(
      state: .idle(checkedAt: nil), current: "0.1.33", mode: "install", updatedFrom: "0.1.32", phase: .idle)
    tracker.reconciledAfterReconnect(detailsVersion: "0.1.33", status: upgraded, now: t0.addingTimeInterval(45))
    #expect(!tracker.isRestarting)
    #expect(tracker.restartSession == nil)
    #expect(
      tracker.completedUpdate
        == HostUpdateTracker.CompletedUpdate(
          fromVersion: "0.1.32", toVersion: "0.1.33", completedAt: t0.addingTimeInterval(45)))

    tracker.dismissCompletedUpdate()
    #expect(tracker.completedUpdate == nil)
  }

  @Test func clearsRestartSessionWhenHostReturnsOnSameVersionWithFailureOrCancel() {
    let t0 = Date(timeIntervalSince1970: 1_764_000_000)
    var tracker = HostUpdateTracker()

    // 兼容旧主机：updates.restart 返回 nil 但 expectedRestart = true 时同样进入重启会话。
    tracker.apply(
      status: HostUpdateStatus(state: .ready(version: "0.1.33", notes: [:]), current: "0.1.32", mode: "install"),
      now: t0)
    tracker.beginAction(.restarting)
    tracker.finishAction(returnedStatus: nil, expectedRestart: true, now: t0.addingTimeInterval(1))
    #expect(tracker.isRestarting)
    #expect(tracker.restartSession?.fromVersion == "0.1.32")

    // 如果主机安装失败回退到同一版本，重启会话应自动结束并展示失败原因。
    let failed = HostUpdateStatus(
      state: .ready(version: "0.1.33", notes: [:]), current: "0.1.32", mode: "install", phase: .failed,
      outcome: .init(kind: .failed, code: .installFailed, message: "Installer exited 1", by: .host, at: 1))
    tracker.reconciledAfterReconnect(detailsVersion: "0.1.32", status: failed, now: t0.addingTimeInterval(15))
    #expect(!tracker.isRestarting)
    #expect(tracker.completedUpdate == nil)
    #expect(tracker.status?.effectivePhase == .failed)
    #expect(tracker.status?.outcome?.code == .installFailed)
  }

  @Test func reconcilesDesktopCancellationAndMacOSHostConfirmationAndVersionOnlyReconnect() throws {
    let t0 = Date(timeIntervalSince1970: 1_764_000_000)
    var tracker = HostUpdateTracker()

    // 1. 仅存在未保存文件时主机只允许 now / cancel，不允许 whenIdle。
    let unsavedConfirmJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"], "mode": "install", "current": "0.1.32",
      "phase": "awaiting_confirmation", "requestId": "req-u1",
      "confirmation": [
        "requestId": "req-u1", "version": "0.1.33",
        "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
        "busy": ["sessions": 0, "waitableSessions": 0, "terminals": 0, "unsavedFiles": 3],
        "choices": ["now", "cancel"], "requestedAt": 1_764_000_000_000,
      ],
    ]
    let unsavedConfirm = try unsavedConfirmJSON.decode(as: HostUpdateStatus.self)
    tracker.apply(status: unsavedConfirm, now: t0)
    #expect(tracker.status?.confirmation?.allowsWhenIdle == false)
    #expect(tracker.status?.confirmation?.allowsNow == true)
    #expect(tracker.status?.confirmation?.allowsCancel == true)

    // 2. 若电脑桌面端直接点取消，收到 updates.changed 后自动退出确认态并保留可重试的 ready 底层状态。
    let desktopCancelledJSON: JSONValue = [
      "state": ["kind": "ready", "version": "0.1.33"], "mode": "install", "current": "0.1.32",
      "phase": "cancelled", "requestId": "req-u1", "confirmation": nil,
      "outcome": ["kind": "cancelled", "code": "user_cancelled", "by": "local", "at": 1_764_000_002_000],
    ]
    tracker.apply(status: try desktopCancelledJSON.decode(as: HostUpdateStatus.self), now: t0.addingTimeInterval(2))
    #expect(tracker.status?.effectivePhase == .cancelled)
    #expect(tracker.status?.confirmation == nil)
    #expect(tracker.status?.outcome?.by == .local)

    // 3. macOS 只读卷移动授权（macos_authorization）解码与重启后仅靠 detailsVersion 和解。
    let macAuthJSON: JSONValue = [
      "state": ["kind": "moving", "version": "0.1.33"], "mode": "install", "readOnly": true, "current": "0.1.32",
      "phase": "awaiting_host_confirmation", "requestId": "req-mac",
      "hostConfirmation": [
        "platform": "darwin", "kind": "macos_authorization", "version": "0.1.33",
        "initiator": ["kind": "remote", "deviceId": .string(deviceA), "deviceName": "iPhone"],
        "startedAt": 1_764_000_003_000,
      ],
    ]
    let macAuth = try macAuthJSON.decode(as: HostUpdateStatus.self)
    #expect(macAuth.effectivePhase == .awaitingHostConfirmation)
    #expect(macAuth.hostConfirmation?.kind == .macosAuthorization)
    #expect(macAuth.readOnly)
    tracker.apply(status: macAuth, now: t0.addingTimeInterval(3))

    tracker.apply(
      status: HostUpdateStatus(
        state: .moving(version: "0.1.33"), current: "0.1.32", mode: "install", readOnly: true, phase: .restarting,
        requestId: "req-mac"),
      now: t0.addingTimeInterval(8))
    tracker.connectionChanged(connected: false, now: t0.addingTimeInterval(9))
    tracker.reconciledAfterReconnect(detailsVersion: "0.1.33", status: nil, now: t0.addingTimeInterval(20))
    #expect(!tracker.isRestarting)
    #expect(tracker.completedUpdate?.fromVersion == "0.1.32")
    #expect(tracker.completedUpdate?.toVersion == "0.1.33")
  }
}

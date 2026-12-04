import Foundation
import Testing

@testable import KettuKit

// A host's load as `src/shared/host-load.ts` shapes it: `host.load.watch`'s answer and the
// `host.load` event, with the parts that may be missing from a reading.

/// Answers each request with the result given for its method, and keeps what was asked.
private final class LoadChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = KettuMutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let now = 1_795_361_880_000.0

private func load(at: Double = now, cpu: Double = 52) -> JSONValue {
  [
    "at": .double(at),
    "cpu": ["percent": .double(cpu), "cores": 12],
    "memory": ["used": 27_487_790_694, "total": 38_654_705_664, "state": "plenty"],
    "disk": ["name": "Macintosh HD", "free": 142_000_000_000, "total": 994_000_000_000],
    "io": ["readPerSecond": 12_400_000, "writePerSecond": 320_000],
    "network": ["receivePerSecond": 1_200_000, "sendPerSecond": 84_000],
    "battery": ["percent": 86, "charging": true, "onBattery": false, "minutesLeft": 40],
  ]
}

@Suite struct HostLoadProtocolTests {
  @Test func readsAWatchAsTheHostAnswersIt() throws {
    let watch = try JSONValue.object(["load": load()]).decode(as: HostLoadWatch.self)
    let reading = watch.load
    #expect(reading.at == now)
    #expect(reading.cpu == HostLoad.CPU(percent: 52, cores: 12))
    #expect(reading.memory.state == .plenty)
    #expect(abs(reading.memory.percent - 71.1) < 0.1)
    #expect(reading.disk == HostLoad.Disk(name: "Macintosh HD", free: 142e9, total: 994e9))
    #expect(reading.io == HostLoad.IO(readPerSecond: 12_400_000, writePerSecond: 320_000))
    #expect(reading.network == HostLoad.Network(receivePerSecond: 1_200_000, sendPerSecond: 84_000))
    #expect(reading.battery == HostBattery(percent: 86, charging: true, onBattery: false, minutesLeft: 40))
    #expect(!reading.container)
  }

  @Test func leavesOutWhatTheHostCouldNotRead() throws {
    // A container's reading, with no disk read, a tick without io or network, and no battery.
    let json: JSONValue = [
      "at": .double(now),
      "cpu": ["percent": 34, "cores": 2],
      "memory": ["used": 1_000_000_000, "total": 4_000_000_000, "state": "swapping"],
      "container": true,
    ]
    let reading = try json.decode(as: HostLoad.self)
    #expect(reading.disk == nil)
    #expect(reading.io == nil)
    #expect(reading.network == nil)
    #expect(reading.battery == nil)
    #expect(reading.container)
    // A state this version does not know is no judgment at all.
    #expect(reading.memory.state == .unknown)
    #expect(reading.memory.level == .ok)
  }

  @Test func keepsTheReadingWhenOnePartIsMalformed() throws {
    var object = load().objectValue ?? [:]
    object["network"] = ["receivePerSecond": "fast"]
    object["battery"] = ["charging": true, "onBattery": false]
    let reading = try JSONValue.object(object).decode(as: HostLoad.self)
    #expect(reading.network == nil)
    // Windows knows only whether it runs on battery.
    #expect(reading.battery == HostBattery(percent: nil, charging: true, onBattery: false))
    #expect(reading.disk != nil)
  }

  @Test func readsTheLoadEventAndNoOther() {
    let event: JSONValue = ["type": "host.load", "load": load(cpu: 61)]
    #expect(HostLoad(event: event)?.cpu.percent == 61)
    #expect(HostLoad(event: ["type": "host.status", "status": ["strains": []]]) == nil)
    #expect(HostLoad(event: ["type": "host.load", "load": ["at": 1]]) == nil)
  }

  @Test func asksTheHostsMethods() async throws {
    let channel = LoadChannel(["host.load.watch": ["load": load()]])
    let client = HostClient(channel: channel)
    let watch = try await client.watchLoad()
    try await client.unwatchLoad()
    #expect(watch.load.cpu.percent == 52)
    // No detail: the host turns down any params it does not know.
    #expect(channel.requests.map(\.method) == ["host.load.watch", "host.load.unwatch"])
    #expect(channel.requests.allSatisfy { $0.params == .null })
  }
}

@Suite struct LoadLevelTests {
  private func battery(_ percent: Double?, onBattery: Bool) -> HostBattery {
    HostBattery(percent: percent, charging: !onBattery, onBattery: onBattery)
  }

  @Test func colorsTheBatteryOnlyWhileItRunsOnIt() {
    #expect(battery(21, onBattery: true).level == .ok)
    #expect(battery(20, onBattery: true).level == .warn)
    #expect(battery(11, onBattery: true).level == .warn)
    #expect(battery(10, onBattery: true).level == .critical)
    #expect(battery(5, onBattery: false).level == .ok)
    #expect(battery(nil, onBattery: true).level == .ok)
  }

  @Test func colorsTheDiskByWhatIsFreeInDecimalBytes() {
    #expect(HostLoad.Disk(name: "/", free: 10e9, total: 500e9).level == .ok)
    #expect(HostLoad.Disk(name: "/", free: 9.99e9, total: 500e9).level == .warn)
    #expect(HostLoad.Disk(name: "/", free: 2e9, total: 500e9).level == .warn)
    #expect(HostLoad.Disk(name: "/", free: 1.99e9, total: 500e9).level == .critical)
  }

  @Test func colorsMemoryByTheSystemsJudgment() {
    let memory = { (state: HostLoad.MemoryState) in HostLoad.Memory(used: 1, total: 2, state: state).level }
    #expect(memory(.plenty) == .ok)
    #expect(memory(.tight) == .warn)
    #expect(memory(.critical) == .critical)
  }
}

@Suite struct LiveLoadTests {
  private func reading(at: Double, cpu: Double = 50) throws -> HostLoad {
    try load(at: at, cpu: cpu).decode(as: HostLoad.self)
  }

  @Test func keepsEachNewReadingForAnHour() throws {
    var live = LiveLoad(try reading(at: now - LiveLoad.kept))
    live.receive(try reading(at: now - 2000, cpu: 40))
    live.receive(try reading(at: now, cpu: 61))
    #expect(live.load.cpu.percent == 61)
    // The first fell out of the hour.
    #expect(live.readings.map(\.at) == [now - 2000, now])
    #expect(live.readings.last?.cpu == 61)
    #expect(abs((live.readings.last?.memory ?? 0) - 71.1) < 0.1)
  }

  @Test func showsAReadingAgainWithoutDrawingItTwice() throws {
    var live = LiveLoad(try reading(at: now))
    // A watch asked again answers with the reading last sent.
    live.receive(try reading(at: now, cpu: 70))
    #expect(live.readings.count == 1)
    #expect(live.load.cpu.percent == 70)
  }

  @Test func drawsOnlyWhatArrivedSinceAPageAppeared() throws {
    let start = Date(timeIntervalSince1970: 1_000)
    var live = LiveLoad(try reading(at: now - 4000), received: start)
    live.receive(try reading(at: now - 2000), received: start.addingTimeInterval(2))
    live.receive(try reading(at: now), received: start.addingTimeInterval(4))
    // By this device's clock, whatever the host's says.
    #expect(live.readings(since: start.addingTimeInterval(2)).map(\.at) == [now - 2000, now])
  }
}

@Suite struct HostPowerLoadTests {
  @Test func decodesValidPowerPayloadsAndPreservesOptionalFields() throws {
    var object = load().objectValue ?? [:]
    object["power"] = [
      "systemWatts": 24.5,
      "cpuWatts": 12.1,
      "batteryWatts": 14.8,
      "batteryState": "discharging",
    ]
    let reading = try JSONValue.object(object).decode(as: HostLoad.self)
    #expect(
      reading.power
        == HostPowerLoad(
          systemWatts: 24.5,
          cpuWatts: 12.1,
          batteryWatts: 14.8,
          batteryState: .discharging
        ))

    // Also verify Foundation JSONDecoder compatibility for standard wire payloads.
    let json = """
      {
        "at": 1795361880000,
        "cpu": { "percent": 22, "cores": 8 },
        "memory": { "used": 4000000000, "total": 16000000000, "state": "plenty" },
        "power": { "systemWatts": null, "cpuWatts": 16.2, "batteryWatts": null }
      }
      """
    let decoded = try JSONDecoder().decode(HostLoad.self, from: Data(json.utf8))
    #expect(decoded.power == HostPowerLoad(systemWatts: nil, cpuWatts: 16.2, batteryWatts: nil, batteryState: nil))
    #expect(decoded.power?.primaryReading == PrimaryPowerReading(kind: .cpu, watts: 16.2))
  }

  @Test func omitsPowerWhenAbsentWithoutFabricatingZeroWatts() throws {
    let reading = try load().decode(as: HostLoad.self)
    #expect(reading.power == nil)
  }

  @Test func stripsBatteryStateWhenBatteryWattsIsAbsent() throws {
    var object = load().objectValue ?? [:]
    object["power"] = [
      "systemWatts": 18.4,
      "cpuWatts": .null,
      "batteryWatts": .null,
      "batteryState": "charging",
    ]
    let reading = try JSONValue.object(object).decode(as: HostLoad.self)
    #expect(reading.power == HostPowerLoad(systemWatts: 18.4, cpuWatts: nil, batteryWatts: nil, batteryState: nil))
    #expect(reading.power?.batteryState == nil)

    // Memberwise init also enforces the invariant.
    let manual = HostPowerLoad(systemWatts: 10, batteryWatts: nil, batteryState: .discharging)
    #expect(manual.batteryState == nil)
  }

  @Test func degradesMalformedOrEmptyPowerPayloadsToNilWithoutFailingHostLoad() throws {
    let invalidPayloads: [JSONValue] = [
      [:],
      ["systemWatts": .null, "cpuWatts": .null, "batteryWatts": .null],
      ["systemWatts": -1, "cpuWatts": .null, "batteryWatts": .null],
      ["systemWatts": .null, "cpuWatts": -0.1, "batteryWatts": .null],
      ["systemWatts": .null, "cpuWatts": .null, "batteryWatts": -5, "batteryState": "discharging"],
      ["systemWatts": .double(.nan), "cpuWatts": .null, "batteryWatts": .null],
      ["systemWatts": .double(.infinity), "cpuWatts": .null, "batteryWatts": .null],
      ["systemWatts": .double(-.infinity), "cpuWatts": .null, "batteryWatts": .null],
      ["systemWatts": "12.5"],
      ["systemWatts": true],
      ["systemWatts": 12.5, "batteryWatts": 10, "batteryState": "turbo"],
      ["systemWatts": 12.5, "batteryWatts": .null, "batteryState": "turbo"],
      ["systemWatts": 12.5, "batteryWatts": 10, "batteryState": 42],
      .array([]),
      .string("15 W"),
    ]

    for invalid in invalidPayloads {
      var object = load().objectValue ?? [:]
      object["power"] = invalid
      let reading = try JSONValue.object(object).decode(as: HostLoad.self)
      #expect(reading.power == nil)
      #expect(reading.cpu == HostLoad.CPU(percent: 52, cores: 12))
      #expect(reading.battery != nil)
    }
  }

  @Test func normalizesNegativeZeroAndAcceptsValidZeroReadings() throws {
    var object = load().objectValue ?? [:]
    object["power"] = [
      "systemWatts": .double(-0.0),
      "cpuWatts": .null,
      "batteryWatts": 0,
      "batteryState": "idle",
    ]
    let reading = try JSONValue.object(object).decode(as: HostLoad.self)
    #expect(reading.power?.systemWatts == 0)
    #expect(reading.power?.systemWatts?.sign == .plus)
    #expect(reading.power?.batteryWatts == 0)
    #expect(reading.power?.batteryState == .idle)
  }

  @Test func primaryReadingPrefersSystemThenCpuAndNeverPromotesBatteryOnly() {
    let both = HostPowerLoad(systemWatts: 24.5, cpuWatts: 12.1, batteryWatts: 10, batteryState: .discharging)
    #expect(both.primaryReading == PrimaryPowerReading(kind: .system, watts: 24.5))

    let cpuAndBattery = HostPowerLoad(systemWatts: nil, cpuWatts: 16.2, batteryWatts: 8.5, batteryState: .charging)
    #expect(cpuAndBattery.primaryReading == PrimaryPowerReading(kind: .cpu, watts: 16.2))

    let batteryOnly = HostPowerLoad(systemWatts: nil, cpuWatts: nil, batteryWatts: 14.8, batteryState: .discharging)
    #expect(batteryOnly.primaryReading == nil)

    let zeroSystem = HostPowerLoad(systemWatts: 0, cpuWatts: 5, batteryWatts: nil)
    #expect(zeroSystem.primaryReading == PrimaryPowerReading(kind: .system, watts: 0))
  }

  @Test func formatsWattsToOneDecimalStrippingTrailingZero() {
    #expect(HostPowerLoad.formatWatts(10.3) == "10.3 W")
    #expect(HostPowerLoad.formatWatts(30.0) == "30 W")
    #expect(HostPowerLoad.formatWatts(29.96) == "30 W")
    #expect(HostPowerLoad.formatWatts(0) == "0 W")
    #expect(HostPowerLoad.formatWatts(-0.0) == "0 W")
    #expect(HostPowerLoad.formatWatts(0.04) == "0 W")
    #expect(HostPowerLoad.formatWatts(0.05) == "0.1 W")
    #expect(HostPowerLoad.formatWatts(14.24) == "14.2 W")
    #expect(HostPowerLoad.formatWatts(14.25) == "14.3 W")
    #expect(HostPowerLoad.formatWatts(-3) == "–")
    #expect(HostPowerLoad.formatWatts(.nan) == "–")
    #expect(HostPowerLoad.formatWatts(.infinity) == "–")
  }
}

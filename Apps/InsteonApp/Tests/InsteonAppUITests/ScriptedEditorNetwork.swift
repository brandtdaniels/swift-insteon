import Foundation
import InsteonClient
import InsteonProtocol
import InsteonService

/// A network for the scene editor's tests: devices, plans and outcomes a test queues, and a record of every call.
actor ScriptedEditorNetwork: SceneManaging, DeviceQuerying, DeviceCommanding {
  private(set) var calls: [String] = []
  private(set) var plans: [(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval])] = []
  private(set) var applies: [(planId: String, consent: SceneMembershipConsent, key: String?)] = []
  private(set) var commands: [ServiceCommand] = []
  private var devicesAnswer: [ServiceDevice]
  private var planResults: [Result<SceneMembershipPlan, any Error>] = []
  private var applyResult: Result<SceneMembershipOutcome, any Error> = .failure(ServiceControlError.unknownPlan)
  private var commandFailure: (any Error)?

  init(devices: [ServiceDevice] = EditorFixtures.devices) { devicesAnswer = devices }

  private var holdsApply = false
  private var heldApplies: [CheckedContinuation<Void, Never>] = []
  private var announced = 0
  private var observed = 0
  private var watcher: CheckedContinuation<Void, Never>?

  /// Makes the next apply wait, after it is recorded, until ``releaseApply()``. Like a real request, it then throws
  /// `CancellationError` if its task was canceled meanwhile.
  func holdNextApply() { holdsApply = true }

  /// Returns once an apply is waiting.
  func waitForHeldApply() async {
    if announced == observed { await withCheckedContinuation { watcher = $0 } }
    observed += 1
  }

  func releaseApply() {
    let waiting = heldApplies
    heldApplies = []
    for continuation in waiting { continuation.resume() }
  }

  func queuePlan(_ result: Result<SceneMembershipPlan, any Error>) { planResults.append(result) }
  func setApply(_ result: Result<SceneMembershipOutcome, any Error>) { applyResult = result }
  func setCommandFailure(_ error: (any Error)?) { commandFailure = error }

  func devices() async throws -> [ServiceDevice] {
    calls.append("devices")
    return devicesAnswer
  }

  func execute(_ command: ServiceCommand) async throws -> CommandReceipt {
    calls.append("execute")
    commands.append(command)
    if let commandFailure { throw commandFailure }
    return CommandReceipt(address: command.address, outcome: .acknowledged, status: nil)
  }

  private var scenesResult: Result<SceneList, any Error> = .success(SceneFixtures.whole())
  func setScenes(_ result: Result<SceneList, any Error>) { scenesResult = result }
  func scenes() async throws -> SceneList { calls.append("scenes"); return try scenesResult.get() }
  func refreshScenes() async throws -> SceneList { calls.append("refreshScenes"); return SceneFixtures.whole() }
  func runScene(_ number: Int, action: SceneAction, idempotencyKey: String?) async throws -> SceneRunReceipt {
    throw ServiceControlError.unknownScene
  }

  func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan {
    calls.append("plan")
    plans.append((scene, add, remove))
    guard !planResults.isEmpty else { throw ServiceControlError.unknownScene }
    return try planResults.removeFirst().get()
  }

  func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String?) async throws -> SceneMembershipOutcome {
    calls.append("apply")
    applies.append((planId, consent, idempotencyKey))
    if holdsApply {
      holdsApply = false
      announced += 1
      watcher?.resume()
      watcher = nil
      await withCheckedContinuation { heldApplies.append($0) }
      try Task.checkCancellation()
    }
    return try applyResult.get()
  }
}

/// Invented devices, plans and outcomes for the scene editor's tests.
enum EditorFixtures {
  static let lamp = SceneFixtures.lamp
  static let ceiling = SceneFixtures.ceiling
  static let keypad = SceneFixtures.keypad
  static let outlet = InsteonAddress("7E.00.12")!
  static let modem = InsteonAddress("11.22.33")!

  static func device(_ address: InsteonAddress, _ name: String?) -> ServiceDevice {
    ServiceDevice(address: address, productName: name, canTurnOnAndOff: true, canDim: true, value: nil, lastAnsweredAt: nil, isIdentified: name != nil)
  }

  static let devices = [device(lamp, "Example Dimmer"), device(ceiling, "Example Dimmer"), device(keypad, nil), device(outlet, "Example Relay")]

  static let id = "sha256:" + String(repeating: "cd", count: 32)

  static func record(_ role: SceneMembershipPlan.Record.Role, _ address: InsteonAddress, data: [UInt8] = [0x80, 0x1F, 0x01], slot: Int? = nil) -> SceneMembershipPlan.Record {
    SceneMembershipPlan.Record(role: role, group: 3, address: address, data: data, memoryAddress: slot)
  }

  static func step(_ order: Int, _ kind: SceneMembershipPlan.StepKind, _ target: SceneMembershipPlan.Target, _ effect: SceneMembershipPlan.Effect = .write, record: SceneMembershipPlan.Record, risks: [SceneMembershipPlan.Risk] = []) -> SceneMembershipPlan.Step {
    SceneMembershipPlan.Step(order: order, kind: kind, target: target, effect: effect, record: record, updatesInPlace: false, risks: risks)
  }

  /// Adding the outlet, then removing the lamp.
  static let applicable = SceneMembershipPlan(
    scene: 3, id: id, expiresAt: Date(timeIntervalSince1970: 1_795_953_900), isApplicable: true, isEmpty: false,
    steps: [
      SceneMembershipPlan.Step(
        order: 1, kind: .addDeviceRecord, target: .device(outlet), effect: .write, record: record(.responder, modem, slot: 0x0FEF), updatesInPlace: false, risks: [],
        dataFields: [
          SceneMembershipPlan.DataField(position: 1, name: "onLevel", label: "On-level", value: 0x80, valueName: nil, isPerGroup: false),
          SceneMembershipPlan.DataField(position: 2, name: "rampRate", label: nil, value: 0x1F, valueName: "0.5 s", isPerGroup: false),
          SceneMembershipPlan.DataField(position: 3, name: "group", label: nil, value: 0x01, valueName: nil, isPerGroup: true)
        ]),
      step(2, .addModemRecord, .modem, record: record(.controller, outlet, data: [0, 0, 0])),
      step(3, .removeModemRecord, .modem, .delete, record: record(.controller, lamp, data: [0, 0, 0])),
      step(4, .removeDeviceRecord, .device(lamp), .delete, record: record(.responder, modem, slot: 0x0FF7), risks: [.rejectsModemOnceUnlinked])
    ],
    devices: [
      SceneMembershipPlan.Device(address: outlet, product: "Example Relay", engine: "i2cs", acceptsRemoteWrite: true),
      SceneMembershipPlan.Device(address: lamp, product: "Example Dimmer", engine: "i2cs", acceptsRemoteWrite: true)
    ],
    warnings: [SceneMembershipPlan.Finding(code: .unverifiedLinkData, device: outlet, detail: "The Insteon device catalog says nothing about Data 3 of the device's responder record, so 0x00 is written for it. What the device keeps there is unverified.")], refusals: [],
    consent: SceneMembershipConsent(writeLinkRecords: true, readFingerprint: id))

  static func refused(_ code: SceneMembershipPlan.Finding.Code, device: InsteonAddress?) -> SceneMembershipPlan {
    SceneMembershipPlan(
      scene: 3, id: id, expiresAt: Date(timeIntervalSince1970: 1_795_953_900), isApplicable: false, isEmpty: true, steps: [], devices: [], warnings: [],
      refusals: [SceneMembershipPlan.Finding(code: code, device: device, detail: nil)], consent: nil)
  }

  static func outcome(_ result: SceneMembershipOutcome.Result, steps: [SceneMembershipOutcome.StepOutcome] = [.written, .written, .written, .unverifiable], reload: SceneMembershipOutcome.CacheReload = .reloaded) -> SceneMembershipOutcome {
    let planned = applicable.steps
    let made = steps.filter(\.isDone).count
    return SceneMembershipOutcome(
      scene: 3, planId: id, result: result, isComplete: result == .applied, written: made, notWritten: steps.count - made,
      steps: zip(planned, steps).map { SceneMembershipOutcome.Step(order: $0.order, kind: $0.kind, target: $0.target, effect: $0.effect, record: $0.record, outcome: $1) },
      mismatches: [], isModemChecked: true, deviceChecks: [], interruption: nil, cacheReload: reload, expectedUnreadable: [], persistence: .notConfigured, message: nil)
  }
}

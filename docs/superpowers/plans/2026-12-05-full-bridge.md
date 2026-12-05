# VirtualCog Bridge, steps 2–5: the full Bridge — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the step-1 build (Virtual Trainer only) into the whole Bridge: the Hub One with native gears, the Click and Di2 Shifters, the gear on screen with +/− buttons, External App control of the Hub, and Settings.

**Architecture:** Every rule goes into `BridgeCore`, behind `handle(_:at:)`, and is tested byte-in, byte-out through it. The app layer gains `Central.swift` (CoreBluetooth central for the Hub, Click and Di2), `Settings.swift` and `SettingsView.swift`, and a full `RideView`. It carries out outputs and holds no rules. The four test-plan steps of SPEC §7 are built together; the questions they were meant to settle are listed under "Left for the first ride".

**Tech Stack:** Swift 6 package `Core` (standard library only, Swift Testing), iOS 17 app in Swift 5 mode (SwiftUI, CoreBluetooth), XcodeGen, SwiftLint 0.65.1.

**Spec:** `docs/SPEC.md` (§3 interface, §4 behaviour, §5 byte tables). Read it alongside this plan; § references below point into it.

## Global Constraints

- `Core/Sources/` imports nothing, not even Foundation. `Core/Tests/` imports only `Testing` and `BridgeCore` (`@testable` is fine). `Core/Package.swift` has no dependencies (§2.2).
- Bytes are `[UInt8]`, time is `Int64` milliseconds, text is `String` (§2.2).
- The app layer holds no rules. Every rule lives in `BridgeCore` (§3).
- Unit tests go only through `BridgeCore.handle` (via `Session`) and name the §5 row they check (§6).
- Every input and output gets one log line. A tick that sends nothing gets none, so **any rule that changes state on a tick must send an output from that tick** (§4.9).
- Gear ratios are integer constants `ratio×10000`, never computed from floating point (§5.2, gear table).
- UUID strings use `CBUUID.uuidString`'s form: 16-bit as four upper-case hex digits (`"2A26"`), 128-bit in upper case (`"00000002-19CA-4651-86E5-FA29DCDD09D1"`).
- No entitlements and no `UIBackgroundModes` (§2.1). The app target stays in Swift 5 mode, iOS 17.0.
- Screen text, exactly: "Searching", "Connected", "Lost, waiting", "Di2 asleep: press a button", "Advertising", "Native gears", "Gears off".
- Checks every task must leave green:
  - `swift test --package-path Core -Xswiftc -warnings-as-errors`
  - `~/.local/bin/swiftlint --strict`
  - app tasks also: `~/.local/opt/xcodegen/bin/xcodegen generate && xcodebuild -project VirtualCog.xcodeproj -scheme VirtualCog -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES build`. Run XcodeGen from `~/.local/opt/…`, not the `~/.local/bin` symlink, or it can't find its setting presets and the app builds as `.app`.
- Work on branch `build/steps-2-5-full-bridge`, with one commit per task. Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never commit `Local.xcconfig`.

## Review Focus

1. **A second FTMS trainer (the rider's Tacx) is seen first and taken as the Hub.** §5.2 picks the first `0x1826` advertiser. Expected: the Hub row shows that device's name and "Gears off: no Zwift service", and Forget moves on to the next one. → Task 2 test `tacxSeenFirst`, Task 7 test `gearsOffWithoutZwiftService`.
2. **Truncated or garbage notifications** from the Hub, Click or Di2. Expected: dropped, with no crash and no Shift. → Task 4 `malformedFrames`, Task 5 `shortIndication`, Task 6 `shortFrameDropped`, Task 9 `readBackGarbage`.
3. **Firmware strings that aren't plain `5.2.2`**, such as `"5.2.2\0"`, `"5.10.0"`, `"5.2"`, `"v5.2.2"` and `""`. Expected: compared part by part as numbers after trimming NUL bytes and spaces; anything unparsable means Gears off. → Task 7 `firmwareVariants`.
4. **The Hub drops, or Bluetooth goes off, while a gear write or read-back is pending.** Expected: nothing is written to the gone Hub, and the next connect sends the sequence with the current gear. → Task 9 `disconnectCancelsPendingGear`.
5. **Click and Di2 pressed within the same 100 ms.** Expected: each press is its own Shift (never merged), and the Hub gets one write with the net gear. → Task 9 `twoShiftersOneBurst`.

## Left for the first ride (not in this plan)

These are SPEC §7 questions that only the bike can answer. Each one already has a fix written in the spec, to apply if the ride shows the problem:
- the Click right pod falling asleep on iOS (§5.3, write `18` after 55 s without a press);
- a Di2 long press sending `1x` then `2x` (§7 step 3);
- the External App dropping without an unsubscribe ("Advertise again" button, §5.1);
- ERG not holding after the native handshake (power target `04 18 <varint W>`, §5.2);
- SYSTM not listing the Virtual Trainer, or not offering Level mode.

---

## File map

| File | Change | Responsibility |
|---|---|---|
| `Core/Sources/BridgeCore/Input.swift` | modify | All §3.1 inputs, plus `Kept`, `Weights`, `DeviceKind`, `DeviceID` |
| `Core/Sources/BridgeCore/Output.swift` | modify | All §3.1 outputs; `Screen` with gear, device rows, path, read-back |
| `Core/Sources/BridgeCore/GATT.swift` | create | UUID constants for the Hub, Click, Di2 and Device Information; `DeviceKind.subscriptions` |
| `Core/Sources/BridgeCore/Devices.swift` | create | §4.1: recognising, connecting, remembering, reconnecting, forgetting, scanning |
| `Core/Sources/BridgeCore/VirtualGear.swift` | create | §4.3: gear 1–24, ratio table, flash |
| `Core/Sources/BridgeCore/ClickDecoder.swift` | create | §5.3 decoder |
| `Core/Sources/BridgeCore/Di2Decoder.swift` | create | §5.4 decoder |
| `Core/Sources/BridgeCore/HubMessages.swift` | create | §5.2 byte builders and parsers: native messages, Indoor Bike Data, read-back |
| `Core/Sources/BridgeCore/HubLink.swift` | create | §4.2, §4.4 Hub column, §4.3 gear limit and read-back, Control Not Permitted retry |
| `Core/Sources/BridgeCore/Wire.swift` | modify | varint, zigzag, protobuf field walk, UINT16/UINT24 reads |
| `Core/Sources/BridgeCore/VirtualTrainer.swift` | modify | `write` also returns the `HubAction`; ride data comes from the Hub |
| `Core/Sources/BridgeCore/BridgeCore.swift` | modify | Routes the new inputs; builds the new `Screen` |
| `Core/Sources/BridgeCore/LogLine.swift` | modify | Formats and parses every new case |
| `Core/Tests/BridgeCoreTests/Support.swift` | modify | Device IDs, connect helpers, write extractors |
| `Core/Tests/BridgeCoreTests/{DeviceTests,GearTests,ClickTests,Di2Tests,HubTests}.swift` | create | Per §3.2 |
| `Core/Tests/BridgeCoreTests/{LogLineTests,RideDataTests,ReplayTests,VirtualTrainerTests}.swift` | modify | New cases |
| `App/Central.swift` | create | `CBCentralManager` and `CBPeripheral` delegates; write queue |
| `App/Peripheral.swift` | modify | Reports its power state to `Bridge` instead of feeding `bluetooth` itself |
| `App/Bridge.swift` | modify | Combines both radio states; feeds `started(Kept)`, taps, weights, forget; routes outputs |
| `App/Settings.swift` | create | `UserDefaults` for weights and Known Devices |
| `App/SettingsView.swift` | create | Weights, Forget, Share log |
| `App/RideView.swift` | modify | Gear digits, +/− buttons, status rows |
| `App/LogFile.swift` | modify | `recentURLs()` for Share log |
| `docs/SPEC.md`, `README.md` | modify | §3.1 as built; status line |

---

### Task 1: The full interface and its log lines

**Files:**
- Modify: `Core/Sources/BridgeCore/Input.swift`, `Output.swift`, `LogLine.swift`, `BridgeCore.swift`
- Create: `Core/Sources/BridgeCore/GATT.swift`
- Modify: `App/Bridge.swift` (compile only)
- Test: `Core/Tests/BridgeCoreTests/LogLineTests.swift`, `Support.swift`, `ReplayTests.swift`, `VirtualTrainerTests.swift`

**Interfaces:**
- Produces (public, in `Input.swift`):
  ```swift
  public typealias DeviceID = String          // CBPeripheral.identifier.uuidString
  public enum DeviceKind: String, CaseIterable, Equatable, Sendable { case hub, click, di2 }
  public struct Weights: Equatable, Sendable {
      public var riderKgX100: UInt32          // kg × 100, as PhysicalParam sends it (§5.2)
      public var bikeKgX100: UInt32
      public static let defaults = Weights(riderKgX100: 7500, bikeKgX100: 830)
  }
  public struct Kept: Equatable, Sendable {   // §4.8
      public var weights: Weights
      public var known: [DeviceKind: DeviceID]
      public init(weights: Weights = .defaults, known: [DeviceKind: DeviceID] = [:])
  }
  ```
  `Input` gets these cases, in this order: `started(Kept)` (replaces `started`), `bluetooth(isOn:)`, `discovered(DeviceID, name: String?, services: [UUIDString], manufacturerData: [UInt8])`, `connected(DeviceID)`, `disconnected(DeviceID)`, `servicesFound(DeviceID, [UUIDString])`, `valueRead(DeviceID, characteristic: UUIDString, [UInt8])` (an empty array means the read failed), `valueChanged(DeviceID, characteristic: UUIDString, [UInt8])`, the three `app…` cases, `tapped(up: Bool)`, `weightsChanged(Weights)`, `forget(DeviceKind)`, `tick`.
- Produces (public, in `Output.swift`): new `Output` cases `scan(Bool)`, `connect(DeviceID)`, `cancel(DeviceID)`, `discoverAndSubscribe(DeviceID, kind: DeviceKind)`, `read(DeviceID, characteristic: UUIDString)`, `write(DeviceID, characteristic: UUIDString, [UInt8], withResponse: Bool)`, `remember(DeviceKind, DeviceID?)`. And:
  ```swift
  public enum DeviceStatus: Equatable, Sendable {
      case searching                                   // no Known Device
      case waiting                                     // Known Device, connection pending
      case connected(name: String?, firmware: String?)
  }
  public enum ControlPath: Equatable, Sendable { case native, gearsOff(reason: String) }
  public enum ReadBack: Equatable, Sendable { case matches(UInt32), differs(sent: UInt32, got: UInt32) }
  ```
  `Screen` gains `gear: Int` (12), `gearFlashing: Bool` (false), `hub`, `click`, `di2: DeviceStatus` (`.searching`), `path: ControlPath?` (nil), `readBack: ReadBack?` (nil) and `hubProblem: String?` (nil). The values in brackets are the init defaults, so the existing four-argument call sites still compile.
- Produces (public, in `GATT.swift`):
  ```swift
  public enum ZwiftGATT {      // §5.2 and §5.3: shared by the Hub and the Click
      public static let service = "00000001-19CA-4651-86E5-FA29DCDD09D1"
      public static let service16 = "FC82"
      public static let async = "00000002-19CA-4651-86E5-FA29DCDD09D1"
      public static let syncRX = "00000003-19CA-4651-86E5-FA29DCDD09D1"
      public static let syncTX = "00000004-19CA-4651-86E5-FA29DCDD09D1"
  }
  public enum HubGATT { public static let ftms = "1826", indoorBikeData = "2AD2", controlPoint = "2AD9" }
  public enum Di2GATT {
      public static let service = "000018EF-5348-494D-414E-4F5F424C4500"
      public static let dfly = "00002AC2-5348-494D-414E-4F5F424C4500"
  }
  public enum DeviceInformation { public static let service = "180A", firmwareRevision = "2A26" }
  public extension DeviceKind {
      /// Characteristics to subscribe to once every service is discovered (§5.2–§5.4).
      var subscriptions: [UUIDString]   // hub: [async, syncTX, "2AD2", "2AD9"]; click: [async, syncTX]; di2: [dfly]
  }
  ```

- [ ] **Step 1: Write the failing tests.** In `Support.swift`, add `let hubID: DeviceID = "48000000-0000-0000-0000-000000000001"`, `clickID = "C1000000-0000-0000-0000-000000000002"` and `di2ID = "D2000000-0000-0000-0000-000000000003"`. Change `Session.launched()` to send `.started(Kept())`. Change `ReplayTests` to feed `.started(Kept())`. Add to `LogLineTests`:

```swift
@Test("§4.9 Every input survives format then parse", arguments: [
    Input.started(Kept(weights: Weights(riderKgX100: 7500, bikeKgX100: 830), known: [.hub: hubID, .di2: di2ID])),
    .started(Kept()),
    .discovered(hubID, name: "Zwift Hub", services: ["1826", "180A"], manufacturerData: [0x4A, 0x09, 0x0A]),
    .discovered(clickID, name: nil, services: [], manufacturerData: []),
    .connected(hubID), .disconnected(hubID),
    .servicesFound(hubID, ["1826", ZwiftGATT.service]),
    .valueRead(hubID, characteristic: "2A26", [0x35, 0x2E, 0x32, 0x2E, 0x32]),
    .valueRead(hubID, characteristic: "2A26", []),
    .valueChanged(hubID, characteristic: "2AD2", [0x64, 0x02, 0x38, 0x09]),
    .tapped(up: true), .tapped(up: false),
    .weightsChanged(Weights(riderKgX100: 8150, bikeKgX100: 900)),
    .forget(.di2)
])
func roundTrip(input: Input) {
    #expect(LogLine.parseInput(LogLine.format(input, at: 42))?.input == input)
}

@Test("§4.9 A native write's line")
func writeLine() {
    let output = Output.write(hubID, characteristic: ZwiftGATT.syncRX,
                              [0x04, 0x2A, 0x04, 0x10, 0xC0, 0xBB, 0x01], withResponse: false)
    #expect(LogLine.format(output, at: 1240)
        == "1240 OUT write \(hubID) 00000003-19CA-4651-86E5-FA29DCDD09D1 04 2A 04 10 C0 BB 01 noResponse")
}
```

Update the two existing `screenLines` expectations so they end with the new fields (format in Step 3).

- [ ] **Step 2: Run** `swift test --package-path Core --filter LogLineTests`. Expected: compile errors (no `Kept`, no new cases).

- [ ] **Step 3: Implement.** Add the types and cases above. `BridgeCore.handle` routes every new input to `[]` for now, and `started(let kept)` stores `kept`. `LogLine` line formats (inputs must parse back exactly):
  - `started rider=7500 bike=830 hub=<id|-> click=<id|-> di2=<id|->`
  - `discovered <id> services=<a,b|empty> mfr=<hex with no spaces|empty>[ name=<rest of line>]`. The name goes last so it may contain spaces; with no name, leave out ` name=`.
  - `connected <id>`, `disconnected <id>`, `servicesFound <id> <uuid> <uuid>…`
  - `valueRead <id> <char> <hex…>`, `valueChanged <id> <char> <hex…>`
  - `tapped up|down`, `weightsChanged rider=8150 bike=900`, `forget hub|click|di2`
  - outputs: `scan on|off`, `connect <id>`, `cancel <id>`, `discoverAndSubscribe <id> <kind>`, `read <id> <char>`, `write <id> <char> <hex…> response|noResponse`, `remember <kind> <id|->`
  - the screen line keeps its current start, then appends `gear=<n>`, ` flash` if flashing, `hub=<status> click=<status> di2=<status>` (status `searching`, `waiting` or `connected[:<firmware>]`), then ` path=native` or ` path=gearsOff`, ` readBack=match` or ` readBack=differ`, and ` problem` when set. `stopped` stays at the very end.

  In `App/Bridge.swift`, feed `.started(Kept())` and make `carryOut` ignore the new outputs (`default: break`), so the app still builds.

- [ ] **Step 4: Run** `swift test --package-path Core -Xswiftc -warnings-as-errors`, then `~/.local/bin/swiftlint --strict`, then the app build. Expected: all pass, 53+ tests.

- [ ] **Step 5: Commit** `git add Core App && git commit -m "Core: the full §3.1 interface and its log lines"`

---

### Task 2: Devices — find, remember, reconnect, forget (§4.1)

**Files:**
- Create: `Core/Sources/BridgeCore/Devices.swift`
- Modify: `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/DeviceTests.swift`, `Support.swift`

**Interfaces:**
- Consumes: Task 1 types.
- Produces (internal): `struct Devices` with `func kind(of id: DeviceID) -> DeviceKind?` (the Known Device's or the pending candidate's kind), `func status(_ kind: DeviceKind) -> DeviceStatus`, `func services(of id: DeviceID) -> [UUIDString]`, and events for `BridgeCore` to route: `ready(DeviceKind, DeviceID)` once the expected service is found, `firmware(DeviceKind, String?)` when the `2A26` read returns (or straight away with `nil` when `180A` is missing), and `lost(DeviceKind)` on disconnect. Tasks 4, 5 and 7 hang their per-kind work on these events.
- Produces (tests, in `Support.swift`):
  ```swift
  mutating func connectHub(_ id: DeviceID = hubID, name: String = "Zwift Hub",
                           firmware: String? = "5.2.2", zwiftService: Bool = true) -> [Output]
  // discovered(services ["1826"]) → connected → servicesFound(["1826"] + ["180A" if firmware != nil] + [ZwiftGATT.service if zwiftService])
  // → valueRead("2A26", UTF-8 of firmware) if firmware != nil. Returns every output along the way.
  mutating func connectClick(_ id: DeviceID = clickID) -> [Output]  // mfr [4A 09 0A], services [ZwiftGATT.service, "180A"], firmware "1.1.0"
  mutating func connectDi2(_ id: DeviceID = di2ID) -> [Output]      // name "RDR8150", services [Di2GATT.service, "180A"], firmware "4.0.1"
  mutating func reconnect(_ kind: DeviceKind) -> [Output]           // disconnected → connected → the same servicesFound and valueRead
  // and on [Output]:
  func writes(to id: DeviceID, on characteristic: UUIDString) -> [[UInt8]]
  var deviceWrites: [Output]   // only the .write outputs, in order
  ```

Recognising an advertisement (§5.2–§5.4), checked in this order:
1. Manufacturer data starting `4A 09`: type byte (index 2) `0A` is the Click. `09` or `0B` gets a log line (`"Click v1 ignored"` / `"Click v2 left pod ignored"`) and nothing else. Any other type falls through.
2. A name starting `RDR`, or `Di2GATT.service` among the services, is the Di2.
3. `"1826"` among the services is the Hub.

The expected service, checked at `servicesFound`: the Hub needs `"1826"`; the Click needs `ZwiftGATT.service` or `"FC82"`; the Di2 needs `Di2GATT.service`. Firmware text is the `2A26` bytes decoded as UTF-8, with NUL bytes and spaces trimmed; empty means `nil`.

- [ ] **Step 1: Write the failing tests** in `DeviceTests.swift` (suite `"§4.1 Devices"`):

```swift
@Test("Launch, nothing known: scan")             // §4.1 rule 1
func launchScans() {
    var session = Session()
    session.send(.started(Kept()))
    let out = session.send(.bluetooth(isOn: true))
    #expect(out.bluetooth == [.publishVirtualTrainer, .advertise(true), .scan(true)])
    #expect(session.screen?.hub == .searching)
}

@Test("Launch, all known: connect each, no scan")
func launchConnectsKnown() {
    var session = Session()
    session.send(.started(Kept(known: [.hub: hubID, .click: clickID, .di2: di2ID])))
    let out = session.send(.bluetooth(isOn: true))
    #expect(out.bluetooth == [.publishVirtualTrainer, .advertise(true), .connect(hubID), .connect(clickID), .connect(di2ID)])
    #expect(session.screen?.di2 == .waiting)
}

@Test("Recognised advertisements get a connection request", arguments: [
    Input.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: []),
    .discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0A, 0x01]),
    .discovered(di2ID, name: "RDR8150", services: [], manufacturerData: [0x4A, 0x04]),
    .discovered(di2ID, name: nil, services: [Di2GATT.service], manufacturerData: [])
])
func recognised(advert: Input) {
    var session = Session.launched()
    guard case .discovered(let id, _, _, _) = advert else { return }
    #expect(session.send(advert).bluetooth == [.connect(id)])
}

@Test("Ignored advertisements", arguments: [
    Input.discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0B]),   // left pod
    .discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x09]),        // v1
    .discovered(di2ID, name: "Shimano PM", services: ["000018FF-5348-494D-414E-4F5F424C4500"], manufacturerData: [0x4A, 0x04])
])
func ignored(advert: Input) {
    var session = Session.launched()
    #expect(session.send(advert).bluetooth.isEmpty)
}
```

Add tests with these names and assertions:
- `oneCandidatePerKind`: the Hub advert twice, then a second `0x1826` advert from another ID: only the first gets `.connect`.
- `connectedDiscovers`: `.connected(hubID)` → `[.discoverAndSubscribe(hubID, kind: .hub)]`.
- `servicesFoundRemembers`: `connectHub()` contains `.remember(.hub, hubID)` and `.read(hubID, characteristic: "2A26")`. Afterwards `screen.hub == .connected(name: "Zwift Hub", firmware: "5.2.2")`. The `"5.2.2\0"` bytes also give `"5.2.2"`.
- `scanStopsWhenAllKnown`: after `connectHub`, `connectClick` and `connectDi2`, the last remember is followed by `.scan(false)`.
- `wrongServicesCancel`: a Hub candidate whose `servicesFound` lacks `"1826"` gets `.cancel(id)` and no `.remember`. A later `0x1826` advert from another ID gets `.connect`.
- `candidateLostBeforeRemembered`: `.disconnected` before `servicesFound` sends no `.connect`; status stays `.searching`, and the next candidate is accepted.
- `knownDeviceReconnects`: `.disconnected(hubID)` after `connectHub()` → `[.connect(hubID)]` and `screen.hub == .waiting`.
- `forget`: `.forget(.hub)` → `[.cancel(hubID), .remember(.hub, nil), .scan(true)]`, `screen.hub == .searching`.
- `bluetoothOffAndOn`: off → all three `.searching`. On → `.connect` for each Known Device not connected, `.scan(true)` if a kind is missing, and those rows show `.waiting`.
- `knownAdvertIgnored`: with `hubID` known, its advert sends nothing; the app layer connects it.
- `tacxSeenFirst` (Review Focus 1): with `let tacxID: DeviceID = "7A000000-0000-0000-0000-000000000004"`, `connectHub(tacxID, name: "Tacx Neo 2T", zwiftService: false)` → `screen.hub == .connected(name: "Tacx Neo 2T", firmware: "5.2.2")`. Then `.forget(.hub)` and a `connectHub()` → `screen.hub` names `"Zwift Hub"`.

- [ ] **Step 2: Run** `swift test --package-path Core --filter DeviceTests`. Expected: FAIL.

- [ ] **Step 3: Implement `struct Devices`** in `Devices.swift` and route `discovered`, `connected`, `disconnected`, `servicesFound`, `valueRead` (for `2A26`), `forget` and the Bluetooth part of `bluetoothChanged` through it. Ordering:
  - `bluetooth(on)`: the Virtual Trainer outputs first (unchanged), then `.connect` in `DeviceKind.allCases` order, then `.scan(true)` if any kind lacks a Known Device.
  - `servicesFound`: `.remember`, then the kind's own writes (later tasks), then `.read(…"2A26")` when `180A` is present, then `.scan(false)` if every kind is now known.

- [ ] **Step 4: Run** the full Core tests and lint. Expected: PASS.

- [ ] **Step 5: Commit** `git commit -am "Core: find, remember and reconnect the Hub, Click and Di2 (§4.1)"`. Use `git add` for the new files first.

---

### Task 3: Virtual Gear and the on-screen buttons (§4.3)

**Files:**
- Create: `Core/Sources/BridgeCore/VirtualGear.swift`
- Modify: `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/GearTests.swift`

**Interfaces:**
- Produces (internal):
  ```swift
  struct VirtualGear {
      static let ratios: [UInt32]          // 24 entries, ratio×10000, gear 1 first: 7500, 8700, 9900, 11100, 12300, 13800, 15300,
                                           // 16800, 18600, 20400, 22200, 24000, 26100, 28200, 30300, 32400, 34900, 37400,
                                           // 39900, 42400, 45400, 48400, 51400, 54900 (§5.2 gear table)
      private(set) var gear = 12
      var ratio: UInt32 { Self.ratios[gear - 1] }
      var flashing: Bool                   // true until flashUntil
      /// One Shift. Returns false, and starts a 500 ms flash, when it would pass gear 1 or 24.
      mutating func shift(up: Bool, at now: Int64) -> Bool
      /// Ends the flash once its time is up. Returns true if that changed anything.
      mutating func tick(at now: Int64) -> Bool
  }
  ```
  `BridgeCore` gets `private mutating func shift(up: Bool, at now: Int64) -> [Output]`, the single entry point that Click, Di2 and taps all call. Task 9 adds the Hub writes inside it. Task 7 adds the Gears-off guard.

- [ ] **Step 1: Write the failing tests** (suite `"§4.3 Virtual Gear"`):
  - `startsAt12`: `Session.launched().screen?.gear == 12`.
  - `tapsShift`: `.tapped(up: true)` → 13. Two `.tapped(up: false)` → 11.
  - `clampsWithFlash`: tap up 12 times → 24. A 13th tap → still 24, `gearFlashing == true`. `ride(for: 400)` → still flashing. `ride(for: 100)` more → `gearFlashing == false`, and that tick's outputs contain a `.screen`.
  - `clampsAtOne`: 11 taps down → 1. One more → 1, flashing.
  - `holdingNeverRepeats`: a run of ticks after one tap leaves the gear at 13.

- [ ] **Step 2: Run** `swift test --package-path Core --filter GearTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `VirtualGear`, route `.tapped`, call `gear.tick(at:)` in the tick path, and put `gear` and `flashing` into `Screen`.
- [ ] **Step 4: Run** all tests and lint. Expected: PASS.
- [ ] **Step 5: Commit** `"Core: Virtual Gear 1–24, on-screen buttons and end-of-range flash (§4.3)"`

---

### Task 4: Click v2 right pod (§5.3)

**Files:**
- Create: `Core/Sources/BridgeCore/ClickDecoder.swift`
- Modify: `Wire.swift` (varint decode, protobuf key walk), `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/ClickTests.swift`

**Interfaces:**
- Consumes: `Devices` `ready(.click, id)` and `lost(.click)` (Task 2); `BridgeCore.shift(up:at:)` (Task 3).
- Produces (internal, `Wire.swift`, reused by Task 7):
  ```swift
  static func varint(_ value: UInt64) -> [UInt8]
  static func zigzag(_ value: Int32) -> UInt32
  /// Each top-level protobuf field: (number, wireType, value). Varints come as .varint(UInt64),
  /// length-delimited as .bytes([UInt8]). Returns nil for a truncated or unknown wire type.
  static func protoFields(_ bytes: ArraySlice<UInt8>) -> [(number: Int, value: ProtoValue)]?
  enum ProtoValue: Equatable { case varint(UInt64), bytes([UInt8]), fixed32, fixed64 }
  ```
- Produces (internal): `struct ClickDecoder { mutating func reset(); mutating func decode(_ frame: [UInt8]) -> [Bool] }`. The result lists Shifts, `true` = up.

- [ ] **Step 1: Write the failing tests** (suite `"§5.3 Zwift Click"`; `idle = [0x23,0x08,0xFF,0xFF,0xFF,0xFF,0x0F]`, `plus = [0x23,0x08,0xFF,0xDF,0xFF,0xFF,0x0F]`, `bee = [0x23,0x08,0xDF,0xFF,0xFF,0xFF,0x0F]`; frames go in as `.valueChanged(clickID, characteristic: ZwiftGATT.async, …)`):
  - `handshake`: `connectClick()` writes exactly `[[0x52,0x69,0x64,0x65,0x4F,0x6E,0x02,0x03]]` to `ZwiftGATT.syncRX` with `withResponse: false`, and reads `2A26`.
  - `firstFrameOnlySetsState`: first frame `plus` → gear 12.
  - `pressShiftsOnce`: `idle`, `plus` → 13; `plus` again → 13; `idle` → 13; `bee` → 12.
  - `otherFieldsSkipped`: `idle`, then `[0x23, 0x18, 0x05, 0x08, 0xFF, 0xDF, 0xFF, 0xFF, 0x0F]` (field 3 first) → 13.
  - `otherTypesIgnored`: `idle`, `[0x19, 0x10, 0x50]`, then `plus` → 13. The battery frame does nothing.
  - `reconnectResetsState`: `idle`, `reconnect(.click)` (the handshake is written again), `plus` → 12 (first frame), `idle`, `plus` → 13.
  - `onlyAsyncShifts`: `plus` on `ZwiftGATT.syncTX` after `idle` on async → 12.
  - `malformedFrames` (Review Focus 2): `idle`, then `[0x23]`, `[0x23, 0x08, 0xFF]` and `[]` → no crash, gear 12. Then `plus` → 13.

- [ ] **Step 2: Run** `--filter ClickTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the decoder by the five rules of §5.3 (masks `0x1000` up and `0x0020` down; a cleared bit means pressed), the handshake write on `ready(.click, id)`, and `reset()` on every `ready`.
- [ ] **Step 4: Run** all tests and lint. Expected: PASS.
- [ ] **Step 5: Commit** `"Core: Click v2 right pod handshake and decoder (§5.3)"`

---

### Task 5: Di2 through D-FLY (§5.4)

**Files:**
- Create: `Core/Sources/BridgeCore/Di2Decoder.swift`
- Modify: `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/Di2Tests.swift`

**Interfaces:**
- Consumes: `ready(.di2, id)` (Task 2) and `shift(up:at:)` (Task 3).
- Produces (internal): `struct Di2Decoder { mutating func reset(); mutating func decode(_ indication: [UInt8]) -> [Bool] }`. Channel to Shift: Ch.1 down, Ch.2 up, Ch.3 up, Ch.4 down. Every indication logs its raw bytes as a `.log` line (§5.4 rule 6), even when it gives no Shift.

- [ ] **Step 1: Write the failing tests** (suite `"§5.4 Di2"`). One test, `workedExamples`, feeds the §5.4 examples in order on one link after `connectDi2()` and checks the gear after each one:

```swift
let steps: [([UInt8], Int)] = [
    ([0x20, 0xF0, 0x11, 0xF0, 0xF0], 13),  // A: counter 0x20 carries a Ch.2 short press → up
    ([0x21, 0xF0, 0x11, 0xF0, 0x11], 12),  // A: Ch.4 short → down
    ([0x22, 0xF0, 0x11, 0xF0, 0x12], 11),  // A: Ch.4 again → down
    ([0x23, 0xF0, 0x22, 0xF0, 0x12], 12),  // B: Ch.2 long → up, held
    ([0x24, 0xF0, 0x12, 0xF0, 0x12], 12),  // B: still held → none
    ([0x25, 0xF0, 0x02, 0xF0, 0x12], 12),  // B: released → none
    ([0x26, 0xF0, 0x02, 0xF0, 0x13], 11),  // C: Ch.4 short → down
    ([0x27, 0xF0, 0x02, 0xF0, 0x44], 10)   // C: Ch.4 quick repeat → down
]
```

Then `reconnect(.di2)` and `[0xFF, 0xF0, 0x02, 0xF0, 0x45]` → still 10 (example D).

Also:
- `ch3Up`: first indication `[0x30, 0xF0, 0xF0, 0xF0, 0xF0]` (a baseline: its counter isn't `0x20`), then `[0x31, 0xF0, 0xF0, 0x11, 0xF0]` → 13.
- `idleNibbleNoShift`: baseline `[0x30, 0x11, 0xF0, 0xF0, 0xF0]`, then `[0x31, 0xF1, 0xF0, 0xF0, 0xF0]` → 12.
- `shortIndication` (Review Focus 2): `[0x20, 0xF0]` and `[]` → no crash, gear 12, and the decoder state is unchanged.

- [ ] **Step 2: Run** `--filter Di2Tests`. Expected: FAIL.
- [ ] **Step 3: Implement** the decoder by rules 1–7 of §5.4. Ignore indications shorter than 5 bytes.
- [ ] **Step 4: Run** all tests and lint. Expected: PASS.
- [ ] **Step 5: Commit** `"Core: Di2 D-FLY decoder (§5.4)"`

---

### Task 6: Ride data from the Hub (§4.6, §5.2 Indoor Bike Data)

**Files:**
- Create: `Core/Sources/BridgeCore/HubMessages.swift`
- Modify: `VirtualTrainer.swift` (`mutating func update(_ data: RideData)`), `BridgeCore.swift`, `Wire.swift` (`uint16(_:at:)`)
- Test: `Core/Tests/BridgeCoreTests/RideDataTests.swift`

**Interfaces:**
- Produces (internal, `HubMessages.swift`): `enum HubIndoorBikeData { static func parse(_ frame: [UInt8]) -> RideData? }`. It walks the flags in field order with these widths: speed 2 (when bit 0 is clear), bit 1: 2, bit 2: 2, bit 3: 2, bit 4: 3, bit 5: 2, bit 6: 2, bit 7: 2, bit 8: 5, bit 9: 1, bit 10: 1, bit 11: 2, bit 12: 2. It returns `nil` if the frame is shorter than its flags need. A field the frame lacks keeps its latest value.
- On `lost(.hub)`, ride data goes back to zeros.

- [ ] **Step 1: Write the failing tests** (suite `"§4.6 Ride data"`, appended to `RideDataTests.swift`). Subscribe `appA` to `indoorBikeData` after `connectHub()`, then send `.valueChanged(hubID, characteristic: "2AD2", …)` and read the next frame from `ride(for: 1000).notifications(on: indoorBikeData).last`:
  - `hubFrame0264`: `[0x64,0x02,0x38,0x09,0x4C,0x00,0x14,0x00,0x78,0x00,0x00]` → `[0x44,0x00,0x38,0x09,0x4C,0x00,0x78,0x00]` (23.60 km/h, 38 rpm, 120 W).
  - `hubFrame02FE`: `[0xFE,0x02, 0xEA,0x0B, 0x00,0x00, 0xB4,0x00, 0x00,0x00, 0x00,0x00,0x00, 0x14,0x00, 0xC8,0x00, 0x00,0x00, 0x00]` → `[0x44,0x00,0xEA,0x0B,0xB4,0x00,0xC8,0x00]`.
  - `skippedFieldsCountTowardLength`: flags `44 01` (bits 2, 6 and 8) need 13 bytes. 13 bytes are accepted; the same frame cut to 10 bytes is dropped.
  - `shortFrameDropped` (Review Focus 2): after the `0264` frame, `[0x64,0x02,0x38,0x09]` → the frame is unchanged.
  - `zerosWhenHubLost`: after the `0264` frame, `.disconnected(hubID)` → `[0x44,0,0,0,0,0,0,0]`.

- [ ] **Step 2: Run** `--filter RideDataTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the parser and the routing (`valueChanged` from the Hub on `2AD2`).
- [ ] **Step 4: Run** all tests and lint. Expected: PASS.
- [ ] **Step 5: Commit** `"Core: ride data from the Hub to the Virtual Trainer (§4.6)"`

---

### Task 7: Control path and connect sequence (§4.2, §5.2)

**Files:**
- Create: `Core/Sources/BridgeCore/HubLink.swift`
- Modify: `HubMessages.swift`, `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/HubTests.swift`

**Interfaces:**
- Consumes: `Devices` events (Task 2), `Wire.varint` and `Wire.zigzag` (Task 4), `VirtualGear.ratio` (Task 3), `ControlMode.kept`, `Kept.weights`.
- Produces (internal, `HubMessages.swift`):
  ```swift
  enum NativeMessage {
      static let handshake: [UInt8] = [0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x01]
      static let initMessage: [UInt8] = [0x41, 0x08, 0x05]
      static let flatGrade: [UInt8] = [0x04, 0x22, 0x02, 0x10, 0x00]
      static let readBackRequest: [UInt8] = [0x00, 0x08, 0x88, 0x04]
      static func gear(_ ratio: UInt32) -> [UInt8]                          // 04 2A <len> 10 <varint>
      static func physical(_ ratio: UInt32, _ weights: Weights) -> [UInt8]  // 04 2A <len> 10 <ratio> 20 <bike> 28 <rider>
      static func grade(from simulation: Simulation) -> [UInt8]             // 04 22 <len> 08 <zz wind/10> 10 <zz grade> 18 <cw×100> 20 <crr×10>
  }
  enum FTMSWrite {
      static func targetPower(_ watts: Int16) -> [UInt8]          // 05 <SINT16>
      static func simulation(_ simulation: Simulation) -> [UInt8] // 11 + simulation.bytes
      static let requestControl: [UInt8] = [0x00]
  }
  ```
  Wind ÷ 10 rounds half away from zero.
- Produces (internal, `HubLink.swift`): `struct HubLink`, with state `missing`, `connecting(DeviceID)`, `native(DeviceID)` or `gearsOff(DeviceID, reason: String)`, and
  `mutating func ready(id:, services:, firmware: String?, ratio: UInt32, weights: Weights, kept: Command) -> [Output]`. It picks the path, sends the sequence, and sets `Screen.path`. Native writes go to `ZwiftGATT.syncRX` with `withResponse: false`; FTMS writes go to `HubGATT.controlPoint` with `withResponse: true`.
- Path rule: native when `services` contains `ZwiftGATT.service` and the firmware is 5.2.0 or later, comparing parts as integers with missing parts as 0. Reasons: `"no Zwift service"`, `"firmware <x> is older than 5.2.0"`, `"firmware unreadable"` (missing, empty, or any part not an integer).
- Native sequence: handshake, init, flatGrade, `physical(ratio, weights)`, then the kept command (`grade(from:)` for SIM, `FTMSWrite.targetPower` for ERG). Gears off sends only the kept command as FTMS (`FTMSWrite.simulation` for SIM, `targetPower` for ERG).
- `BridgeCore.shift` drops a Shift while the path is gears off, with the log line `"Gears off: Shift ignored"`.

- [ ] **Step 1: Write the failing tests** (suite `"§4.2 Control path and connect sequence"`; `syncRX = ZwiftGATT.syncRX`, `hubCP = HubGATT.controlPoint`):

```swift
@Test("Native: the five-step sequence, flat road kept")   // §5.2 connect sequence
func nativeSequence() {
    var session = Session.launched()
    let out = session.connectHub()
    #expect(out.deviceWrites == [
        .write(hubID, characteristic: syncRX, [0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x01], withResponse: false),
        .write(hubID, characteristic: syncRX, [0x41, 0x08, 0x05], withResponse: false),
        .write(hubID, characteristic: syncRX, [0x04, 0x22, 0x02, 0x10, 0x00], withResponse: false),
        .write(hubID, characteristic: syncRX, [0x04, 0x2A, 0x0A, 0x10, 0xC0, 0xBB, 0x01, 0x20, 0xBE, 0x06, 0x28, 0xCC, 0x3A], withResponse: false),
        .write(hubID, characteristic: syncRX, [0x04, 0x22, 0x0A, 0x08, 0x00, 0x10, 0x00, 0x18, 0xEC, 0x27, 0x20, 0x90, 0x03], withResponse: false)
    ])
    #expect(session.screen?.path == .native)
}
```

Also:
- `keptErgAtConnect`: an app writes `05 C8 00` before the Hub connects. The last write is `.write(hubID, characteristic: hubCP, [0x05, 0xC8, 0x00], withResponse: true)`.
- `keptSimAtConnect`: `11 00 00 F4 01 28 33` before connect → the last write is `04 22 0B 08 00 10 E8 07 18 EC 27 20 90 03` on syncRX.
- `weightsFromKept`: `Kept(weights: Weights(riderKgX100: 8500, bikeKgX100: 831))` → PhysicalParam `04 2A 0A 10 C0 BB 01 20 BF 06 28 B4 42`.
- `gearSurvivesReconnect`: two taps up with no Hub, then `connectHub()` → PhysicalParam `04 2A 0A 10 A8 DC 01 20 BE 06 28 CC 3A`. After `reconnect(.hub)`, the whole sequence goes out again.
- `gearsOffWithoutZwiftService` (Review Focus 1): `connectHub(zwiftService: false)` → `deviceWrites == [.write(hubID, characteristic: hubCP, [0x11, 0x00, 0x00, 0x00, 0x00, 0x28, 0x33], withResponse: true)]`, `path == .gearsOff(reason: "no Zwift service")`. A tap leaves gear 12 and logs `"Gears off: Shift ignored"`.
- `firmwareVariants` (Review Focus 3), parametrised over `(firmware, path)`: `("5.2.2", .native)`, `("5.2.2\u{0}", .native)`, `("5.10.0", .native)`, `("5.2", .native)`, `("5.1.9", .gearsOff(reason: "firmware 5.1.9 is older than 5.2.0"))`, `("v5.2.2", .gearsOff(reason: "firmware unreadable"))`, `("", .gearsOff(reason: "firmware unreadable"))`.
- `noDeviceInformation`: `connectHub(firmware: nil)` → gears off, `"firmware unreadable"`, decided at `servicesFound`.
- `windAndNegativeGrade`: kept `11 18 FC 06 FF 28 33` → `04 22 0C 08 C7 01 10 F3 03 18 EC 27 20 90 03`.

- [ ] **Step 2: Run** `--filter HubTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `NativeMessage`, `FTMSWrite` and `HubLink.ready`. Route the Hub's `ready`/`firmware` events: decide once both the services and the firmware (or its absence) are known. On `lost(.hub)`, set the state back to `connecting`/`missing` and `Screen.path = nil`.
- [ ] **Step 4: Run** all tests and lint. Expected: PASS.
- [ ] **Step 5: Commit** `"Core: Hub control path and native connect sequence (§4.2)"`

---

### Task 8: Control Mode drives the Hub (§4.4)

**Files:**
- Modify: `VirtualTrainer.swift`, `HubLink.swift`, `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/HubTests.swift` (new suite `"§4.4 Control Mode to the Hub"`)

**Interfaces:**
- Produces (internal): `enum HubAction: Equatable { case flatRoad, erg(Int16), sim(Simulation) }`. `VirtualTrainer.write` returns `(outputs: [Output], action: HubAction?)`:
  - `0x01`, `0x08` and `0x05` ≤ 0 give `.flatRoad`;
  - `0x05` > 0 gives `.erg(capped)`, and `0x11` gives `.sim`;
  - `0x07` after a Stop gives the saved command as `.erg` or `.sim`;
  - `0x00`, `0x04`, invalid writes and `0x07` when not stopped give `nil`.
  An External App leaving gives `.flatRoad`.
- `HubLink.send(_ action: HubAction, ratio: UInt32, weights: Weights) -> [Output]`:
  - **Native:** `.sim` sends `grade(from:)`, followed by `gear(ratio)` when the last action was ERG. `.erg` sends `targetPower` to `hubCP`. `.flatRoad` sends `flatGrade`, then `gear(ratio)`.
  - **Gears off:** `.sim` → `FTMSWrite.simulation`, `.erg` → `targetPower`, `.flatRoad` → `FTMSWrite.simulation(.flatRoad)`.
  - **Missing or connecting:** nothing.
- Control Not Permitted: `HubLink` remembers the last FTMS command it wrote. A Hub `valueChanged` on `2AD9` of `80 <op> 05` for that op sends `00`, then the command once more. A second `05`, or any other result except `01`, sets `Screen.hubProblem` to `"Hub refused <op hex>: Control Not Permitted"` or `"Hub refused <op hex>: result <rc hex>"` and writes a log line. `80 <op> 01` clears it. `80 00 01` is ignored.

- [ ] **Step 1: Write the failing tests.** Start from `Session.withApp()` plus `connectHub()`, and check `write(…).deviceWrites`. Native:
  - `simForwardedAsGrade`: `11 00 00 F4 01 28 33` → `[syncRX 04 22 0B 08 00 10 E8 07 18 EC 27 20 90 03]`.
  - `repeatedSimForwarded`: the same write twice → two identical grade writes.
  - `ergOverFTMS`: `05 96 00` → `[hubCP 05 96 00 withResponse]`. `05 DC 05` → `[hubCP 05 E8 03]`.
  - `ergToSim`: `05 96 00`, then `11 00 00 F4 01 28 33` → grade, then `04 2A 04 10 C0 BB 01`.
  - `flatRoadEvents`, parametrised over `[0x05, 0x00, 0x00]`, `[0x01]` and `[0x08, 0x01]` → `[04 22 02 10 00, 04 2A 04 10 C0 BB 01]` on syncRX.
  - `resumeAfterStop`: `05 96 00`, `08 01`, `07` → the last write is `05 96 00`. `07` again (not stopped) → no writes.
  - `neverForwarded`: `00` and `04 0A` → no device writes.
  - `appLeaves`: `unsubscribe(appA, from: controlPoint)` → flat-road grade, then gear.
  - Gears off (`connectHub(zwiftService: false)`): `simForwardedUnchanged`, `11 00 00 F4 01 28 33` → `[hubCP 11 00 00 F4 01 28 33]`. `05 00 00` → `[hubCP 11 00 00 00 00 28 33]`.
  - `hubMissingSendsNothing`: no Hub, `11 …` → no device writes, and the reply is still `80 11 01`.
  - `controlNotPermittedRetry`: native, `05 96 00`, then `.valueChanged(hubID, characteristic: "2AD9", [0x80, 0x05, 0x05])` → `[hubCP 00, hubCP 05 96 00]`. The same reply again → no writes, `hubProblem == "Hub refused 05: Control Not Permitted"`, and no `.reply` to the app.
  - `otherRefusal`: `[0x80, 0x05, 0x04]` → no writes, `hubProblem == "Hub refused 05: result 04"`. Then `[0x80, 0x05, 0x01]` → `hubProblem == nil`.
  - `gearsOffRetry`: gears off, `11 …`, then `[0x80, 0x11, 0x05]` → `[hubCP 00, hubCP 11 …]`.

- [ ] **Step 2: Run** `--filter HubTests`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** `HubAction`, the `write` change and `HubLink.send`. Route a Hub `2AD9` `valueChanged` to the retry rule, and send `.flatRoad` when the External App leaves.
- [ ] **Step 4: Run** all tests and lint. Expected: PASS (step-1 tests unchanged).
- [ ] **Step 5: Commit** `"Core: External App commands drive the Hub (§4.4)"`

---

### Task 9: Shifts and weights to the Hub: the 100 ms limit and read-back (§4.3, §5.2)

**Files:**
- Modify: `HubLink.swift`, `HubMessages.swift`, `BridgeCore.swift`
- Test: `Core/Tests/BridgeCoreTests/HubTests.swift` (suite `"§4.3 Gear writes"`), `GearTests.swift`

**Interfaces:**
- `HubLink.shifted(ratio: UInt32, at now: Int64) -> [Output]`:
  - In SIM on the native path, it writes `gear(ratio)` at once if no gear write went out in the last 100 ms; otherwise it holds the ratio.
  - `HubLink.tick(at now: Int64) -> [Output]` sends a held ratio once 100 ms have passed since the last gear write. Once 100 ms pass with nothing held, it sends `readBackRequest` once.
  - In ERG, gears off, or with the Hub missing, it sends nothing.
  - Gear messages sent by `send` (flat road, ERG→SIM) count as gear writes: they clear any held ratio and arm the read-back.
- `enum ReadBackReply { static func ratio(_ frame: [UInt8]) -> UInt32? }`: `3C`, then field 1 = 520, field 2 → field 1 → field 8. It returns `nil` for anything else. It is accepted on `ZwiftGATT.syncTX` and `ZwiftGATT.async`. It sets `Screen.readBack` and logs `"gear read-back matches 3.03"` or `"gear read-back differs: sent 3.03, Hub has 2.61"` (ratio ÷ 10000 with two decimals, done with integer arithmetic).
- `HubLink.weightsChanged(_ weights: Weights, ratio: UInt32) -> [Output]`: in SIM on the native path, it writes `physical(ratio, weights)` at once. In ERG it marks the weights pending, and the next `.sim` or `.flatRoad` sends `physical` instead of the bare gear after its grade. Gears off or missing: nothing; the next connect uses the new `Kept.weights`.
- `lost(.hub)` drops any held ratio, the read-back and pending weights.

- [ ] **Step 1: Write the failing tests**:
  - `gearTable`, parametrised over the 24 rows of §5.2 `(gear, bytes)`, for example `(1, [0x04,0x2A,0x03,0x10,0xCC,0x3A])`, `(8, [0x04,0x2A,0x04,0x10,0xA0,0x83,0x01])`, `(13, [0x04,0x2A,0x04,0x10,0xF4,0xCB,0x01])`, `(24, [0x04,0x2A,0x04,0x10,0xF4,0xAC,0x03])`. Copy all 24 from the table. Native Hub, flat road: tap from 12 toward the gear with `send(.tapped(up:), after: 100)`; the last syncRX write equals `bytes`.
  - `burstCollapses`: tap up at +0 → one write, gear 13. Taps at +30 and +60 → no writes. A tick at +100 → one write, `04 2A 04 10 DC EC 01` (gear 15). A tick at +200 → `[0x00, 0x08, 0x88, 0x04]`. A tick at +300 → nothing.
  - `readBackMatches`: then `.valueChanged(hubID, characteristic: ZwiftGATT.syncTX, [0x3C,0x08,0x88,0x04,0x12,0x06,0x0A,0x04,0x40,0xDC,0xEC,0x01])` → `readBack == .matches(30300)`, log `"gear read-back matches 3.03"`. The same reply on `ZwiftGATT.async` is accepted too.
  - `readBackDiffers`: a reply ending `0x40,0xF4,0xCB,0x01` → `.differs(sent: 30300, got: 26100)`.
  - `readBackGarbage` (Review Focus 2): `[0x3C, 0x08]`, `[0x3C, 0x08, 0x01]` (a different DataId) and `[0x3C]` → `readBack` unchanged, no crash.
  - `ergShiftsScreenOnly`: `05 96 00`, tap up → gear 13, no device writes. Then `11 00 00 F4 01 28 33` → the grade, then `04 2A 04 10 F4 CB 01`.
  - `weightsInSim`: `.weightsChanged(Weights(riderKgX100: 8500, bikeKgX100: 831))` → `[syncRX 04 2A 0A 10 C0 BB 01 20 BF 06 28 B4 42]`.
  - `weightsHeldInErg`: `05 96 00`, then a weight change → nothing. Then `11 …` → the grade, then that PhysicalParam.
  - `disconnectCancelsPendingGear` (Review Focus 4): tap at +0, tap at +30, `.disconnected(hubID)` at +50, ticks to +300 → no device writes. `reconnect(.hub)` → the PhysicalParam carries gear 14 (`A8 DC 01`).
  - `twoShiftersOneBurst` (Review Focus 5): Click and Di2 connected (baselines sent), Hub native. A Click `plus` press at +0 → one write, gear 13. A Di2 Ch.2 press at +20 → no write. A tick at +100 → one write, gear 14.

- [ ] **Step 2: Run** `--filter HubTests`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the limiter, read-back, weights and `lost` cleanup. `BridgeCore.shift` calls `hub.shifted` after a successful gear change; `BridgeCore` calls `hub.tick` from `.tick`.
- [ ] **Step 4: Run** all tests and lint. Expected: PASS.
- [ ] **Step 5: Commit** `"Core: gear writes, read-back and weights to the Hub (§4.3)"`

---

### Task 10: The central side of the app

**Files:**
- Create: `App/Central.swift`
- Modify: `App/Peripheral.swift`, `App/Bridge.swift`

**Interfaces:**
- Consumes: Task 1's `Output` cases and `DeviceKind.subscriptions`.
- Produces: `final class Central: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate` with
  `init(onInput: @escaping @MainActor (Input) -> Void, onNote: @escaping @MainActor (String) -> Void, onState: @escaping @MainActor (Bool) -> Void)`,
  `var isPoweredOn: Bool` and `func carryOut(_ output: Output)` (handling `scan`, `connect`, `cancel`, `discoverAndSubscribe`, `read` and `write`). `CBCentralManager(delegate: self, queue: nil)`: the main queue, as in `Peripheral`.
- `Peripheral.init` gains `onState: @escaping @MainActor (Bool) -> Void`, and its state callback calls that instead of `input(.bluetooth…)`.

App-layer rules (§3.1; these carry out outputs and decide nothing):
- **scan:** `scanForPeripherals(withServices: nil)` while the core wants a scan **or** a `connect` ID is unresolved. `stopScan` otherwise.
- **discovered:** feed `.discovered(id, name: adv[LocalName] ?? peripheral.name, services: adv ServiceUUIDs (+ overflow) uuidStrings, manufacturerData: bytes)`. Keep every `CBPeripheral` you connect in a dictionary by ID, because CoreBluetooth doesn't retain them. Every discovered peripheral whose ID is unresolved gets connected.
- **connect(id):** `retrievePeripherals(withIdentifiers:)`, then `connect`. If iOS doesn't return it, mark it unresolved and scan.
- **cancel(id):** `cancelPeripheralConnection`, and remove it from the unresolved set.
- **didConnect** → `.connected`. **didDisconnect** and **didFailToConnect** → `.disconnected`, clearing that peripheral's write queue and pending reads.
- **discoverAndSubscribe(id, kind):**
  1. `discoverServices(nil)`, then `discoverCharacteristics(nil, for:)` on every service.
  2. When all have answered, `setNotifyValue(true)` on each characteristic whose `uuid.uuidString` is in `kind.subscriptions`.
  3. When every one of those has answered `didUpdateNotificationStateFor` (errors become a note), feed `.servicesFound(id, all service uuidStrings)`.
  4. If no subscribable characteristic exists, feed it straight away.
- **read(id, char):** `readValue` on that characteristic, remembering `(id, char)` as a pending read. If the characteristic is missing, or the read fails, feed `.valueRead(id, char, [])`.
- **didUpdateValueFor:** a pending read → `.valueRead`. Otherwise → `.valueChanged`.
- **write:** one FIFO per peripheral.
  - Drain from the head: a `withResponse` item goes out at once with `.withResponse`. A `noResponse` item goes out only while `canSendWriteWithoutResponse`; otherwise stop.
  - `peripheralIsReady(toSendWriteWithoutResponse:)` drains again.
  - A write to a characteristic that isn't found becomes a note.
- **Bridge:** feed `.bluetooth(isOn: central.isPoweredOn && peripheral.isPoweredOn)` whenever that combined value changes, and `true` again on coming to the foreground when both are on. Route `scan`/`connect`/`cancel`/`discoverAndSubscribe`/`read`/`write` to `central`, and the Virtual Trainer outputs to `peripheral`. `remember` is handled in Task 11.

- [ ] **Step 1: Write `Central.swift`** by the rules above, with a doc comment per section in the style of `Peripheral.swift`.
- [ ] **Step 2: Change `Peripheral` and `Bridge`** as described.
- [ ] **Step 3: Verify the build.** Run the app build command from Global Constraints. Expected: `** BUILD SUCCEEDED **` with no warnings. Then `~/.local/bin/swiftlint --strict`: no violations.
- [ ] **Step 4: Commit** `"App: central for the Hub, Click and Di2"`

---

### Task 11: Settings and the ride screen (§4.7, §4.8)

**Files:**
- Create: `App/Settings.swift`, `App/SettingsView.swift`
- Modify: `App/RideView.swift`, `App/Bridge.swift`, `App/VirtualCogApp.swift`, `App/LogFile.swift`

**Interfaces:**
- `final class Settings: ObservableObject`: `UserDefaults` keys `riderKgX100`, `bikeKgX100` (default 830), `known.hub`, `known.click` and `known.di2`. `var hasRiderWeight: Bool`, `var kept: Kept` (rider defaults to 7500 until set), `func remember(_ kind: DeviceKind, _ id: DeviceID?)`, `func setWeights(_ weights: Weights)`.
- `Bridge`: `init(settings: Settings)`, `func tap(up: Bool)`, `func setWeights(_: Weights)` (saves, then feeds `.weightsChanged`), `func forget(_: DeviceKind)`. `carryOut(.remember)` → `settings.remember`.
- `LogFile.recentURLs() -> [URL]`: the `ride-*.log` files, newest first.
- **RideView**, top to bottom:
  - the gear in digits about 120 pt tall, monospaced, turning red while `gearFlashing`;
  - full-width − and + buttons at least 88 pt tall, feeding `tap(up:)`;
  - Control Mode, as now;
  - the path row: "Native gears", or "Gears off: <reason>", or "—" while no Hub is connected;
  - read-back: "Gear read-back: matches" or "doesn't match";
  - `hubProblem` in red when set;
  - rows for Hub, Click, Di2 and External App. A device row shows "Searching", "Lost, waiting" or "Connected · <name> · <firmware>"; the Di2's `.waiting` reads "Di2 asleep: press a button".
  - A toolbar gear icon opens Settings.
- **SettingsView:**
  - rider and bike weight in kg with one decimal (stored as kg×100, rounded);
  - a Forget button per kind, disabled when that kind has no Known Device;
  - a "Share log" `ShareLink` per recent file.
  - It is presented as a sheet on launch while `!settings.hasRiderWeight`.

- [ ] **Step 1: Write `Settings.swift` and `LogFile.recentURLs()`.**
- [ ] **Step 2: Write `SettingsView.swift`, and rework `RideView.swift`** to take `screen` plus the `Bridge` actions.
- [ ] **Step 3: Wire them up** in `VirtualCogApp` (`@StateObject` settings, Bridge built with them) and `Bridge` (feed `.started(settings.kept)`).
- [ ] **Step 4: Verify** the app build and SwiftLint. Expected: both clean.
- [ ] **Step 5: Commit** `"App: ride screen with gear and buttons, Settings, Share log"`

---

### Task 12: Full-ride replay, docs, and install

**Files:**
- Modify: `Core/Tests/BridgeCoreTests/ReplayTests.swift`, `docs/SPEC.md` (§3.1 code block and the `Kept`/`Screen` bullets), `README.md`

- [ ] **Step 1: Write the failing test** `fullRideReplays` in `ReplayTests`. A logged ride that uses every input kind:
  - launch with a Known Hub;
  - Bluetooth on, then Hub connect with firmware `5.2.2`, Click discovered and connected, Di2 discovered and connected;
  - an app subscribes, then `05 96 00`, then `11 00 00 F4 01 28 33`;
  - Click and Di2 presses, taps, and a burst with read-back reply;
  - `weightsChanged`, Hub disconnect and reconnect, `forget(.click)`, Bluetooth off and on.

  It must replay to the same OUT lines, using the existing `replayed(_:)` helper.
- [ ] **Step 2: Run** `--filter ReplayTests`. If it fails, the cause is a log format that doesn't round-trip, or a tick rule that changes state silently. Fix it in `LogLine` or the rule, not in the test.
- [ ] **Step 3: Update docs.** In SPEC §3.1, bring the code block in line with the built interface (`Weights`, `Kept`, `DeviceStatus`, `ControlPath`, `ReadBack`, the `Screen` fields). In §7, add one line: "Steps 2–5 were built together (plan `docs/superpowers/plans/2026-12-05-full-bridge.md`); the step lists remain the checklist for rides." In README, change the status to "Status: built; on-device checks in progress (SPEC §7)."
- [ ] **Step 4: Run every check:** Core tests, SwiftLint and the app build. Expected: all green.
- [ ] **Step 5: Commit** `"Full-ride replay test; SPEC §3.1 as built"`
- [ ] **Step 6: Install on the iPhone.**
  1. `xcodebuild -project VirtualCog.xcodeproj -scheme VirtualCog -configuration Debug -destination 'platform=iOS,id=00008140-000660341062201C' -allowProvisioningUpdates build`
  2. `xcrun devicectl device install app --device 26E56243-8253-5F6F-AF36-4B14BC14EE64 <DerivedData>/Build/Products/Debug-iphoneos/VirtualCog.app`
  3. `xcrun devicectl device process launch --device 26E56243-8253-5F6F-AF36-4B14BC14EE64 com.alexeystepanov.virtualcog`

  Expected: the app launches and asks for the rider weight.

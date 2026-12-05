# VirtualCog Bridge: specification

This is the implementation spec for the VirtualCog Bridge. It gathers the decisions on the planning map ([Map: VirtualCog Bridge spec](https://github.com/Alexey-Stp/my_ride_control/issues/1)). Every rule links the ticket that decided it, and every byte table cites its source. Terms are defined in [GLOSSARY.md](../GLOSSARY.md). When the owner says "go" on this spec, implementation starts as a separate effort.

## 1. What the Bridge does

The Bridge is an iPhone app that sits between the bike and a training app:

```
 External App (SYSTM on Windows, MyWhoosh)
        │  Bluetooth, FTMS
        ▼
 ┌───────────────────────────── iPhone ─────────────────────────────┐
 │ Virtual Trainer (FTMS server)                                    │
 │ BridgeCore: Virtual Gear, Control Mode, decoders                 │
 │ Central: Real Trainer, Zwift Click v2 right pod, Di2 (D-FLY)     │
 │ Screen: gear digits, on-screen +/− buttons, device status        │
 └──────────────────────────────────────────────────────────────────┘
        │  Bluetooth: FTMS + Zwift's protocol      │  Bluetooth
        ▼                                          ▼
 Real Trainer: Zwift Hub One + Cog           Shifters: Click, Di2
```

- The External App connects to the **Virtual Trainer** as if it were a smart trainer. It sends ERG targets and SIM grades, and reads power, cadence and speed.
- The **Shifters** change the **Virtual Gear** (1–24, start at 12). The Bridge drives the Hub One's own native gears with it ([How a Virtual Gear changes resistance in each Control Mode](https://github.com/Alexey-Stp/my_ride_control/issues/9)).
- In SIM, grade and gear go to the Hub over Zwift's protocol. In ERG, the power target goes over FTMS, and Shifts take effect at the next SIM command.
- The Virtual Gear is the only gearing. The External App's own shifting (App Shifting) stays off ([MyWhoosh: Bridge gears or MyWhoosh's own shifting?](https://github.com/Alexey-Stp/my_ride_control/issues/13)).

**Constraints.**
- Personal tool: built with Xcode on the owner's Mac and installed by cable.
- iPhone, iOS 17 or later. It runs in the foreground with the screen kept awake.
- Runtime dependencies: Apple frameworks only (CoreBluetooth, SwiftUI). The core uses only the Swift standard library ([Project layout and how to test](https://github.com/Alexey-Stp/my_ride_control/issues/8)).

**Hardware.**
- **Real Trainer:** Zwift Hub One (firmware 5.2.2 or later expected) with the Zwift Cog.
- **Shifters:**
  - Zwift Click v2, right pod only ([Shift mapping and debounce for the Click, Di2 and on-screen buttons](https://github.com/Alexey-Stp/my_ride_control/issues/10));
  - Shimano Ultegra R8100-series Di2 12-speed, through D-FLY on the RD-R8150;
  - the on-screen +/− buttons.

**External Apps, in priority order:**
1. Wahoo SYSTM on a Windows PC.
2. MyWhoosh.
3. Apple TV, best effort: tvOS apps get only 2 Bluetooth connections, and the Virtual Trainer takes one.

The External App runs on another device, never on the same iPhone.

**Out of scope** (full list with reasons on the map):
- App Store distribution and running in the background;
- the Zwift app, Zwift Play, Zwift Ride and other controllers;
- heart rate passthrough;
- the Click v1, the Click v2's left pod, its unlock and its encrypted mode;
- Di2 "button mode" (`0x18FF`) and reading the Di2's real gear;
- iPad and Mac builds;
- feeding an External App's own shifting.

## 2. Project layout

Decided in [Project layout and how to test](https://github.com/Alexey-Stp/my_ride_control/issues/8).

```
GLOSSARY.md, README.md
docs/SPEC.md                   this file
project.yml                    XcodeGen spec, including every Info.plist key
Signing.xcconfig               committed; includes Local.xcconfig if present
Local.xcconfig.example         team ID and bundle prefix (real Local.xcconfig is git-ignored)
Core/Package.swift             BridgeCore, Swift standard library only
Core/Sources/BridgeCore/
Core/Tests/BridgeCoreTests/    Swift Testing, plus Fixtures/ (replayed logs)
App/                           CoreBluetooth, SwiftUI, log file
.github/workflows/ci.yml
scripts/                       CI guards, and fixtures/ for their self-tests
scripts/dev.sh                 everyday commands: run on the iPhone, copy its logs, tests, lint, everything CI runs
.vscode/tasks.json             the same commands as VS Code tasks; extensions.json recommends the Swift extension
.swiftlint.yml                 SwiftLint settings; CI runs it with --strict
.gitattributes                 LF line endings, also in a Windows checkout
```

**Git-ignored:** `*.xcodeproj`, `App/Info.plist` (XcodeGen writes it from `project.yml`), `Local.xcconfig`, `.build/`, `DerivedData/`, `device-logs/` (logs copied from the iPhone) and `.vscode/` apart from `tasks.json` and `extensions.json`.

### 2.1 Xcode project (`project.yml`)
- XcodeGen generates the project. Run `xcodegen generate` on the Mac after each pull. Install XcodeGen once with `brew install xcodegen`.
- One iOS application target, `VirtualCog`, with a deployment target of iOS 17.0. Its sources are `App/`, and it depends on the local package `Core` (product `BridgeCore`). The app target builds in the Swift 5 language mode (`SWIFT_VERSION: 5.0`); `Core` is Swift 6.
- **Info.plist properties**, all set in `project.yml`:

  | Key | Value | Why |
  |---|---|---|
  | `NSBluetoothAlwaysUsageDescription` | "VirtualCog Bridge connects to your trainer and shifters, and acts as a trainer for your training app." | Required for CoreBluetooth |
  | `UIFileSharingEnabled` | `true` | Log files show in Finder |
  | `LSSupportsOpeningDocumentsInPlace` | `true` | Log files show in the Files app |
  | `UILaunchScreen` | `{}` | Standard launch screen |
  | `CFBundleDisplayName` | `VirtualCog` | The name under the icon, where the full name would be cut short |
  | `UIApplicationSceneManifest` | `UIApplicationSupportsMultipleScenes: false` | One window |
  | `UISupportedInterfaceOrientations` | portrait only | The ride screen is laid out for portrait |
  | `UIBackgroundModes` | not set | Running in the background is out of scope |

- **Signing.** `Signing.xcconfig` sets a placeholder `BUNDLE_ID_PREFIX = com.example`, then `#include? "Local.xcconfig"`, which overrides it, then `PRODUCT_BUNDLE_IDENTIFIER = $(BUNDLE_ID_PREFIX).virtualcog`.
  - The owner's `Local.xcconfig` sets `DEVELOPMENT_TEAM` and `BUNDLE_ID_PREFIX`. `Local.xcconfig.example` shows the two lines with placeholder values.
  - The owner signs with a free Apple ID (a Personal Team). That works because the app needs no capabilities or entitlements.
  - CI builds without signing, so the include is optional.
- The screen stays awake: `VirtualCogApp` sets `UIApplication.shared.isIdleTimerDisabled = true` at launch and each time the app comes back on screen.

### 2.2 `Core/Package.swift`
- `swift-tools-version: 6.0`. One library product, `BridgeCore`, and one test target, `BridgeCoreTests`, using Swift Testing.
- Platforms: `.iOS(.v17)` and `.macOS(.v14)`. Linux ignores them.
- No dependencies, and no `import Foundation` anywhere in `Sources/`. Bytes are `[UInt8]`, time is an integer count of milliseconds, and text is `String`.

### 2.3 CI (`.github/workflows/ci.yml`)
- Runs on every pull request and on pushes to `main`. A newer push to the same branch cancels the run in progress. Hosted runners are free for this public repo.
- The pipeline follows the one in the owner's similar_photo_search app.
- **Job `changes`:** if a change touches only `docs/`, `.claude/` or Markdown files at the root, every other job is skipped (`scripts/ci-needs-build.sh`). Skipped jobs count as passed.
- **Job `guards` (ubuntu-latest):**
  - `scripts/check-core-imports.sh`: nothing in `Core/Sources/` imports a module, `Core/Tests/` imports only `Testing` and `BridgeCore`, and `Core/Package.swift` has no package dependencies (§2.2). Linux alone can't catch `import Foundation`, because Foundation exists there too.
  - `scripts/check-no-entitlements.sh`: no entitlements file and no entitlements setting, so the free Apple ID can still sign the app (§2.1).
  - Self-tests: each guard must reject its fixture in `scripts/fixtures/` with the intended message (`scripts/expect-failure.sh`). The docs-only rule has its own self-test.
  - SwiftLint 0.65.1 with `--strict`, so every warning fails.
- **Job `core` (ubuntu-latest, `swift:6.0`):** `swift test --package-path Core -Xswiftc -warnings-as-errors`. Swift 6.0 is the oldest toolchain the package accepts.
- **Job `app` (macos-26, Xcode 26.6):**
  1. `xcodegen generate`
  2. `scripts/check-info-plist.sh App/Info.plist`: the generated plist has `NSBluetoothAlwaysUsageDescription` and `UILaunchScreen`, both file-sharing keys set to `true`, and no `UIBackgroundModes` (§2.1). The lists are in `scripts/required-plist-keys.txt` and `scripts/forbidden-plist-keys.txt`. This check has self-tests too.
  3. `xcodebuild -project VirtualCog.xcodeproj -scheme VirtualCog -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES build`

  Code written on a Windows PC compiles here first.
- No Simulator or UI tests, because CoreBluetooth doesn't work in the iOS Simulator.

## 3. The seam: `BridgeCore`

All rules live in one module with one entry point that takes inputs and returns outputs ([#8](https://github.com/Alexey-Stp/my_ride_control/issues/8)). The app layer turns CoreBluetooth and UI callbacks into inputs, carries out the outputs, and holds no rules of its own. Everything runs on the main queue.

### 3.1 Interface (shape; names may change while building)

```swift
public struct BridgeCore {
    public init()
    /// Feed one input at a monotonic time in milliseconds; get the outputs to carry out, in order.
    public mutating func handle(_ input: Input, at now: Int64) -> [Output]
}

public enum DeviceKind: String { case hub, click, di2 }
public typealias DeviceID = String   // CBPeripheral.identifier.uuidString
public typealias CentralID = String  // CBCentral.identifier.uuidString
public typealias UUIDString = String // "2AD9", "00000002-19CA-4651-86E5-FA29DCDD09D1", …

public struct Weights {                                   // kg × 100, as PhysicalParam sends them (§5.2)
    public var riderKgX100: UInt32
    public var bikeKgX100: UInt32
    public static let defaults: Weights                   // 75.00 kg and 8.30 kg
}

public struct Kept {                                      // what the app keeps between launches (§4.8)
    public var weights: Weights
    public var known: [DeviceKind: DeviceID]
}

public enum Input {
    case started(Kept)                                    // launch: weights and Known Devices (§4.8)
    case bluetooth(isOn: Bool)                            // iPhone radio state; also sent when the app returns to the screen
    case discovered(DeviceID, name: String?, services: [UUIDString], manufacturerData: [UInt8])
    case connected(DeviceID)
    case disconnected(DeviceID)
    case servicesFound(DeviceID, [UUIDString])
    case subscriptionFailed(DeviceID, characteristic: UUIDString)     // a subscription was refused; sent before servicesFound
    case valueRead(DeviceID, characteristic: UUIDString, [UInt8])     // read results, e.g. firmware revision; empty: the read failed
    case valueChanged(DeviceID, characteristic: UUIDString, [UInt8])  // notifications and indications
    case appSubscribed(CentralID, characteristic: UUIDString)
    case appUnsubscribed(CentralID, characteristic: UUIDString)
    case appWrote(CentralID, characteristic: UUIDString, [UInt8])     // Control Point writes
    case tapped(up: Bool)                                 // on-screen +/− button
    case weightsChanged(Weights)
    case forget(DeviceKind)
    case tick                                             // every 100 ms
}

public enum Output {
    case scan(Bool)                                       // start or stop scanning; true restarts a running scan, so every advertiser is reported again
    case connect(DeviceID)                                // a pending connection request (never times out)
    case cancel(DeviceID)
    case discoverAndSubscribe(DeviceID, kind: DeviceKind) // the services and characteristics listed in §5
    case read(DeviceID, characteristic: UUIDString)
    case write(DeviceID, characteristic: UUIDString, [UInt8], withResponse: Bool)
    case publishVirtualTrainer                            // (re)add the FTMS service (§5.1)
    case advertise(Bool)
    case reply(CentralID, [UInt8])                        // Control Point indication to one External App
    case notify(characteristic: UUIDString, [UInt8])      // to every subscribed External App
    case remember(DeviceKind, DeviceID?)                  // save or clear a Known Device
    case screen(Screen)                                   // the whole screen state (§4.7)
    case log(String)                                      // a free-text log line
    case wake(time: Int64)                                // feed one extra tick at this time, so a held gear write goes out on time
}

public enum Command { case erg(watts: Int16), sim(Simulation) }   // the kept command (§4.4)
public enum DeviceStatus { case searching, waiting, connected(name: String?, firmware: String?), subscriptionFailed }
public enum ControlPath { case native, gearsOff(reason: String) }
public enum ReadBack { case matches(UInt32), differs(sent: UInt32, got: UInt32) }  // ratio × 10000

public struct Screen {
    public var bluetoothOn: Bool
    public var externalAppConnected: Bool
    public var command: Command
    public var stopped: Bool                              // the External App stopped or paused the ride
    public var gear: Int                                  // 1–24
    public var gearFlashing: Bool                         // 500 ms after a Shift past gear 1 or 24
    public var hub, click, di2: DeviceStatus
    public var path: ControlPath?                         // nil until a connected Hub's path is picked
    public var readBack: ReadBack?
    public var hubProblem: String?                        // a refusal from the Hub, until it next accepts
}
```

- `Kept` holds the two `Weights` and one optional `DeviceID` per `DeviceKind`. The rider weight is 75 kg until the rider enters theirs.
- `Screen` is a plain value that SwiftUI draws (§4.7): `.waiting` reads "Lost, waiting", or for the Di2 "Di2 asleep: press a button"; `.subscriptionFailed` reads "Couldn't subscribe: leave the app and come back to retry".
- **Rules for the app layer:**
  - Answer every ATT write request on the Control Point with success at once, then feed `appWrote`. Result codes travel in the `reply` indication ([#11](https://github.com/Alexey-Stp/my_ride_control/issues/11)).
  - Turn `connect(id)` into `retrievePeripherals(withIdentifiers:)` plus `connect`. If iOS doesn't know the identifier any more, scan and connect when that identifier is seen.
  - Send `bluetooth(isOn: true)` when the central and peripheral managers both reach `.poweredOn`, and again whenever the app comes back to the foreground.
  - If only the central manager went off, iOS keeps the published service and the External App's subscriptions, which the core dropped at `bluetooth(isOn: false)`. So before `bluetooth(isOn: true)`, feed `appSubscribed` for each subscription iOS still holds.
  - For `discoverAndSubscribe`, feed `subscriptionFailed` for each subscription iOS refuses, then `servicesFound` once every subscription has answered. What a refusal means is the core's call (§4.1 rule 9).
  - On `wake(time:)`, feed one extra `tick` at that time, besides the 100 ms ticks.
  - `reply` and `notify` go through the outbox (§5.1.6).

### 3.2 Files

| `Core/Sources/BridgeCore/` | Holds |
|---|---|
| `BridgeCore.swift` | The entry point; hands each input to its part. Each part's routing is a `BridgeCore` extension in that part's own file |
| `Input.swift`, `Output.swift` | The two enums and their small value types (`Kept`, `Weights`, `Screen`, `DeviceKind`, `DeviceStatus`) |
| `GATT.swift` | The Hub's, the Click's, the Di2's and Device Information's UUIDs; each kind's subscriptions and expected service |
| `Devices.swift` | Known Devices, which advertisement is which device, scanning, reconnecting, refused subscriptions (§4.1) |
| `ClickDecoder.swift` | Click v2 right-pod frames to Shifts, and its handshake (§5.3) |
| `Di2Decoder.swift` | D-FLY indications to Shifts (§5.4) |
| `VirtualGear.swift` | The 24-ratio table, clamping and the end-of-range flash; every Shift goes through it (§4.3) |
| `ControlMode.swift` | The ERG/SIM state machine, the kept command, External App presence (§4.4) |
| `HubLink.swift` | Control path, connect sequence, what goes to the Hub on each path, weights, 100 ms gear limit, read-back, Control Not Permitted retry (§4.2–§4.4) |
| `HubMessages.swift` | The bytes of the native and FTMS messages, the Hub's Indoor Bike Data and its read-back reply (§5.2) |
| `VirtualTrainer.swift` | Control Point parsing and replies, status, advertising rule, the once-a-second ride data (§5.1) |
| `Wire.swift` | Little-endian integers, protobuf varint and zigzag, hex formatting |
| `LogLine.swift` | Writes every input and output as a log line, leaving out ticks that send nothing, and parses lines back for replay (§4.9) |

| `App/` | Holds |
|---|---|
| `VirtualCogApp.swift` | SwiftUI entry; turns the idle timer off whenever the app is on screen |
| `Bridge.swift` | `@MainActor` owner of `BridgeCore`: feeds inputs, carries out outputs, runs the 100 ms tick |
| `Central.swift` | `CBCentralManager` and `CBPeripheral` delegates for the Hub, Click and Di2 |
| `Peripheral.swift` | `CBPeripheralManager` delegate for the Virtual Trainer, with the outbox |
| `LogFile.swift` | One log file per launch in Documents; keeps the 30 newest |
| `Settings.swift` | Rider and bike weight and Known Devices in `UserDefaults` |
| `RideView.swift` | Gear digits, +/− buttons, status rows |
| `SettingsView.swift` | Weights, Forget buttons, log sharing |
| `DeviceKind+Title.swift` | Each device's name, as both views show it |

| `Core/Tests/BridgeCoreTests/` | Holds |
|---|---|
| `ClickTests.swift`, `Di2Tests.swift`, `GearTests.swift`, `GearWriteTests.swift`, `ControlModeTests.swift`, `ControlPointTests.swift`, `VirtualTrainerTests.swift`, `RideDataTests.swift`, `HubTests.swift`, `DeviceTests.swift` | Byte-in, byte-out tests through `handle`, using the tables in §5. The §5.1 tests are in three files: the Control Point (`ControlPointTests`), advertising and subscriptions (`VirtualTrainerTests`), and Indoor Bike Data (`RideDataTests`). `GearWriteTests` holds §4.3's gear writes: the 100 ms limit, read-back and weights |
| `LogLineTests.swift` | The log line format, and parsing lines back (§4.9) |
| `ReplayTests.swift` (+ `Fixtures/*.log` once there are any) | A ride that feeds every input kind is logged as the app logs it, and its inputs, fed to a fresh core, must give the same outputs. Each fixture will be a real ride log, replayed the same way |
| `Support.swift` | `Session`: feeds `handle` with a running clock and keeps the latest screen, so tests read like a ride |

## 4. Behaviour

### 4.1 Devices: finding, remembering, reconnecting
Decided in [Connecting, reconnecting and what the Bridge remembers](https://github.com/Alexey-Stp/my_ride_control/issues/15).

1. **At launch** (`started`), the Bridge:
   - publishes the Virtual Trainer and starts advertising;
   - asks for a pending connection to each Known Device;
   - scans if any kind has no Known Device.
2. **While scanning**, the first advertisement that matches a kind with no Known Device gets a connection request.
   - The app scans with no service filter (it is always in the foreground), and the core decides which device each advertisement is. The ways to recognise each device are in §5.2–§5.4.
   - A Click v1 or a Click v2 left pod is logged and ignored.
3. **On connect:** `discoverAndSubscribe`, then read the firmware revision. Once the device's expected service is found, `remember(kind, id)` makes it the Known Device. Scanning stops when all three kinds are known.
4. **On disconnect:** the status becomes "Lost, waiting", and `connect(id)` is sent again at once. iOS never times out a connection request, so there's no retry timer and no repeated scanning.
5. **Forget** (`forget(kind)`): cancels the connection, sends `remember(kind, nil)` and scans for that kind again. The forgotten device is ignored until Bluetooth is switched off and on, or the next launch, so a second FTMS trainer seen first (a Tacx) isn't picked again. *Decided while building* ([#15](https://github.com/Alexey-Stp/my_ride_control/issues/15) doesn't say how long a Forget lasts): Bluetooth off and on undoes a Forget of the wrong device without quitting the app.
6. **Bluetooth off:** every status becomes "Searching", and the External App counts as gone.
7. **Bluetooth on, or the app back on screen:** the Bridge rebuilds whatever is gone:
   - it publishes the Virtual Trainer again if iOS cleared it (it always does on power-off);
   - it advertises if no External App is subscribed;
   - it sends `connect` for every Known Device that isn't connected, and scans for missing kinds;
   - it ends any hold from rule 9, restarting the scan if that frees a candidate (iOS reports each advertiser once per scan).
8. **Firmware:** the firmware revision of the Hub, the Click and the Di2 is read where offered, then shown and logged. There is no warning. The Hub's Model Number is read too, and only logged (§5.2).
9. **A refused subscription** (`subscriptionFailed`), such as a Di2 whose passkey prompt was cancelled, or a candidate that reports no services at all (its discovery failed): at `servicesFound` the Bridge cancels the connection and holds the device. A candidate that does report services but lacks its kind's service is rejected instead, until Bluetooth goes off. It sends no `connect` to it until the app is back on screen (rule 7), so a refused pairing can't loop. A Known Device's row says "Couldn't subscribe: leave the app and come back to retry"; a candidate isn't remembered, and the scan goes on. *Decided while building*: without its notifications the device can't work, so it mustn't show as Connected.

### 4.2 Control path (Hub)
Decided in [#9](https://github.com/Alexey-Stp/my_ride_control/issues/9) and [Try the Hub One's native gears alongside FTMS](https://github.com/Alexey-Stp/my_ride_control/issues/12).

- The path is picked each time the Hub connects:
  - **Native gears** when the Hub has Zwift's service `00000001-19CA-4651-86E5-FA29DCDD09D1` (or `FC82`, which newer Zwift hardware may use, §5.3) and its firmware revision is 5.2.0 or later.
  - **Gears off** otherwise, including when the firmware revision can't be read. The screen says why.
- **Native gears:** grade and gear go over Zwift's protocol, and ERG goes over FTMS `0x05`. FTMS `0x11` is never written to the Hub. Switching path needs a reconnect, because the Hub latches its control session to the protocol that was live at connect.
- **Gears off:** the External App's FTMS `0x11` and `0x05` are forwarded to the Hub unchanged. Shifts do nothing, and the screen says "Gears off".
- **Native connect sequence**, in order (bytes in §5.2):
  1. `RideOn 02 01`;
  2. init `41 08 05`;
  3. grade 0 %;
  4. one PhysicalParam message with the current Virtual Gear's ratio, the bike weight and the rider weight;
  5. then the kept command (§4.4).

  The Bridge never waits for or depends on the Hub's replies. The rider can warm up and shift on a flat road before the External App sends anything.

### 4.3 Virtual Gear and Shifts
Decided in [#9](https://github.com/Alexey-Stp/my_ride_control/issues/9) and [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10).

- **Gears:** 24 gears using Zwift's ratios (table in §5.2). Every launch starts at gear 12, and the gear survives reconnects within a ride.
- **Shift up** = one gear harder, **Shift down** = one gear easier. A Shift past gear 1 or 24 is dropped (no wrap), and the screen flashes the number for 500 ms.
- **Sources:** Click right pod `+` = up and `B` = down. Di2 Ch.2 and Ch.3 = up, Ch.1 and Ch.4 = down. On-screen + = up and − = down.
- **One Shift per press.** Holding never repeats. Each Shifter drops its own repeats by watching for changes. There's no timed debounce window, and Shifters are never merged. The first report after each connect only sets the starting state, apart from the Di2's `0x20` case (§5.4).
- **Gear writes in SIM, on the native path:**
  - A Shift sends only the new ratio, straight away, with at most one gear write every 100 ms. If a write went out less than 100 ms ago, the latest gear goes out 100 ms after it, and anything in between collapses into it. Each gear write asks the app for a tick at that moment (`wake(time:)`), so the held gear isn't left for the next 100 ms tick.
  - Every message that carries the gear counts toward the limit and gets the read-back: the connect sequence's PhysicalParam, the gear after a flat road's grade or after ERG's first SIM grade, and PhysicalParam for a weight change. Those grades themselves go at once.
  - When a gear write has had no newer gear for 100 ms, the Bridge sends one read-back and logs and shows whether the Hub's ratio matches. It never retries or waits.
- **In ERG:** Shifts change the number on screen only. The new gear goes to the Hub with the next SIM command.
- **Weights:** a weight change while connected sends PhysicalParam again; saving unchanged weights sends nothing. In ERG it is held until the next SIM, because no native message goes out during ERG.

### 4.4 Control Mode state machine
Decided in [#9](https://github.com/Alexey-Stp/my_ride_control/issues/9), [How the Virtual Trainer answers Control Point commands](https://github.com/Alexey-Stp/my_ride_control/issues/11) and [#15](https://github.com/Alexey-Stp/my_ride_control/issues/15).

The core keeps two things:
- the **kept command**, which is ERG at W watts or SIM with grade, wind, Crr and Cw (starting as SIM on a flat road);
- whether the External App **stopped** the ride with `0x08`.

"**Flat road**" means SIM with grade 0 %, wind 0, Crr 0.0040 and Cw 0.51.

| Event | Kept command becomes | Sent to the Hub (native path) | Sent to the Hub (gears off) |
|---|---|---|---|
| Hub connects | unchanged | the connect sequence (§4.2), then the kept command | the kept command as FTMS (a SIM goes as the External App's own `0x11` bytes) |
| `0x11` Simulation | SIM with its values (missing Crr or Cw → 0.0040 or 0.51) | grade message. Coming from ERG: grade, then gear | FTMS `0x11` unchanged |
| `0x05` with W > 0 | ERG at min(W, 1000) | FTMS `0x05` | FTMS `0x05` |
| `0x05` with W ≤ 0 | flat road | grade 0 %, then gear | FTMS `0x11` flat road |
| `0x01` Reset | flat road | as flat road | as flat road |
| `0x08` Stop/Pause | flat road; stopped = true; the command before the Stop is saved | as flat road | as flat road |
| `0x07` Start/Resume | after a Stop: the saved command; stopped = false. Otherwise unchanged | that command | that command (a SIM as the External App's own `0x11` bytes) |
| External App leaves (last subscription gone) | flat road | as flat road | as flat road |
| Shift in SIM | unchanged | gear message (100 ms limit) | nothing |
| Shift in ERG | unchanged | nothing; the gear goes with the next SIM | nothing |
| Hub missing | commands still answered and kept; nothing sent | — | — |

- **ERG to SIM:** the native grade goes first, then the current gear. **SIM to ERG:** FTMS `0x05`.
- A repeated `0x11`, such as SYSTM's re-send about every 31 s, is forwarded every time. The gear travels in its own message, so a repeat never changes the Virtual Gear.
- If the Hub answers a forwarded `0x05` (or, on gears off, a forwarded `0x11`) with Control Not Permitted, the Bridge sends `0x00` (Request Control) once and retries the command. Any other refusal is logged and shown, and the External App isn't told ([#11](https://github.com/Alexey-Stp/my_ride_control/issues/11)).
- Request Control, Reset, Start and Stop are never forwarded to the Hub.
- LEVEL doesn't exist. `0x04` from an External App gets Op Code Not Supported, and nothing is ever sent to the Hub for it ([#9](https://github.com/Alexey-Stp/my_ride_control/issues/9)).

### 4.5 Virtual Trainer: advertising and one External App at a time
Decided in [#11](https://github.com/Alexey-Stp/my_ride_control/issues/11) and [#15](https://github.com/Alexey-Stp/my_ride_control/issues/15). The bytes are in §5.1.

- The Virtual Trainer advertises from launch, whether or not the Hub is connected.
- It stops advertising when an External App subscribes to Control Point indications.
- It advertises again as soon as no External App is subscribed. iOS reports an unsubscribe and has no disconnect callback. That an unsubscribe also arrives when an app simply drops is inferred, and step 1 of the test plan checks it.
- If two apps are connected anyway, both may send commands and the latest wins.
- Every Control Point command is answered at once, only to its sender, without waiting for the Hub.

### 4.6 Ride data to the External App
- Indoor Bike Data is built by the Bridge once a second for every subscribed External App: speed, cadence and power from the Hub's latest frame, or zeros while the Hub is missing ([#11](https://github.com/Alexey-Stp/my_ride_control/issues/11)).
- The fields never change between frames, because MyWhoosh locks onto the fields of the first frame it gets.

### 4.7 The screen
Decided in [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10) and [#15](https://github.com/Alexey-Stp/my_ride_control/issues/15).

- **Ride screen:**
  - the Virtual Gear in large digits, which flash for 500 ms on a Shift past gear 1 or 24;
  - large + and − buttons;
  - the Control Mode (ERG and the watts, or SIM and the grade) and the control path (Native gears or Gears off, with the reason);
  - the last gear read-back: matches, or doesn't;
  - a status row each for the Hub, the Click, the Di2 and the External App:

    | Row | Shows |
    |---|---|
    | Hub, Click, Di2 | Searching, Connected (with firmware), or Lost, waiting. For the Di2: "Di2 asleep: press a button". After a refused subscription (§4.1 rule 9): "Couldn't subscribe: leave the app and come back to retry" |
    | External App | Advertising, or Connected |
- **Settings:**
  - rider weight (asked on first launch) and bike weight (default 8.3 kg). A rider weight outside 20–250 kg or a bike weight outside 1–50 kg is taken as a typo: the field turns red and Done stays off;
  - a Forget button for each Known Device;
  - "Share log" for the current and recent log files.
- No sound, no phone vibration, and no Click vibration (the Click can't vibrate).

### 4.8 Kept between launches
- Rider weight and bike weight, the three Known Devices, and the 30 newest log files ([#15](https://github.com/Alexey-Stp/my_ride_control/issues/15)).
- Nothing else. Every launch starts at gear 12, and the Virtual Trainer's name has no setting.

### 4.9 The BLE log
Decided in [#8](https://github.com/Alexey-Stp/my_ride_control/issues/8).

- One text file per launch in the app's Documents folder, named `ride-YYYYMMDD-HHMMSS.log` from the launch time. It is visible in the Files app and in Finder, and can be sent with "Share log". The 30 newest files are kept.
- **One line per input and per output**, written by `LogLine.swift`. The one exception is a tick that sends nothing: it changed nothing, so it gets no line, and the log isn't ten tick lines a second. Replay relies on this, so any rule that changes state on a tick must also send an output from that tick.
- Each line has the milliseconds, the direction, the case name and its fields, with bytes in hex. A line break in free text, such as a model number or firmware revision, is written as `%0D` or `%0A`, so one output is one line:

  ```
  1234 IN  valueChanged hub 2AD2 44 02 …
  1240 OUT write hub 00000003-19CA-4651-86E5-FA29DCDD09D1 04 2A 04 10 C0 BB 01 noResponse
  1300 OUT log "gear read-back matches 2.40"
  ```

- **Replay:** a test reads a log, feeds its `IN` lines to a fresh `BridgeCore` at their times, and expects the same `OUT` lines.
- The log carries the rider's weight inside the PhysicalParam message. Committing a log to this public repo publishes it.

## 5. Byte tables

Every row cites its source. Each subsection uses the confidence labels of its own research document and explains them at the top. Roughly:
- **Confirmed:** seen in a capture, on hardware or in a specification.
- **Code:** taken from working open-source code.
- **Report:** a user's report.
- **Inferred:** worked out, not observed.
- **Decided:** set by a ticket.

The research documents stay on their `research/*` branches. Hex bytes are written space-separated, and multi-byte FTMS values are little-endian.

### 5.1 Virtual Trainer

The Virtual Trainer is the Bridge's `CBPeripheralManager` GATT server. It publishes one Fitness Machine Service (FTMS) for the External App. All multi-byte values are little-endian (FTMS v1.0 §1.7).

Labels: **Confirmed**, **Reported** and **Inferred** come from the research docs. **Decided** means an issue resolution set it. Where the docs and [#11][vt-i11] differ, #11 wins.

#### Advertisement

| Item | Value | Source |
|---|---|---|
| Keys | Local name and service UUIDs only. iOS rejects any other key (**Confirmed**). | [iOS doc §1][vt-ios-1]; [`startAdvertising`][vt-a1] |
| Service UUIDs | `[0x1826]` only. External Apps find the Virtual Trainer by this UUID (**Inferred**). | [#11][vt-i11]; [iOS doc §1][vt-ios-1] |
| Local name | One fixed name, with no setting for it ([#15][vt-i15]). It starts as `VirtualCog Bridge`, and step 1 of the test plan decides whether to shorten it. iOS 26 has been reported to cut a 17-character name to 6–7 characters (**Confirmed** that reports exist). Windows scans passively, so it may never see a name in the scan response (**Inferred**). Treat the name as cosmetic. | [iOS doc, name][vt-ios-name]; [forum 801718][vt-f6]; [`BluetoothLEScanningMode`][vt-m2] |
| Not sent | FTMS Service Data (mandatory in FTMS §3.1), Manufacturer Data, TX Power, Appearance. MyWhoosh found QZ without Service Data (**Inferred**). SYSTM is untested. | [iOS doc §1][vt-ios-1]; [ext doc §8.7][vt-ext-87]; [FTMS v1.0][vt-ftms] |
| Security | No pairing. No encryption on any characteristic, the Control Point included, although FTMS Table 4.1 lists "Encryption" for it. **Decided**. | [#11][vt-i11]; [iOS doc §5][vt-ios-5]; [FTMS v1.0][vt-ftms] |

When advertising starts and stops is in the rules at the end of this section.

#### GATT table

One primary service: Fitness Machine `0x1826`. Its layout stays the same on every launch, because Windows caches GATT attributes (**Inferred**). A static value is cached by iOS and makes the characteristic read-only. Everything else is `nil` and answered in callbacks (**Confirmed**, [iOS doc, static vs dynamic][vt-ios-static]; [`CBMutableCharacteristic`][vt-a8]).

| UUID | Characteristic | Properties / permissions | Value | Source |
|---|---|---|---|---|
| `0x2ACC` | Fitness Machine Feature | `.read` / `.readable` | Static `02 40 00 00 08 20 00 00`. Machine features: bit 1 Cadence, bit 14 Power Measurement. Target settings: bit 3 Power, bit 13 Indoor Bike Simulation. **Decided**. | [#11][vt-i11]; [ext doc §8.4][vt-ext-84]; [FTMS v1.0][vt-ftms] Tables 4.3, 4.4 |
| `0x2AD2` | Indoor Bike Data | `.notify` / none | `nil`. Built by the Bridge, not forwarded from the Hub. See the frame below. | [#11][vt-i11]; [iOS doc §2][vt-ios-2] |
| `0x2AD3` | Training Status | `.read, .notify` / `.readable` | `nil`, because it can notify. Reads get `00 00`: flags 0, status `00` "Other". Never notified. | [#11][vt-i11]; [iOS doc §2][vt-ios-2]; [ext doc §8.5][vt-ext-85] |
| `0x2AD8` | Supported Power Range | `.read` / `.readable` | Static `00 00 E8 03 01 00`: minimum power SINT16 0 W, maximum power SINT16 1000 W, minimum increment UINT16 1 W (FTMS §4.14). The Hub's own range. Readable before the Hub connects. | [#11][vt-i11]; [ext doc §7][vt-ext-7] |
| `0x2AD9` | Fitness Machine Control Point | `.write, .indicate` / `.writeable` | `nil`. See Control Point below. | [#11][vt-i11]; [iOS doc §2][vt-ios-2]; [ext doc §8.1][vt-ext-81] |
| `0x2ADA` | Fitness Machine Status | `.notify` / none | `nil`. See Fitness Machine Status below. Mandatory once the Control Point exists (FTMS §4.17). | [#11][vt-i11]; [iOS doc §2][vt-ios-2]; [ext doc §8.3][vt-ext-83] |
| `0x2AD6` | Supported Resistance Level Range | left out | Target bit 2 is clear. If the discovery test brings bit 2 back, this returns as `00 00 64 00 01 00`. | [#11][vt-i11]; [ext doc §8.6][vt-ext-86] |
| `0x1818`, `0x1816` | Cycling Power, Cycling Speed and Cadence | left out | Not needed. MyWhoosh ignores Cycling Power when FTMS is present (**Reported**). Nothing shows SYSTM needs them (**Inferred**). The test plan checks SYSTM shows power and cadence from FTMS alone. | [#5][vt-i5]; [ext doc §5][vt-ext-5] |
| `0x180A` | Device Information | not published by the Bridge | #11 is silent, and no External App was seen reading it. iOS may already serve one (unverified); step 1 of the test plan checks with nRF Connect. | [iOS doc §6][vt-ios-6]; [ext doc §5][vt-ext-5] |
| `0x1800`, `0x1801`, others | GAP, GATT, Battery, Current Time, ANCS | iOS's own | Served by iOS, not the Bridge. Apps must not publish them (**Confirmed**). The GAP Device Name is likely the iPhone's name (**Inferred**). | [iOS doc, GAP name][vt-ios-gap]; [Accessory Design Guidelines][vt-a26] §57.14 |

#### Indoor Bike Data frame

Every frame is 8 bytes with the same flags, so MyWhoosh's first-frame lock always sees speed, cadence and power ([ext doc §2][vt-ext-2]). It fits in the default 20-byte payload, so the MTU never matters (**Inferred**, [iOS doc §3][vt-ios-3]).

| Bytes | Field | Type | Unit, resolution | Source |
|---|---|---|---|---|
| 0–1 | Flags `44 00` (`0x0044`): bit 0 More Data = 0, so speed is present; bit 2 cadence; bit 6 power | UINT16 | none | [#11][vt-i11]; [ext doc §8.5][vt-ext-85]; [FTMS v1.0][vt-ftms] §4.9; [GSS][vt-gss] §3.139 |
| 2–3 | Instantaneous Speed | UINT16 | km/h, 0.01 | [ext doc §8.5][vt-ext-85]; [GSS][vt-gss] §3.139 |
| 4–5 | Instantaneous Cadence | UINT16 | rpm, 0.5 | [ext doc §8.5][vt-ext-85]; [GSS][vt-gss] §3.139 |
| 6–7 | Instantaneous Power | SINT16 | W, 1 | [ext doc §8.5][vt-ext-85]; [GSS][vt-gss] §3.139 |

- Example: 30.5 km/h, 90 rpm, 200 W. Speed 3050 = `0x0BEA`. Cadence 90 / 0.5 = 180 = `0xB4`. Power 200 = `0xC8`. Frame: `44 00 EA 0B B4 00 C8 00`.
- Values are the Hub's latest. While the Hub is missing the frame is `44 00 00 00 00 00 00 00` ([#11][vt-i11]).

#### Control Point (`0x2AD9`)

Requests. Byte 0 is the opcode and the parameter follows.

| Op | Name | Parameter after the opcode | Source |
|---|---|---|---|
| `00` | Request Control | none | [ext doc §8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |
| `01` | Reset | none | [ext doc §8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |
| `04` | Set Target Resistance Level | UINT8, unitless, 0.1. Some servers parse SINT16. Not parsed here. | [ext doc §8.6][vt-ext-86]; [FTMS v1.0][vt-ftms] Table 4.15 |
| `05` | Set Target Power | SINT16, W, 1. SYSTM ERG sent `05 31 00` = 49 W (**Confirmed**). | [ext doc §1][vt-ext-1], [§8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |
| `07` | Start or Resume | none | [ext doc §8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |
| `08` | Stop or Pause | UINT8: `01` stop, `02` pause | [ext doc §8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |
| `11` | Set Indoor Bike Simulation Parameters | 6 bytes: wind SINT16, m/s, 0.001; grade SINT16, %, 0.01; Crr UINT8, 0.0001; Cw UINT8, kg/m, 0.01. SYSTM Level sent `11 00 00 32 00 28 3C` = wind 0, grade +0.50 %, Crr 0.0040, Cw 0.60 (**Confirmed**). | [ext doc §1][vt-ext-1], [§8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |
| others | `02`, `03`, `06`, `09`–`10`, `12`–`14` | Not parsed. | [ext doc §8.1][vt-ext-81]; [FTMS v1.0][vt-ftms] Table 4.15 |

Reply rule (**Decided** in [#11][vt-i11]):

- Answer every write at once, locally. Never wait for the Hub. Respond to the first request of the array with `.success`, then indicate `80 <op> <result>` to the writer only (`onSubscribedCentrals: [request.central]`). ([iOS doc, reads and writes][vt-ios-rw]; [`didReceiveWrite`][vt-a6]; [ext doc §8.2][vt-ext-82])
- No ATT errors. Never `0xFE` Procedure Already In Progress, never `0xFD` CCCD Improperly Configured. A writer not subscribed to Control Point indications is accepted, applied and logged, and gets no indication. ([iOS doc, CCCD][vt-ios-cccd])
- Results used: `01` Success, `02` Op Code Not Supported, `03` Invalid Parameter. Never `04` Operation Failed or `05` Control Not Permitted.
- Malformed: a `05` with fewer than 2 parameter bytes, or an `11` with fewer than 4 (wind and grade), gets `80 <op> 03` and nothing is applied. Extra bytes are ignored. A missing Crr becomes 0.0040; a missing Cw becomes 0.51. An `08` without its parameter byte counts as Stop (`01`), and a value other than `01` or `02` also counts as Stop.
- Request Control is not required first and is not tracked per app. This departs from FTMS §4.16.2.1. With two apps, the latest command wins.
- Request Control, Reset, Start and Stop are never sent to the Hub. While the Hub is missing, commands are answered as normal and the latest ERG or SIM command is kept for when it connects.

| Command | Reply | Effect | Source |
|---|---|---|---|
| `00` Request Control | `80 00 01` | None | [#11][vt-i11] |
| `01` Reset | `80 01 01` | SIM on a flat road: grade 0 %, Virtual Gear kept | [#11][vt-i11] |
| `05` Target Power | `80 05 01` | ERG as decided in [#9][vt-i9]. Above 1000 W is capped at 1000 W. 0 W or below is SIM on a flat road. | [#11][vt-i11]; [#9][vt-i9] |
| `07` Start/Resume | `80 07 01`, even when already started | After a Stop: re-apply the External App's last ERG or SIM command. Otherwise none. | [#11][vt-i11] |
| `08` Stop/Pause | `80 08 01` | SIM on a flat road | [#11][vt-i11] |
| `11` Simulation | `80 11 01` | SIM as decided in #9 | [#11][vt-i11]; [#9][vt-i9] |
| `04` Resistance | `80 04 02` | None | [#11][vt-i11]; [#9][vt-i9] |
| Anything else | `80 <op> 02` | None | [#11][vt-i11] |
| Short `05` or `11` | `80 <op> 03` | None | [#11][vt-i11] |

#### Fitness Machine Status (`0x2ADA`)

After each accepted command, the matching status goes to every subscribed app, as the Hub does (**Decided**). FTMS §4.17.1 asks only for the *other* clients; #11 includes the writer.

| After | Status bytes | Source |
|---|---|---|
| Reset | `01` | [#11][vt-i11]; [ext doc §8.3][vt-ext-83]; [FTMS v1.0][vt-ftms] Table 4.26 |
| Start | `04` | [#11][vt-i11]; [ext doc §8.3][vt-ext-83]; [FTMS v1.0][vt-ftms] Table 4.26 |
| Stop / Pause | `02 01` / `02 02` | [#11][vt-i11]; [ext doc §8.3][vt-ext-83]; [FTMS v1.0][vt-ftms] Table 4.26 |
| Target Power | `08 <SINT16 W>`, as applied. So 1500 W gives `08 E8 03` (**Inferred**). A target of 0 W or below, which becomes SIM on a flat road, gives `08 00 00`. | [#11][vt-i11]; [ext doc §8.3][vt-ext-83]; [FTMS v1.0][vt-ftms] Table 4.26 |
| Simulation | `12 <6 bytes>`: wind, grade, Crr, Cw, with any defaults filled in (**Inferred**) | [#11][vt-i11]; [ext doc §8.3][vt-ext-83]; [FTMS v1.0][vt-ftms] Table 4.26 |
| Request Control, or a command answered `02` or `03` | none | [#11][vt-i11] |

#### Outbox and subscription rules

Outbox:

- The peripheral manager runs on the main queue, like everything else ([#8][vt-i8]). The traffic is small: one ride-data frame a second plus occasional replies. The research doc suggested a separate queue ([iOS doc §4][vt-ios-4]); move to one only if the test plan shows late replies.
- Control Point replies wait in their own first-in-first-out queue. They are never merged or dropped, and they go before anything else ([#11][vt-i11]).
- Fitness Machine Status also waits in a first-in-first-out queue, so a Reset's `01` followed by a `12` both arrive. Statuses come only after commands, so the queue stays short.
- Indoor Bike Data has one latest-value slot. A newer frame overwrites an unsent one, and nothing stale is replayed (FTMS §4.18; [iOS doc §3][vt-ios-3]).
- Drain order: Control Point replies, then Status, then Indoor Bike Data.
- Drain loop: send the head item. On `true`, remove it and go on. On `false`, stop until `peripheralManagerIsReady(toUpdateSubscribers:)`, then drain again ([`updateValue`][vt-a3]; [`peripheralManagerIsReady`][vt-a4]).
- `true` means queued, not confirmed. iOS handles indication confirmations and has no callback for them (**Inferred**).
- Control Point replies go to `[request.central]`. Indoor Bike Data and Status go to every subscriber (`nil`).

Subscriptions and advertising:

- On `.poweredOn`, add the service. Start advertising once, after `didAdd` succeeds. This happens from launch, whether or not the Hub is connected ([#11][vt-i11]; [iOS doc §2][vt-ios-2]).
- `didSubscribeTo` on `0x2AD9`: stop advertising. Existing connections survive (**Inferred**) ([#11][vt-i11]; [`didSubscribeTo`][vt-a28]).
- `didUnsubscribeFrom` on `0x2AD9` that leaves its `subscribedCentrals` empty: advertise again. At the same moment, switch to SIM on a flat road and keep the gear ([#11][vt-i11]; [#15][vt-i15]; [`didUnsubscribeFrom`][vt-a29]).
- iOS has no connect or disconnect callback on the peripheral side. An unsubscribe on a drop is **Inferred**. If the test plan shows none, the screen gets an "Advertise again" button ([#15][vt-i15]; [iOS doc, CCCD][vt-ios-cccd]).
- First `didSubscribeTo` on `0x2AD2`: send a frame at once, then one a second while any central is subscribed ([#11][vt-i11]).
- Subscriptions to `0x2AD3` are accepted. Nothing is ever sent on it ([#11][vt-i11]).
- Bluetooth switched off and on, or the Bridge back on screen: add the service again if iOS cleared it (it always does at `.poweredOff`, **Confirmed**), and advertise if no External App is subscribed ([#15][vt-i15]; [state callback][vt-a10]).

[vt-i8]: https://github.com/Alexey-Stp/my_ride_control/issues/8

[vt-i5]: https://github.com/Alexey-Stp/my_ride_control/issues/5
[vt-i9]: https://github.com/Alexey-Stp/my_ride_control/issues/9
[vt-i11]: https://github.com/Alexey-Stp/my_ride_control/issues/11
[vt-i15]: https://github.com/Alexey-Stp/my_ride_control/issues/15
[vt-ios-1]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#1-advertising
[vt-ios-name]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#where-the-name-actually-ends-up
[vt-ios-gap]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#which-name-windows-and-tvos-show
[vt-ios-2]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#2-setting-up-the-ftms-characteristics
[vt-ios-static]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#static-vs-dynamic-values-confirmed
[vt-ios-cccd]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#cccd-and-subscriptions
[vt-ios-rw]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#answering-reads-and-writes-confirmed
[vt-ios-3]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#3-sending-notifications-and-indications
[vt-ios-4]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#4-central-and-peripheral-in-one-app
[vt-ios-5]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#5-windows-and-pairing
[vt-ios-6]: https://github.com/Alexey-Stp/my_ride_control/blob/research/ios-ftms-peripheral/docs/research/ios-ftms-peripheral.md#6-gotchas-the-spec-must-handle
[vt-ext-1]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#1-control-point-opcodes-by-app-and-mode
[vt-ext-2]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#2-connection-sequence
[vt-ext-5]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#5-cycling-power-0x1818-and-cycling-speed-and-cadence-0x1816
[vt-ext-7]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#7-what-the-virtual-trainer-should-advertise-inferred-proposal-for-11
[vt-ext-81]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#81-control-point-0x2ad9-opcodes-table-415
[vt-ext-82]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#82-response-indication-416222-table-424
[vt-ext-83]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#83-fitness-machine-status-0x2ada-opcodes-table-426
[vt-ext-84]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#84-feature-0x2acc-bits-two-uint32-fields-tables-43-44
[vt-ext-85]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#85-indoor-bike-data-0x2ad2-ftms-49-and-gss-3139
[vt-ext-86]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#86-spec-drift-to-watch
[vt-ext-87]: https://github.com/Alexey-Stp/my_ride_control/blob/research/external-app-ftms/docs/research/external-app-ftms.md#87-security-and-advertising
[vt-ftms]: https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0/
[vt-gss]: https://btprodspecificationrefs.blob.core.windows.net/gatt-specification-supplement/GATT_Specification_Supplement.pdf
[vt-a1]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/startadvertising(_:)
[vt-a3]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/updatevalue(_:for:onsubscribedcentrals:)
[vt-a4]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanagerisready(toupdatesubscribers:)
[vt-a6]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:didreceivewrite:)
[vt-a8]: https://developer.apple.com/documentation/corebluetooth/cbmutablecharacteristic/init(type:properties:value:permissions:)
[vt-a10]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanagerdidupdatestate(_:)
[vt-a26]: https://developer.apple.com/accessories/Accessory-Design-Guidelines.pdf
[vt-a28]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:central:didsubscribeto:)
[vt-a29]: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:central:didunsubscribefrom:)
[vt-f6]: https://developer.apple.com/forums/thread/801718
[vt-m2]: https://learn.microsoft.com/en-us/uwp/api/windows.devices.bluetooth.advertisement.bluetoothlescanningmode

### 5.2 Real Trainer

The Real Trainer is a Zwift Hub One on firmware 5.2.x. The Bridge connects to it as a central. It reads ride data over FTMS and drives the Hub's own gears over Zwift's protocol. Multi-byte FTMS values are little-endian.

Labels follow the research doc: **Confirmed** (hardware capture or spec), **Code** (what working open-source code sends), **Inferred**, **Unverified**. **Decided** marks a resolved ticket. § links go to the [research doc][hub-doc]; S links are the upstream sources it cites.

#### Recognising the Hub

- The Hub is the first peripheral that advertises the FTMS service `0x1826` (the app scans with no filter; the iPhone never sees its own Virtual Trainer). The original Hub advertised `0x1816`, `0x1826`, `0x1818` and `0x180A` ([§2.1][hub-d21], [S1][hub-s1] line 13). What firmware 5.2.x adds to the advert (`0xFC82`, Zwift manufacturer data) is not established, so the Bridge does not rely on it.
- Its name is logged but not required. The Hub reports `Zwift Hub`; the exact advertised form is not captured (Inferred; [§1][hub-d1], [S2][hub-s2]). Once connected, it becomes the Known Device, and only it is used after that ([#15][hub-i15]).
- The Hub reportedly accepts one BLE connection at a time. Zwift, Zwift Companion and the External App must not hold it ([§2.6][hub-d26], [S11][hub-s11], secondary).
- After connecting, the Bridge discovers services, reads the firmware, and picks the control path once per connection (Decided, [#9][hub-i9]; [§4][hub-d4], [§5][hub-d5]):
  - **Native gears:** the Zwift service `00000001-19CA-4651-86E5-FA29DCDD09D1` (or `FC82`, §5.3) is present and DIS firmware `0x2A26` is 5.2.0 or later. Compare the dot-separated parts as numbers.
  - **Gears off:** anything else, including a missing or unparsable firmware string. FTMS `0x11` and `0x05` pass through unchanged. Shifts do nothing.
  - Changing path needs a reconnect, because a trainer may latch to the protocol live at connect (Inferred, [§4][hub-d4]).

#### GATT table

| Service | Characteristic | Properties | Bridge use | Status | Source |
|---|---|---|---|---|---|
| FTMS `0x1826` | Indoor Bike Data `0x2AD2` | notify | Subscribe on both paths. Speed, cadence and power for the Virtual Trainer | Confirmed | [§2.1][hub-d21], [S2][hub-s2j] |
| FTMS `0x1826` | Control Point `0x2AD9` | write, indicate | Subscribe to indications. Write `0x05` and `0x00`; `0x11` only on gears off | Confirmed | [§2.1][hub-d21], [S2][hub-s2j] |
| FTMS `0x1826` | Feature `0x2ACC`, ranges `0x2AD6` / `0x2AD8`, Machine Status `0x2ADA` | read, notify | Not used. The Virtual Trainer exposes fixed values | Confirmed | [§2.1][hub-d21], [S2][hub-s2j] |
| Device Information `0x180A` | Firmware Revision `0x2A26` | read | Read once after connect to pick the path. The Hub One reports `5.2.2` | Confirmed | [§1][hub-d1], [§5][hub-d5], [S2][hub-s2], [S9][hub-s9] |
| Device Information `0x180A` | Model Number `0x2A24` | read | Logged only. Reports `06` | Confirmed | [§1][hub-d1], [S1][hub-s1], [S2][hub-s2] |
| Zwift `00000001-19CA-4651-86E5-FA29DCDD09D1` | (service) | — | Its presence selects the native path | Confirmed | [§3.2][hub-d32], [S2][hub-s2j] |
| Zwift | `00000002-19CA-4651-86E5-FA29DCDD09D1` | notify | Subscribe before any native write. `0x03` riding data is ignored; a `0x3C` read-back reply is accepted here too | Confirmed (properties), Code (use) | [§3.2][hub-d32], [§3.3][hub-d33], [S7][hub-s7] L196-L199 |
| Zwift | `00000003-19CA-4651-86E5-FA29DCDD09D1` | write without response | Every native command | Confirmed; QZ and Incyclist write without response (Code) | [§3.2][hub-d32], [S3][hub-s3] L281-L282, [S7][hub-s7] L349-L353 |
| Zwift | `00000004-19CA-4651-86E5-FA29DCDD09D1` | read, indicate | Subscribe to indications. RideOn reply and `0x3C` read-back replies | Confirmed | [§3.2][hub-d32], [S2][hub-s2j] |
| Cycling Power `0x1818`, Heart Rate `0x180D` | — | — | Not used | Confirmed | [§2.1][hub-d21], [S2][hub-s2j] |

#### Indoor Bike Data (`0x2AD2`)

The Hub sends flags `0x0264` (`64 02`, 11 bytes) before an FTMS Start and `0x02FE` (`FE 02`, 20 bytes) after it. The Bridge never sends Start but parses both. Walk the flags in field order; each present field moves the offset on. Bit 0 is inverted: 0 means Instantaneous Speed is present. Drop a frame shorter than its flags require. Keep the latest speed, cadence and power. The layout is FTMS 1.0; the widths match the Hub frames in [S1][hub-s1].

| Flag bit | Field | Type | Unit | Offset in `0x0264` | Offset in `0x02FE` | Status | Source |
|---|---|---|---|---|---|---|---|
| — | Flags | UINT16 | — | 0 | 0 | Confirmed | [§2.5][hub-d25], [S1][hub-s1], [S2][hub-s2] |
| 0 (clear) | Instantaneous Speed | UINT16 | 0.01 km/h | 2 | 2 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 1 | Average Speed | UINT16 | 0.01 km/h | — | 4 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 2 | Instantaneous Cadence | UINT16 | 0.5 rpm | 4 | 6 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 3 | Average Cadence | UINT16 | 0.5 rpm | — | 8 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 4 | Total Distance | UINT24 | 1 m | — | 10 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 5 | Resistance Level | SINT16 | unitless; a constant 20 in [S1] | 6 | 13 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 6 | Instantaneous Power | SINT16 | 1 W | 8 | 15 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 7 | Average Power | SINT16 | 1 W | — | 17 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 9 | Heart Rate | UINT8 | bpm | 10 | 19 | Confirmed | [§2.5][hub-d25], [S15][hub-s15], [S1][hub-s1] |
| 8, 10–12 | Expended Energy (5 bytes), MET (1), Elapsed Time (2), Remaining Time (2) | — | skip if set | — | — | Not seen on the Hub | [§2.5][hub-d25], [S15][hub-s15] |

Example from [S1][hub-s1] line 73: `64 02 38 09 4C 00 14 00 78 00 00` is 23.60 km/h, 38 rpm, 120 W. The original Hub sent about 1 frame a second. Firmware 5.2.0 raised power data to 10 Hz without naming the channel ([§2.5][hub-d25], [S9][hub-s9]).

#### Native protocol (native path only)

Every frame is one type byte, then a proto2 protobuf message ([§3.3][hub-d33]). In HubCommand (type `0x04`), field 3 has tag `0x18`, field 4 `0x22`, field 5 `0x2A`. Inner fields 1–5 have tags `08`, `10`, `18`, `20`, `28`. Values are base-128 varints: 7 bits per byte, lowest group first, high bit set on every byte but the last. Wind and grade are sint32, so they are zigzag-encoded first: `zz(n) = (n << 1) ^ (n >> 31)`. `<len>` is the byte count that follows it ([§3.5][hub-d35], [S5][hub-s5]).

**Connect sequence** (Decided, [#9][hub-i9]). Subscribe to `…0002`, `…0004`, `0x2AD2` and `0x2AD9` first. Then write to `…0003` in this order, without waiting for any reply. The app layer paces writes without response using CoreBluetooth's `canSendWriteWithoutResponse`, keeping their order.

1. Handshake `52 69 64 65 4F 6E 02 01`.
2. Init `41 08 05`.
3. Grade 0 %: `04 22 02 10 00`. The Hub ignores gears until it has a native grade ([§3.4][hub-d34], [S3][hub-s3] L1107-L1112).
4. One PhysicalParam with the current Virtual Gear, bike weight (default 8.3 kg) and rider weight. Gear 12, 8.30 kg and 75.00 kg is `04 2A 0A 10 C0 BB 01 20 BE 06 28 CC 3A`.
5. The External App's kept ERG or SIM command, if any ([#11][hub-i11]). The doc's optional info request `00 08 00` is not sent.

| Message | Bytes (written to `…0003` unless noted) | Fields and units | Status | Source |
|---|---|---|---|---|
| Handshake | `52 69 64 65 4F 6E 02 01` | ASCII `RideOn`, then `02 01` | Code (replayed from a Zwift-to-Hub capture) | [§3.4][hub-d34], [S3][hub-s3] L491, [S5][hub-s5] |
| Handshake reply | Arrives on `…0004`, starts with `RideOn` | Logged only. The exact Hub One bytes are not captured | Unknown | [§3.4][hub-d34], [S7][hub-s7] L756-L815 |
| Init | `41 08 05` | Meaning not established | Code | [§3.4][hub-d34], [S3][hub-s3] L494-L495, [S7][hub-s7] L509-L547 |
| Grade only | `04 22 <len> 10 <zz(grade×100)>`. 0 %: `04 22 02 10 00`. 1 %: `04 22 03 10 C8 01`. −0.85 %: `04 22 03 10 A9 01` | HubCommand 4 → SimulationParam 2 incline, sint32, % ×100 | Code | [§3.5][hub-d35], [S3][hub-s3] L517, L523 |
| Grade from SIM | `04 22 <len> 08 <zz wind> 10 <zz grade> 18 <CWa> 20 <Crr>`. 8 % with Zwift's constants: `04 22 0B 08 00 10 C0 0C 18 EC 27 20 90 03` | SimulationParam 1 wind, sint32, m/s ×100; 2 incline, sint32, % ×100; 3 CWa, uint32, ×10000; 4 Crr, uint32, ×100000 | Code | [§3.3][hub-d33], [§3.5][hub-d35], [S3-proto][hub-s3p], [S5][hub-s5] |
| Gear | `04 2A <len> 10 <varint(ratio×10000)>`. Gear 12 (2.40): `04 2A 04 10 C0 BB 01` | HubCommand 5 → PhysicalParam 2 GearRatioX10000, uint32 | Code (Zwift sends these exact bytes) | [§3.5][hub-d35], [S3][hub-s3] L497, [S3-swift][hub-s3s] |
| PhysicalParam | `04 2A <len> 10 <gear> 20 <bike> 28 <rider>`. Zwift's capture: `04 2A 0A 10 C0 BB 01 20 BF 06 28 B4 42` = 2.40, 8.31 kg, 85.00 kg | PhysicalParam 2 gear ratio ×10000; 4 bike weight, kg ×100; 5 rider weight, kg ×100; all uint32 | Code | [§3.3][hub-d33], [§3.4][hub-d34], [S3][hub-s3] L508, [S3-proto][hub-s3p] |
| Read-back request | `00 08 88 04` | HubRequest 1 DataId = 520 | Code | [§3.5][hub-d35], [S3][hub-s3] L1159-L1160, [S4][hub-s4] |
| Read-back reply | `3C …` on `…0004`, also accepted on `…0002` | DeviceDataEnvelope 1 = 520; 2 → DeviceSettings 1 → SubContent field 8 (tag `0x40`) = ratio ×10000. Compare it with the value sent | Code | [§3.3][hub-d33], [S4][hub-s4] L274-L295, [S7-proto][hub-s7p] |
| Riding data | `03 …` on `…0002` | HubRidingData 1 power W, 2 cadence rpm, 3 speed km/h ×100. Ignored: FTMS `0x2AD2` is the source | Code | [§3.3][hub-d33], [S3][hub-s3] L1415-L1427 |
| Power target | `04 18 <varint W>`. 150 W: `04 18 96 01` | HubCommand 3 PowerTarget, uint32, W. **Fallback, only if ERG over FTMS fails on test.** Not sent otherwise | Unverified: no Hub capture or Hub implementation uses it | [§3.5][hub-d35], [S14][hub-s14], [S3-proto][hub-s3p] |

**SIM conversion.** Each External App `0x11` becomes one "Grade from SIM" message. Byte offsets count the opcode `11` as byte 0. If Crr or Cw is missing, use 0.0040 and 0.51 ([#11][hub-i11]). Example: `11 00 00 F4 01 28 33` (5.00 %, Crr 0.0040, Cw 0.51) becomes `04 22 0B 08 00 10 E8 07 18 EC 27 20 90 03`.

| FTMS `0x11` field | FTMS unit | Native field | Native unit | Conversion | Status | Source |
|---|---|---|---|---|---|---|
| Wind, SINT16, bytes 1–2 | 0.001 m/s | SimulationParam 1, zigzag | m/s ×100 | raw ÷ 10, rounded to nearest | Code | [§3.5][hub-d35], [S3][hub-s3] L2678-L2681 |
| Grade, SINT16, bytes 3–4 | 0.01 % | SimulationParam 2, zigzag | % ×100 | unchanged | Code | [§3.5][hub-d35], [S3][hub-s3] L2678-L2681 |
| Crr, UINT8, byte 5 | 0.0001 | SimulationParam 4 | ×100000 | raw × 10 | Code | [§3.5][hub-d35], [S3][hub-s3] L2678-L2681 |
| Cw, UINT8, byte 6 | 0.01 kg/m | SimulationParam 3 (CWa) | ×10000 | raw × 100 | Code | [§3.5][hub-d35], [S3][hub-s3] L2678-L2681 |

**When native messages go out** (Decided, [#9][hub-i9], [#11][hub-i11]):

- **SIM:** each `0x11` is sent at once as one grade message. No clamping or scaling. Repeats are forwarded. FTMS `0x11` is never written to the Hub.
- **Shift in SIM:** send only the gear message. At most one gear write per 100 ms; a burst collapses to the latest gear. After the last write of a burst, send `00 08 88 04` once. Log and show whether field 8 matches. Never wait or retry.
- **ERG:** FTMS `0x05` only, with no native gear or grade. A Shift changes the Virtual Gear on screen and applies at the next SIM command.
- **SIM on a flat road** (ERG at 0 W, Reset, Stop, the External App leaving): `04 22 02 10 00`, then the current gear message.
- **ERG to SIM:** native grade first, then the current gear. **SIM to ERG:** FTMS `0x05`.
- **Weight changed mid-ride:** one PhysicalParam message again. During ERG it waits until the next SIM command, because no native message goes out during ERG.

#### Gear table

Zwift's 24 ratios, unchanged. Every launch starts at gear 12. Shifts stop at gears 1 and 24 (Decided, [#9][hub-i9]). Store `ratio×10000` as integer constants: in floating point, `Int(1.38 * 10000)` is 13799 in Swift. An unverified claim that Zwift writes 26099 for gear 13 is ignored ([S19][hub-s19]). Gears 1, 12 and 24 match the doc; the other bytes are computed with the same encoding.

| Gear | Ratio | ratio×10000 | Varint | Gear message | Source |
|---|---|---|---|---|---|
| 1 | 0.75 | 7500 | `CC 3A` | `04 2A 03 10 CC 3A` | [§3.5][hub-d35], [§3.6][hub-d36], [S13][hub-s13] |
| 2 | 0.87 | 8700 | `FC 43` | `04 2A 03 10 FC 43` | [§3.6][hub-d36], [S13][hub-s13] |
| 3 | 0.99 | 9900 | `AC 4D` | `04 2A 03 10 AC 4D` | [§3.6][hub-d36], [S13][hub-s13] |
| 4 | 1.11 | 11100 | `DC 56` | `04 2A 03 10 DC 56` | [§3.6][hub-d36], [S13][hub-s13] |
| 5 | 1.23 | 12300 | `8C 60` | `04 2A 03 10 8C 60` | [§3.6][hub-d36], [S13][hub-s13] |
| 6 | 1.38 | 13800 | `E8 6B` | `04 2A 03 10 E8 6B` | [§3.6][hub-d36], [S13][hub-s13] |
| 7 | 1.53 | 15300 | `C4 77` | `04 2A 03 10 C4 77` | [§3.6][hub-d36], [S13][hub-s13] |
| 8 | 1.68 | 16800 | `A0 83 01` | `04 2A 04 10 A0 83 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 9 | 1.86 | 18600 | `A8 91 01` | `04 2A 04 10 A8 91 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 10 | 2.04 | 20400 | `B0 9F 01` | `04 2A 04 10 B0 9F 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 11 | 2.22 | 22200 | `B8 AD 01` | `04 2A 04 10 B8 AD 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 12 (start) | 2.40 | 24000 | `C0 BB 01` | `04 2A 04 10 C0 BB 01` | [§3.5][hub-d35], [§3.6][hub-d36], [S3][hub-s3] L497, [S13][hub-s13] |
| 13 | 2.61 | 26100 | `F4 CB 01` | `04 2A 04 10 F4 CB 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 14 | 2.82 | 28200 | `A8 DC 01` | `04 2A 04 10 A8 DC 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 15 | 3.03 | 30300 | `DC EC 01` | `04 2A 04 10 DC EC 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 16 | 3.24 | 32400 | `90 FD 01` | `04 2A 04 10 90 FD 01` | [§3.6][hub-d36], [S13][hub-s13] |
| 17 | 3.49 | 34900 | `D4 90 02` | `04 2A 04 10 D4 90 02` | [§3.6][hub-d36], [S13][hub-s13] |
| 18 | 3.74 | 37400 | `98 A4 02` | `04 2A 04 10 98 A4 02` | [§3.6][hub-d36], [S13][hub-s13] |
| 19 | 3.99 | 39900 | `DC B7 02` | `04 2A 04 10 DC B7 02` | [§3.6][hub-d36], [S13][hub-s13] |
| 20 | 4.24 | 42400 | `A0 CB 02` | `04 2A 04 10 A0 CB 02` | [§3.6][hub-d36], [S13][hub-s13] |
| 21 | 4.54 | 45400 | `D8 E2 02` | `04 2A 04 10 D8 E2 02` | [§3.6][hub-d36], [S13][hub-s13] |
| 22 | 4.84 | 48400 | `90 FA 02` | `04 2A 04 10 90 FA 02` | [§3.6][hub-d36], [S13][hub-s13] |
| 23 | 5.14 | 51400 | `C8 91 03` | `04 2A 04 10 C8 91 03` | [§3.6][hub-d36], [S13][hub-s13] |
| 24 | 5.49 | 54900 | `F4 AC 03` | `04 2A 04 10 F4 AC 03` | [§3.5][hub-d35], [§3.6][hub-d36], [S13][hub-s13] |

The ratio is absolute. The Hub detects the rider's real gear from cadence and flywheel speed, so the Bridge needs no tooth counts (Inferred, [§3.6][hub-d36], [S9][hub-s9]).

#### FTMS writes to the Hub

| Write | Bytes | Path | When | Status | Source |
|---|---|---|---|---|---|
| Set Target Power `0x05` | `05 <SINT16 W>`. 150 W: `05 96 00` | Both | Each External App `0x05` above 0 W, unchanged, capped at 1000 W ([#11][hub-i11]). No Request Control first | Feature bit only, not captured. QZ sends it without Request Control (Code) | [§2.3][hub-d23], [§4][hub-d4], [S3][hub-s3] L284-L300, L1187, [S15][hub-s15] |
| Request Control `0x00` | `00` | Both | Only when the Hub answers a forwarded `0x05` (or, on gears off, a `0x11`) with `80 <op> 05` (Control Not Permitted): send `00` once, then the same command once more. Any other refusal is logged and shown | Confirmed: the Hub answers `80 00 01` | [§2.3][hub-d23], [S1][hub-s1], [S2][hub-s2] |
| Simulation `0x11` | `11 <wind SINT16, 0.001 m/s> <grade SINT16, 0.01 %> <Crr UINT8, 0.0001> <Cw UINT8, 0.01 kg/m>`. 5 %: `11 00 00 F4 01 28 33` | Gears off only | The External App's bytes, forwarded unchanged. SIM on a flat road (ERG at 0 W, Reset, Stop, the External App leaving) sends `11 00 00 00 00 28 33`: wind 0, grade 0 %, Crr 0.0040, Cw 0.51 | Confirmed: the Hub answers `80 11 01`, then status `12` with the same 6 bytes | [§2.3][hub-d23], [S1][hub-s1], [S2][hub-s2], [S15][hub-s15] |
| Never sent | `0x04` (LEVEL), `0x01`, `0x07`, `0x08`; `0x11` on the native path | — | — | Decided | [§4][hub-d4], [#9][hub-i9], [#11][hub-i11] |

[hub-doc]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md
[hub-d1]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#1-identity-of-the-real-trainer
[hub-d21]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#21-gatt
[hub-d23]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#23-control-point-opcodes
[hub-d25]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#25-data
[hub-d26]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#26-multiple-controllers
[hub-d32]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#32-service-and-characteristics-confirmed-on-a-hub-one-s2
[hub-d33]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#33-message-framing
[hub-d34]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#34-session-setup-byte-for-byte
[hub-d35]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#35-commands-byte-for-byte
[hub-d36]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#36-gear-ratios-and-how-the-hub-applies-them
[hub-d4]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#4-interaction-with-ftms
[hub-d5]: https://github.com/Alexey-Stp/my_ride_control/blob/research/hub-one-ftms/docs/research/hub-one-ftms.md#5-firmware-dependence
[hub-i9]: https://github.com/Alexey-Stp/my_ride_control/issues/9#issuecomment-7315891005
[hub-i11]: https://github.com/Alexey-Stp/my_ride_control/issues/11#issuecomment-7321270238
[hub-i15]: https://github.com/Alexey-Stp/my_ride_control/issues/15
[hub-s1]: https://github.com/Berg0162/simcline/blob/652458be3d834001d8e3e72a3351ae35d3d725ab/FTMS%20Enabled/FTMS_Client/nRF52_FTMS_Client_Zwift_Hub.txt#L13-L200
[hub-s2]: https://github.com/henrysachs/voltonaut/blob/3a0b8a02742af231a1e73d8ca754830bf417caaf/fixtures/ble/zwift-hub-click-hardware-20261127.md#L17-L25
[hub-s2j]: https://github.com/henrysachs/voltonaut/blob/3a0b8a02742af231a1e73d8ca754830bf417caaf/fixtures/ble/zwift-hub-one-hardware-20261127.json
[hub-s3]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/ftmsbike/ftmsbike.cpp
[hub-s3s]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/zwifthubbike/zwifthubbike.swift#L11-L53
[hub-s3p]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/zwifthubbike/Zwift%20hub.proto#L7-L43
[hub-s4]: https://github.com/csanz91/kickr_esp32/blob/d32898c0ea88550e2b7c93007f96ee934b135eda/kickr_protocol.cpp#L129-L295
[hub-s5]: https://github.com/cagnulein/qdomyos-zwift/pull/2757
[hub-s7]: https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/src/ble/zwift/play/sensor.ts
[hub-s7p]: https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/protos/zwift_hub.proto#L177-L194
[hub-s9]: https://forums.zwift.com/t/zwift-hub-firmware-release-notes/607074
[hub-s11]: https://dcrainmaker.com/2022/10/zwift-trainer-review.html
[hub-s13]: https://zwiftinsider.com/virtual-shifting/
[hub-s14]: https://www.makinolo.com/blog/2024/10/20/zwift-trainer-protocol/
[hub-s15]: https://www.bluetooth.org/DocMan/handlers/DownloadDoc.ashx?doc_id=423422
[hub-s19]: https://github.com/shotah/penguin_pass/blob/40e3968cd40ccb3a7528531857ecd056028494f0/crates/pp-ftms/src/zwift.rs#L24-L33

### 5.3 Zwift Click

The Bridge uses the right pod of a Click v2 as a Shifter: `+` is Shift up and `B` is Shift down. A Click v2 is two BLE peripherals, one per pod. The Bridge never connects the left pod or a Click v1; it logs them and ignores them. The link is plaintext: no encryption, no unlock. Confidence values are the research doc's own labels ([§8][zc-doc-8]); "—" means the doc gives none for that row.

#### Recognising the pod while scanning

In short, the right pod is the peripheral whose manufacturer data reads `4A 09 0A`.

| Field | Value | Bridge | Confidence | Source |
|---|---|---|---|---|
| Local name | `Zwift Click`, the same on a v1 and on both v2 pods | Not enough on its own; the type byte decides | — | [doc §1][zc-doc-1], [bc-detect-test][zc-bc-detect-test] |
| Advertised service | `00000001-19CA-4651-86E5-FA29DCDD09D1` or `FC82` | Not relied on: assumed for v2, and whether it is in the advertisement is open | — | [doc §1][zc-doc-1], [doc §9 Q2][zc-doc-9], [zp-scan][zc-zp-scan] |
| Company ID | `0x094A` (Zwift, Inc.) | Must match | — | [doc §1][zc-doc-1], [zb-proto-const][zc-zb-proto-const], [zp-const][zc-zp-const] |
| iOS byte layout | `kCBAdvDataManufacturerData` keeps the company ID, little-endian: `4A 09 <type> …`, so the type byte is at index 2 | Read index 2 | Inferred | [doc §1][zc-doc-1], [doc §8][zc-doc-8] |
| Type `0x0A` | Click v2 right pod | Connect | Confirmed | [doc §1][zc-doc-1], [zb-proto-const][zc-zb-proto-const], [bc-const-types][zc-bc-const-types] |
| Type `0x0B` | Click v2 left pod | Log, don't connect | Confirmed | [doc §1][zc-doc-1], [zb-proto-const][zc-zb-proto-const], [bc-const-types][zc-bc-const-types] |
| Type `0x09` | Click v1 | Log, don't connect | Confirmed | [doc §1][zc-doc-1], [bc-detect-test][zc-bc-detect-test], [zp-const][zc-zp-const]; qdomyos calls `0x0B` "v1" ([qz-detect][zc-qz-detect]), which the doc treats as wrong |
| Other types | Play `0x02`/`0x03`/`0x0E`, Ride `0x07`/`0x08` | Ignore | — | [doc §1][zc-doc-1], [bc-const-types][zc-bc-const-types] |

#### GATT

Match the ZAP characteristics by UUID across all services, not by service: newer Zwift hardware may host them under the 16-bit service `FC82`. The doc writes the characteristic UUIDs as `0000000N-19CA-…`; the full forms below reuse the service UUID's tail.

| UUID | Name | Properties | Bridge | Confidence | Source |
|---|---|---|---|---|---|
| `00000001-19CA-4651-86E5-FA29DCDD09D1` or `FC82` | ZAP service | — | Discover | Confirmed | [doc §2][zc-doc-2], [bc-services][zc-bc-services] |
| `00000002-19CA-4651-86E5-FA29DCDD09D1` | Async | Notify | Subscribe; decode frames | Confirmed | [doc §2][zc-doc-2], [zp-readme-gatt][zc-zp-readme-gatt], [bc-subscribe][zc-bc-subscribe] |
| `00000003-19CA-4651-86E5-FA29DCDD09D1` | SyncRX | Write, Write Without Response | Write the handshake and, if needed, the reset byte | Confirmed | [doc §2][zc-doc-2], [zp-readme-gatt][zc-zp-readme-gatt] |
| `00000004-19CA-4651-86E5-FA29DCDD09D1` | SyncTX | Indicate, Read | Subscribe; log the handshake echo | Confirmed | [doc §2][zc-doc-2], [zp-readme-gatt][zc-zp-readme-gatt], [zb-echo][zc-zb-echo] |
| `2A26` in Device Information `180A` | Firmware Revision String | Read | Read once per connect; show and log it. Seen in a v1 GATT dump; on a v2 still open ([§9 Q4][zc-doc-9]) | — | [doc §2][zc-doc-2], [doc §7][zc-doc-7], [jt-gatt][zc-jt-gatt] |

#### Connect sequence

1. Connect to the pod. Discover services and characteristics, and find Async, SyncRX and SyncTX by UUID.
2. Subscribe before writing: notifications on Async, indications on SyncTX. Write only after both subscriptions are on ([doc §3.3][zc-doc-33], [bc-subscribe][zc-bc-subscribe]).
3. Write `52 69 64 65 4F 6E 02 03` (ASCII `RideOn`, then `02 03`; 8 bytes) to SyncRX. Confirmed ([doc §3.3][zc-doc-33], [zb-activation][zc-zb-activation], [bc-v2-right-hs][zc-bc-v2-right-hs]).
4. GET probes `00 08 00` and `00 08 10`: not needed. The doc calls them optional, and BikeControl sends only step 3 ([doc §3.3][zc-doc-33], [bc-v2-right-hs][zc-bc-v2-right-hs]).
5. The pod echoes on SyncTX with bytes starting `52 69 64 65 4F 6E` (`RideOn`); BikeControl treats `RideOn 02 03` as the v2 reply prefix. Log the echo ([zb-echo][zc-zb-echo], [bc-const-req][zc-bc-const-req]).
6. Read `2A26`; show and log the firmware revision ([doc §7][zc-doc-7]).
7. Decode `0x23` frames on Async by the rules below. The first one only sets the starting state.

#### Incoming frames on Async

Each frame is one type byte, then a protobuf message. Types not listed are ignored.

| Type | Meaning | Bridge | Confidence | Source |
|---|---|---|---|---|
| `0x23` | `CONTROLLER_NOTIFICATION`: field 1 = button bitmap, field 3 = analog | Decode field 1 | Confirmed | [doc §4][zc-doc-4], [bc-opcode][zc-bc-opcode], [zb-proto-notes][zc-zb-proto-notes] |
| `0x19` | Battery, field 2 = percent (`19 10 50` = 80 %) | Ignore | — | [doc §4][zc-doc-4], [zp-const][zc-zp-const] |
| `0x2A` | `LOG_DATA` | Ignore | — | [doc §4][zc-doc-4], [bc-opcode][zc-bc-opcode] |
| `0x3C` / `0x3E` | `GET_RESPONSE` / `STATUS_RESPONSE` | Ignore | — | [doc §4][zc-doc-4], [bc-opcode][zc-bc-opcode] |
| `0xFF` | `VENDOR_MESSAGE` (`FF 03 …`, `FF 05 …`) | Ignore; never answer | — | [doc §4][zc-doc-4], [bc-vendor-capture][zc-bc-vendor-capture] |

#### The `0x23` frame

The bitmap and its masks are Confirmed. The full example frames are Derived: the doc varint-encodes the bitmap with every other bit set, like BikeControl's "released" frame.

| Bytes | Meaning | Source |
|---|---|---|
| `23` | Type byte | [doc §4.2][zc-doc-42], [zb-proto-notes][zc-zb-proto-notes] |
| `08` | Protobuf key: field 1, wire type 0 (varint), `(1 << 3) \| 0` | [doc §4.2][zc-doc-42], [bc-released][zc-bc-released] |
| next 1–5 bytes | Field 1, the uint32 bitmap as a varint: 7 bits per byte, lowest group first; a byte with `0x80` set is followed by another | [doc §4.2][zc-doc-42], [bc-released][zc-bc-released] |

| Bit (cleared = pressed) | Button | Bridge | Source |
|---|---|---|---|
| `0x1000` | `+`, right pod | Shift up | [doc §4.2][zc-doc-42], [zb-proto-buttons][zc-zb-proto-buttons] |
| `0x0020` | `B`, right pod | Shift down | [doc §7][zc-doc-7], [zb-proto-buttons][zc-zb-proto-buttons], [bc-right-only-remap][zc-bc-right-only-remap] |
| All others | `A` `0x10`, `Y` `0x40`, `Z` `0x80`, left-pod bits | Ignore | [doc §4.2][zc-doc-42], [zb-proto-buttons][zc-zb-proto-buttons] |

Example frames ([doc §4.2][zc-doc-42], [bc-released][zc-bc-released]): idle `23 08 FF FF FF FF 0F` (bitmap `0xFFFFFFFF`), `+` held `23 08 FF DF FF FF 0F`, `B` held `23 08 DF FF FF FF 0F`. Worked example, `+` held:

```text
23              type 0x23
08              field 1, varint
FF DF FF FF 0F  7-bit groups, lowest first: 7F 5F 7F 7F 0F
bitmap = 0x7F | 0x5F<<7 | 0x7F<<14 | 0x7F<<21 | 0x0F<<28 = 0xFFFFEFFF
0xFFFFEFFF & 0x1000 = 0     -> + pressed
0xFFFFEFFF & 0x0020 = 0x20  -> B released
```

#### Decoder rules

1. Only `0x23` frames can Shift. Walk the protobuf keys to find field 1, skipping other fields (field 3 = analog) by wire type; don't read fixed offsets.
2. A cleared bit means pressed, a set bit released. Test bits with masks; never compare whole frames ([doc §4.2][zc-doc-42]).
3. Keep the last bitmap. Check `+` and `B` each on its own: set in the last bitmap and cleared in this one gives one Shift (up for `+`, down for `B`).
4. A repeated identical frame does nothing. A release does nothing. Holding a button never repeats.
5. After every connect or reconnect, including after a reset, the first `0x23` frame only sets the starting state. It never Shifts, even if a bit reads pressed.

#### Reset and keep-awake

- **Reset byte:** `18` (ZP `RESET`, opcode 24), one byte written to SyncRX. The pod reboots, so the link drops, and it re-advertises within seconds. The Bridge reconnects, runs the connect sequence again and applies rule 5 ([doc §3.3][zc-doc-33], [bc-opcode][zc-bc-opcode], [zb-reset][zc-zb-reset]).
- **Keep-awake:** none at first. A v2 pod sleeps about 65 s after its own last button frame, whatever the host writes; zwiftboard's `RideOn` every 3 s does not stop it. Observed on Windows only; unverified on iOS ([doc §4.3][zc-doc-43], [zb-agents-keepalive][zc-zb-agents-keepalive]).
- **If on-device testing shows the right pod sleeping:** the Bridge writes `18` to SyncRX after 55 s without a press, counted from the last press or connect, as zwiftboard does ([doc §4.3][zc-doc-43], [zb-reset][zc-zb-reset]).

[zc-doc-1]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#1-recognising-a-click-and-its-generation
[zc-doc-2]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#2-gatt-layout
[zc-doc-33]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#33-click-v2--plaintext-with-a-locked-left-pod
[zc-doc-4]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#4-message-formats
[zc-doc-42]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#42-click-v2-buttons-0x23
[zc-doc-43]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#43-keep-alive-and-periodic-traffic
[zc-doc-7]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#7-implications-for-the-bridge
[zc-doc-8]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#8-confirmed-vs-inferred
[zc-doc-9]: https://github.com/Alexey-Stp/my_ride_control/blob/research/zwift-click-protocol/docs/research/zwift-click-protocol.md#9-open-questions-the-nrf-connect-fingerprint-2-should-settle
[zc-bc-const-types]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L22-L37
[zc-bc-const-req]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L39-L48
[zc-bc-services]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L36-L86
[zc-bc-subscribe]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L88-L89
[zc-bc-v2-right-hs]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_right_side.dart#L82-L122
[zc-bc-right-only-remap]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_right_side.dart#L173-L213
[zc-bc-vendor-capture]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_unlock.dart#L365-L382
[zc-bc-released]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/controller_keep_alive.dart#L3-L6
[zc-bc-opcode]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zp.pbenum.dart#L19-L55
[zc-bc-detect-test]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/test/bluetooth_device_detection.dart#L71-L94
[zc-zp-const]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/ZapConstants.kt#L5-L29
[zc-zp-scan]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/app/src/main/java/com/che/zwiftplayhost/ble/BleControllerScanner.kt#L36-L49
[zc-zp-readme-gatt]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/README.md#L26-L35
[zc-qz-detect]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/bluetooth.cpp#L4047-L4085
[zc-zb-proto-notes]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/zwift/protocol.go#L4-L18
[zc-zb-proto-const]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/zwift/protocol.go#L27-L45
[zc-zb-proto-buttons]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/zwift/protocol.go#L81-L103
[zc-zb-reset]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/ble.go#L51-L64
[zc-zb-activation]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/ble.go#L514-L519
[zc-zb-echo]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/ble.go#L620-L628
[zc-zb-agents-keepalive]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/AGENTS.md#L166-L195
[zc-jt-gatt]: https://github.com/jat255/zwift_click_handling/blob/7cf896da3785d2971f5c7b489aeb810404d65cec/bluetoothctl_characteristics.txt

### 5.4 Di2

The Bridge reads the rider's Ultegra Di2 12-speed through D-FLY. The Bluetooth radio sits in the RD-R8150 rear derailleur. Only buttons set to a D-FLY channel (Ch.1–4) in E-TUBE reach the Bridge. Buttons that still shift the derailleur send nothing on D-FLY [Report] ([BikeControl #241](https://github.com/OpenBikeControl/bikecontrol/issues/241)). Shimano publishes none of the byte format. It comes from reverse engineering, and four open-source readers agree on it. Facts come from the [Di2 research doc](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md). Decisions come from [#4](https://github.com/Alexey-Stp/my_ride_control/issues/4#issuecomment-7295940017) and [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10#issuecomment-7344369808).

Labels, as in the research doc: **[Shimano]** Shimano's own documents. **[Code]** open-source Di2 readers. **[Report]** someone with real hardware. **[Secondary source]** a third-party guide. **[Inferred]** a conclusion, not seen directly.

#### Finding the derailleur

The Bridge scans with no service filter, because the derailleur does not always advertise its services [Inferred]. It treats a peripheral as the derailleur when its name starts with `RDR` or it advertises the D-FLY service `000018ef-5348-494d-414e-4f5f424c4500` [Inferred].

| Signal | Rule | Source |
|---|---|---|
| Advertised name | Starts with `RDR`. A 12-speed derailleur advertises its model as its name, for example `RDR7150` or `RDR9250`. Expect `RDR8150…`; step 3 of the test plan logs it. [Code] [Inferred] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl bluetooth_device.dart L316](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/bluetooth_device.dart#L316), [ORQWA di2.rs L17](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/di2.rs#L17) |
| Manufacturer data | Shimano's company ID `0x044A` appears in most adverts. It marks a Shimano device, not a derailleur, so it is logged but does not match on its own. [Code] [Inferred] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [ORQWA ble.rs L153–L156](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/ble.rs#L153-L156) |
| Advertised service UUIDs | Not always advertised. The doc does not list which ones an RD-R8150 advertises; step 3 of the test plan logs them. `18EF` (on Shimano's base, see GATT) marks a D-FLY device. A device with `18FF` but no `18EF` is a Shimano crank power meter: ignore it. [Code] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl bluetooth_device.dart L155–L161](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/bluetooth_device.dart#L155-L161) |

#### Pairing and connection

- **E-TUBE closed.** The rider closes E-TUBE before riding. Its connection mode stops shifting and silences D-FLY. [Shimano] [Report] ([Research §2](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2-connecting-from-ios-pairing-bonding-passkey-authentication), [BikeControl L287–L294](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L287-L294))
- **Bluetooth LE on.** E-TUBE's "Wireless communication method" must include Bluetooth LE. [Shimano] [Inferred] ([UM-7J4MA, Other settings](https://si.shimano.com/en/um/7J4MA/other_settings))
- **One central at a time.** Other phones and Bluetooth apps must be disconnected. A head unit on ANT+ can stay. [Inferred] ([Research §4](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#4-limits), [FAQ NM-6200](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-6200))
- **OS pairing only.** D-FLY has no proprietary authentication [Code]. The Bridge connects and subscribes. If the derailleur asks for encryption, iOS shows its own passkey prompt. The rider types `000000`, Shimano's default, unless it was changed. An app cannot supply the passkey. [Shimano] [Code] [Inferred] ([Research §2](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2-connecting-from-ios-pairing-bonding-passkey-authentication), [FAQ NM-6170](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-6170), [BikeControl L1155–L1157](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L1155-L1157))
- **Bond disputed.** BikeControl says D-FLY needs no bond. ORQWA says the unit must be paired first. Both cases work on iOS. [Code] ([BikeControl L277–L280](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L277-L280), [ORQWA di2.rs L1–L6](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/di2.rs#L1-L6))
- **Changed passkey.** After the passkey changes, the rider must "Forget This Device" in iOS Settings. [Shimano] ([FAQ NM-3010](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-3010))
- **Firmware.** After each connect, the Bridge reads the firmware revision (`2A26` in Device Information) where offered and logs it. Shimano says to update firmware before assigning D-FLY. [Shimano] ([Research §4](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#4-limits), [FAQ D-7110](https://bike.shimano.com/en-NA/support-and-service/faq/DI20A.html#D-7110))
- **Reconnect.** The Bridge keeps one pending CoreBluetooth `connect`, which never times out. After about 30 minutes without use, the derailleur's Bluetooth goes into standby [Secondary source]. A shifter press wakes it. The pending connect then completes, the Bridge subscribes again, and the decoder restarts at rule 2. ([Research §4](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#4-limits), [Apple, connect(_:options:)](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/connect(_:options:)), [BetterShifting](https://bettershifting.com/12-speed-di2-new-user-guide/))

#### GATT

Shimano's UUIDs use the base `0000xxxx-5348-494d-414e-4f5f424c4500` ("SHIMANO_BLE"). The Bridge builds each Shimano `CBUUID` from the full 128-bit string. A 16-bit `CBUUID(string: "18EF")` expands to the Bluetooth SIG base and would not match [Inferred]. The properties come from an nRF Connect export of an RD-R7150 (105 Di2, the same 12-speed generation) [Report]. Step 3 of the test plan checks them on the RD-R8150.

| Service | Characteristic (properties) | What the Bridge does | Source |
|---|---|---|---|
| `000018ef-5348-494d-414e-4f5f424c4500` (D-FLY and bike information) | — | Discovers it. [Code] [Report] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441) |
| `000018ef-…` | `00002ac2-5348-494d-414e-4f5f424c4500` (indicate; cannot be read on RD-R7150) | Subscribes to indications. Decodes each one. It carries the D-FLY channels. [Code] [Report] | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [ratas di2.ts L4–L31](https://github.com/siikasmaa/ratas/blob/8e8b93f99d49996c07a5737e3b02fd58b93e39c9/src/di2.ts#L4-L31) |
| `000018ef-…` | `2AC0` (read, indicate), `2AC1` (notify), `2AC3` (read, indicate), `2AC4` (write, indicate) | Not used. [Report] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441) |
| `0x180A` Device Information | `2A26` firmware (read). Also `2A29` manufacturer and `2A25` serial (read). | Reads `2A26` after each connect, where offered, and logs it. Ignores the others. [Report] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441) |
| `0x180F` Battery | `2A19` (read, notify) | Not used. [Report] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441) |
| `000018ff-…` | `2AF3`–`2AFF` | E-TUBE configuration ("button mode"). Not used. [Report] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441) |
| `000018fe-…` | `2AE2`, `2AE3` (read) | Unknown. Not used. [Report] | [Research §1](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#1-bluetooth-services-the-derailleur-exposes), [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441) |

#### Indication layout

Each indication on `2AC2` is 5 bytes: `[counter][Ch1][Ch2][Ch3][Ch4]`. Every indication repeats all four channels. A channel's byte stays the same until that channel's next event.

| Byte | Field | Meaning | Source |
|---|---|---|---|
| 0 | Counter | Goes up by one per indication. Starts at `0x20` on a fresh link. The BikeControl maintainer once saw `0xFF` instead. Wrap-around is not described. Only decoder rule 2 uses it. [Code] [Report] | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L176–L185](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L176-L185), [ShiftBridge L3–L9](https://github.com/renoua/ShiftBridge/blob/4960b23728fc040ef123347a6ff640a81879f85f/src/ShiftBridge.Core/Controllers/Decoders/ShimanoDi2Decoder.cs#L3-L9), [BikeControl #233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3710226697) |
| 1 | Ch.1 | High nibble: the event. Low nibble: press count. [Code] | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223) |
| 2 | Ch.2 | Same as Ch.1. [Code] | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223) |
| 3 | Ch.3 | Same as Ch.1. [Code] | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223) |
| 4 | Ch.4 | Same as Ch.1. [Code] | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223) |

| Nibble | Value | Meaning | Bridge | Source |
|---|---|---|---|---|
| High | `F` | No press yet, or idle. Seen at link start and when the derailleur enters configuration mode. ORQWA reads `F0` as "channel not assigned". [Code] | No Shift. | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223), [ORQWA di2.rs L19–L30](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/di2.rs#L19-L30) |
| High | `1` | Short press. After a `2` with no `0` since, it means "still held". [Code] | One Shift. None when still held. | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223), [ratas L55–L70](https://github.com/siikasmaa/ratas/blob/8e8b93f99d49996c07a5737e3b02fd58b93e39c9/src/di2.ts#L55-L70) |
| High | `2` | Long press (held). [Code] | One Shift. | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223) |
| High | `4` | A quick follow-up press. BikeControl counts it as one press, ShiftBridge as two. [Code] [Report] | One Shift. | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L238–L239](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L238-L239) |
| High | `0` | Released, after a long press. [Code] | No Shift. | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223) |
| High | Any other | Not described by any source. | Not covered by the decisions (open). | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte) |
| Low | Any | Press count on that channel. It counts up per press. Quick and slow presses give different runs. [Code] [Report] | Logged, not used. | [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte), [BikeControl #233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3715528494) |

#### Decoder

The Bridge uses BikeControl's decoder. It ships on iOS and was tested on an RD-R8150. One press gives one Shift; holding never repeats. There is no timed debounce. Detect changed bytes, not flagged ones: counting flagged channels gave false presses on a real RD-R8150 [Report] ([ORQWA ADR 0003 L45–L52](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/docs/adr/0003-virtual-shifting.md?plain=1#L45-L52)).

1. Per connection, keep the last byte seen on each channel and a "held" flag per channel. Reset both on every connect and reconnect.
2. First indication after a connect: if its counter is `0x20`, it already carries a press. Set the last bytes to `F0 F0 F0 F0` and go on to rule 3. Otherwise store its four channel bytes as the starting state (a `2` there sets the held flag) and give no Shift.
3. For each channel, compare the byte with the last one seen. Equal means no event. Different means an event.
4. An event with high nibble `1`, `2` or `4` gives one Shift in that channel's direction. `0` and `F` give none.
5. A `2` sets the channel's held flag. A `0` clears it. A `1` while the flag is set means "still held" and gives no Shift.
6. Log the raw bytes, including the low nibble. Don't use the low nibble.
7. Store each channel's byte as its last byte.

Presses the Di2 merges into one event give one Shift. Lost presses stay lost [Report] ([BikeControl #233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3699911700)).

Worked examples, in order on one link. Bytes are hex. "Before" is the last bytes for Ch.1–Ch.4. Example A is a real RD-R7150 capture. B–D are constructed from the rules; their low nibbles and counters are guesses.

| Example | Indication | Before | Change | Shift | Source |
|---|---|---|---|---|---|
| A: `0x20` first indication, short press on Ch.2 | `20 f0 11 f0 f0` | `f0 f0 f0 f0` (counter is `0x20`) | Ch.2 `f0`→`11`, short | Up | Capture: [BikeControl test L788–L820](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/test/shimano_di2_test.dart#L788-L820) |
| A: short press on Ch.4 | `21 f0 11 f0 11` | `f0 11 f0 f0` | Ch.4 `f0`→`11`, short. Ch.2 unchanged. | Down | Capture: [BikeControl test L788–L820](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/test/shimano_di2_test.dart#L788-L820) |
| A: Ch.4 again | `22 f0 11 f0 12` | `f0 11 f0 11` | Ch.4 `11`→`12`, short (count 1→2) | Down | Capture: [BikeControl test L788–L820](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/test/shimano_di2_test.dart#L788-L820) |
| B: long press on Ch.2 (constructed) | `23 f0 22 f0 12` | `f0 11 f0 12` | Ch.2 `11`→`22`, long. Held set. | Up | Constructed from [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte) |
| B: still held (constructed) | `24 f0 12 f0 12` | `f0 22 f0 12` | Ch.2 `22`→`12`, still held | None | Constructed from [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte) |
| B: release (constructed) | `25 f0 02 f0 12` | `f0 12 f0 12` | Ch.2 `12`→`02`, released. Held cleared. | None | Constructed from [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte) |
| C: two quick presses on Ch.4 (constructed) | `26 f0 02 f0 13` | `f0 02 f0 12` | Ch.4 `12`→`13`, short | Down | Constructed from [Research §2a](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#2a-a-press-byte-by-byte) |
| C: quick repeat (constructed) | `27 f0 02 f0 44` | `f0 02 f0 13` | Ch.4 `13`→`44`, quick repeat | Down | Constructed from [Research §4](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#4-limits), [BikeControl L238–L239](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L238-L239) |
| D: first indication after a reconnect, counter not `0x20` (constructed) | `ff f0 02 f0 45` | Reset | Starting state only. A press it carried is lost. | None | Constructed; counter `0xFF` from [BikeControl #233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3710226697) |

#### Channel to Shift

The mapping is fixed in code. The Bridge has no setting for it. Up is one gear harder; down is one gear easier. Both layouts work without code changes.

| Channel | Shift | Shimano default (hood buttons) | BikeControl trainer layout | Source |
|---|---|---|---|---|
| Ch.1 | Down | Left hood button [Secondary source] | Left button | [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10#issuecomment-7344369808), [Research: which shifter](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#which-shifter-is-it-check-this), [BetterShifting](https://bettershifting.com/12-speed-di2-new-user-guide/), [BikeControl setup sheet L491–L493](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_setup_sheet.dart#L491-L493) |
| Ch.2 | Up | Right hood button [Secondary source] | Left lever | [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10#issuecomment-7344369808), [Research: which shifter](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#which-shifter-is-it-check-this), [BetterShifting](https://bettershifting.com/12-speed-di2-new-user-guide/), [BikeControl setup sheet L491–L493](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_setup_sheet.dart#L491-L493) |
| Ch.3 | Up | — | Right button | [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10#issuecomment-7344369808), [Research §3](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#3-can-e-tube-put-the-main-levers-on-d-fly), [BikeControl setup sheet L491–L493](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_setup_sheet.dart#L491-L493) |
| Ch.4 | Down | — | Right lever | [#10](https://github.com/Alexey-Stp/my_ride_control/issues/10#issuecomment-7344369808), [Research §3](https://github.com/Alexey-Stp/my_ride_control/blob/research/di2-shift-input/docs/research/di2-shift-input.md#3-can-e-tube-put-the-main-levers-on-d-fly), [BikeControl setup sheet L491–L493](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_setup_sheet.dart#L491-L493) |

- The research doc says the hood buttons default to Ch.1 and Ch.2. Which side is which comes from #10. The test plan checks it.
- In the trainer layout, each paddle does what it does outdoors: right lever easier, right button harder, left lever harder, left button easier.
- Paddles on a D-FLY channel stop moving the derailleur, outdoors too, until set back in E-TUBE [Report]. With hood buttons only, the main levers still shift the real derailleur. On a single-cog trainer that can drop the chain [Report].

## 6. Tests

- **Unit tests** ([#8](https://github.com/Alexey-Stp/my_ride_control/issues/8)) use Swift Testing in `Core/Tests` and go only through `BridgeCore.handle`. They feed bytes in and check the bytes that come out against §5, and each test names the table row it checks.
- The app layer has no unit tests; it is checked on the iPhone (§7).
- **Minimum coverage before step 1 goes on the phone:** every Control Point request in §5.1 with its reply and status, the Indoor Bike Data frame, and advertising on and off as apps subscribe and unsubscribe.
- **Before each later step:** the tables that step uses.
- **Replay fixtures** are added from real ride logs as the steps go well (§4.9).

## 7. On-device test plan

Decided in [#8](https://github.com/Alexey-Stp/my_ride_control/issues/8). Each step is a build that is installed by cable, checked on the bike, and read back from the Bridge's log before the next step starts. The items come from the tickets named in each step.

**Decided while building:** steps 2–5 were built as one build (plan `docs/superpowers/plans/2026-12-05-full-bridge.md`), not one build per step. The steps stay the ride checklist, in order, but that build can't hold back what steps 2 and 3 assumed isn't sent yet: it sends the Hub its connect sequence, and on the native path each Shift as a gear write. Each of those steps notes what this changes. An External App may be connected in steps 2–4 to read ride data (step 2 asks whether SYSTM shows it); whatever control it sends already reaches the Hub (§4.4), but its control is checked only in step 5.

### Step 1: Virtual Trainer alone (no Hub, no Shifters)
- **Discovery first.** Does SYSTM on Windows list the Virtual Trainer, and under which name? iOS can't send the FTMS Service Data, and the 17-character name "VirtualCog Bridge" may be cut short or never reach Windows' passive scan. If so, shorten the name. MyWhoosh is known to cope; SYSTM over Bluetooth is unproven ([iOS as an FTMS peripheral](https://github.com/Alexey-Stp/my_ride_control/issues/6)).
- Does SYSTM still list the Virtual Trainer and offer Level mode with Feature bit 2 (resistance target) cleared? If not, set the bit back, add the Supported Resistance Level Range in the Hub's 6-byte layout `00 00 64 00 01 00`, and treat `0x04` as SIM on a flat road ([#9](https://github.com/Alexey-Stp/my_ride_control/issues/9), [#11](https://github.com/Alexey-Stp/my_ride_control/issues/11)).
- Log every Control Point write while stepping SYSTM through levels 0–9, to learn how its levels map onto `0x11` ([What SYSTM and MyWhoosh send over FTMS](https://github.com/Alexey-Stp/my_ride_control/issues/5)).
- With MyShift off, press I and K in MyWhoosh and check that the `0x11` grade in the log doesn't move ([#13](https://github.com/Alexey-Stp/my_ride_control/issues/13)).
- Quit SYSTM, quit MyWhoosh, and switch off the PC's Bluetooth. Each time, the Virtual Trainer must advertise again. If iOS reports no unsubscribe on a drop, add an "Advertise again" button ([#15](https://github.com/Alexey-Stp/my_ride_control/issues/15)).
- Switch the iPhone's Bluetooth off and on: the Virtual Trainer comes back.
- With nRF Connect on another device, check what the Virtual Trainer advertises (name, `0x1826`) and whether iOS itself serves a Device Information service (§5.1).

### Step 2: Hub, read only
*In the combined build* the Bridge also sends the Hub its connect sequence (on the native path: RideOn, init, flat grade, PhysicalParam with gear 12; with Gears off: a flat-road `0x11`). Nothing else goes to the Hub unless the rider shifts or an External App sends a command.
- The Hub's firmware revision and the presence of Zwift's service are logged, and the screen shows which control path would be used.
- Does SYSTM show power and cadence from FTMS alone? If not, the Cycling Power service is the cheap fallback ([#5](https://github.com/Alexey-Stp/my_ride_control/issues/5)). Check MyWhoosh too.
- Switch the iPhone's Bluetooth off and on, and switch the Hub off and on: the Hub comes back by itself.

### Step 3: Shifters (gear on screen only; nothing is sent to the Hub)
*In the combined build* each Shift on the native path also goes to the Hub as a gear write, so it's felt in the pedals. With Gears off, Shifts do nothing (§4.2): the gear stays put and the log says "Gears off: Shift ignored". The checks here are about the Shifters; how the gears feel is step 4.
- **Click right pod:** `+` shifts up, `B` shifts down, and holding either gives one Shift ([#10](https://github.com/Alexey-Stp/my_ride_control/issues/10)).
- **Click sleep:** leave the right pod untouched for 2 minutes with the left pod switched on nearby. Does it fall asleep on iOS? If it does, add the reset after 55 s without a press (§5.3) ([#15](https://github.com/Alexey-Stp/my_ride_control/issues/15)).
- **Di2:** does iOS ask for the passkey (`000000`) on first connect? Log the raw D-FLY bytes for one press, two and three quick presses and a long press, and confirm that the left and right hood buttons send Ch.1 and Ch.2 ([#10](https://github.com/Alexey-Stp/my_ride_control/issues/10)).
  - **The long press matters.** If holding a button sends `1x` and then `2x`, the decoder in §5.4 gives two Shifts for one press. In that case, change it so a `2` straight after a `1` on the same channel gives none.
  - Log the derailleur's advertised name and services. The scan rule in §5.4 expects a name starting with `RDR`.
- Does the press that wakes a sleeping Click or Di2 count as a Shift?
- The Click and Di2 firmware revisions are logged.

### Step 4: Native gears without an External App
- The Hub's reply to `RideOn 02 01` is logged; the Bridge must not depend on it.
- How the native gears feel across the range.
- The gear read-back (`00 08 88 04`) matches each gear sent.
- The Hub keeps sending FTMS Indoor Bike Data after the native handshake, because the Virtual Trainer's ride data comes from it.

### Step 5: External App control
- SIM through SYSTM's Level mode and through MyWhoosh. Shifts change resistance at once.
- ERG through SYSTM:
  - whether ERG holds after the native handshake;
  - if it doesn't, whether the native power target (`04 18 <varint W>`) does;
  - that the Hub leaves ERG when it gets a native grade, and enters ERG on FTMS `0x05` after native SIM.
- 0 W in MyWhoosh's free-ride parts, plus Reset and Stop: each leaves a flat road with gears.
- Quit the External App mid-ERG: the Hub goes to a flat road with the gear kept ([#15](https://github.com/Alexey-Stp/my_ride_control/issues/15)).
- Ride a 20-minute ERG block: the Hub link holds, or comes back by itself if it drops.
- Ride one MyWhoosh climb at Gradient Feel 50 % and at 100 %, and pick one ([#13](https://github.com/Alexey-Stp/my_ride_control/issues/13)).
- Ride SYSTM's Half Monty end to end.

## 8. Rider's setup checklist

- **On the Mac, once:**
  - `brew install xcodegen`.
  - Sign in to Xcode with your Apple ID (Settings › Accounts). This creates your free Personal Team.
  - Copy `Local.xcconfig.example` to `Local.xcconfig` and fill in your team ID and a bundle prefix of your own, such as `com.yourname`. The team ID is the Organizational Unit of your "Apple Development" certificate in Keychain Access.
- **On the iPhone, once:** turn on Developer Mode (Settings › Privacy & Security). After the first install, trust your developer certificate (Settings › General › VPN & Device Management).
- **On the Mac, after each pull:** `xcodegen generate`, then build and install from Xcode.
- **Every 7 days:** with a free Apple ID the app stops launching after 7 days. Connect the iPhone and run the app from Xcode again. A paid Apple Developer account would make this once a year.
- Close Zwift, Zwift Companion, E-TUBE and nRF Connect while the Bridge runs. The Hub, the Click and the Di2 each take one Bluetooth connection, and E-TUBE's connection mode silences D-FLY.
- Pair the External App only with the Virtual Trainer, never with the Hub (over Bluetooth or ANT+). Don't pair the iPhone in Windows Settings; SYSTM connects inside the app.
- In MyWhoosh, turn Virtual Shifting (MyShift) off. Gradient Feel defaults to 50 %.
- **Di2:** use the hood buttons (Shimano's defaults: left Ch.1, right Ch.2) and leave the main levers alone on the trainer, because a real shift on the Cog can reportedly drop the chain. The alternative is BikeControl's trainer layout (all four paddles on D-FLY), which must be undone in E-TUBE before riding outdoors.
- Keep the Bridge on screen while riding. The screen stays awake by itself.

## 9. Decisions behind this spec

| Ticket | Gist |
|---|---|
| [Zwift Click BLE protocol](https://github.com/Alexey-Stp/my_ride_control/issues/3) | Plaintext path with no crypto; the v2 left pod is locked and the right pod never is |
| [Shimano Di2 12-speed as a shift input](https://github.com/Alexey-Stp/my_ride_control/issues/4) | D-FLY on `0x18EF`/`0x2AC2`, OS pairing only |
| [What SYSTM and MyWhoosh send over FTMS](https://github.com/Alexey-Stp/my_ride_control/issues/5) | `0x11` and `0x05` only; MyWhoosh needs Feature bit 14 |
| [iOS as an FTMS peripheral](https://github.com/Alexey-Stp/my_ride_control/issues/6) | Name and `0x1826` only; latest-value outbox |
| [Zwift Hub One: FTMS support and native shifting](https://github.com/Alexey-Stp/my_ride_control/issues/7) | Standard FTMS plus Zwift's unencrypted native gears |
| [Fingerprint the devices with nRF Connect](https://github.com/Alexey-Stp/my_ride_control/issues/2), [Try the Hub One's native gears alongside FTMS](https://github.com/Alexey-Stp/my_ride_control/issues/12) | Dropped in favour of tested open-source code |
| [How a Virtual Gear changes resistance in each Control Mode](https://github.com/Alexey-Stp/my_ride_control/issues/9) | Native gears only; ERG over FTMS; LEVEL dropped |
| [How the Virtual Trainer answers Control Point commands](https://github.com/Alexey-Stp/my_ride_control/issues/11) | Answer at once, locally; one External App at a time |
| [MyWhoosh: Bridge gears or MyWhoosh's own shifting?](https://github.com/Alexey-Stp/my_ride_control/issues/13) | The Virtual Gear is the only gearing |
| [Shift mapping and debounce for the Click, Di2 and on-screen buttons](https://github.com/Alexey-Stp/my_ride_control/issues/10) | Right pod only, fixed D-FLY channels, one Shift per press |
| [Project layout and how to test](https://github.com/Alexey-Stp/my_ride_control/issues/8) | XcodeGen, one pure-Swift core, Virtual Trainer built first |
| [Connecting, reconnecting and what the Bridge remembers](https://github.com/Alexey-Stp/my_ride_control/issues/15) | Known Devices, a connection request always waiting, flat road when the app leaves |

# iOS as an FTMS peripheral

Research for [#6](https://github.com/Alexey-Stp/my_ride_control/issues/6). Researched 2026-12-01 against Apple's CoreBluetooth docs (current), the archived Core Bluetooth Programming Guide, Apple's Accessory Design Guidelines R32 Update 1 (2026-10-30), WWDC 2017 session 712 slides, Bluetooth Core 5.4, the Fitness Machine Service (FTMS) v1.0 spec, Microsoft WinRT docs, Wahoo support, Apple Developer Forums answers from Apple engineers, and the iOS source of qdomyos-zwift (QZ).

Terms follow [GLOSSARY.md](../../GLOSSARY.md): Bridge, Real Trainer, Virtual Trainer, External App, Shifter.

**Confirmed** = a cited primary source states it. **Inferred** = my reading of the sources or of prior-art code; it needs an on-device check. Source keys such as [A1] are listed at the end.

## Short answer

- **It works.** A foreground iPhone app can publish a Fitness Machine Service (0x1826) with every FTMS characteristic, take Control Point writes, and send notifications and indications. The same app can also be a central to the Real Trainer and Shifters. QZ has shipped this on iOS for years, with Zwift running on a PC or Apple TV as the External App. ([A2], [A25], [Q1])
- **Advertising is the weak spot.** An app can advertise only a local name and service UUIDs: 28 bytes, best effort ([A1]). That means:
  - **No Service Data.** FTMS makes its "Indoor Bike" Service Data AD mandatory ([B3] §3.1), and the Virtual Trainer cannot send it.
  - **The name may not be seen.** The local name can end up in the scan response. iOS 26 has been reported to cut a 17-character name (as long as "VirtualCog Bridge") to 6–7 characters ([F6], [F7]). Windows scans passively by default, so it never asks for the scan response ([M2]).
  - **Service UUID 0x1826 is the reliable handle** for External Apps to find the Virtual Trainer.
- **The GATT server is the iPhone's, not the app's.** iOS owns the GAP service, so the Device Name is not the Bridge's to set ([A26] §57.14); it is most likely the iPhone's own name (Inferred). Apple centrals show the cached GAP name after the first connection ([F5]). The iPhone also exposes iOS's own services (Battery, Current Time, ANCS) and sends Service Changed when its database changes ([A26] §57.12.4, §57.14).
- **Characteristics.**
  - Give a value only to characteristics that are read-only and never change. Everything else is `nil` and answered in the read and write callbacks ([A8]).
  - iOS creates the CCCDs. Subscriptions reach the app only as subscribe and unsubscribe events ([A11]).
  - Call `respond(to:withResult:)` exactly once per callback, using the first request of the array ([A6]).
- **Sending.** `updateValue` returns `false` whenever the transmit queue is full, and in practice the queue fills after one or two packets ([F1], [F2]). Resend from `peripheralManagerIsReady(toUpdateSubscribers:)` ([A3], [A4]). iOS handles indication confirmations itself; there is no confirmation callback.
- **Load.** 4 Hz Indoor Bike Data plus occasional Control Point indications is far below what a BLE link carries, so it is comfortable (Inferred). It needs a latest-value outbox that never drops a Control Point response.
- **Both roles in one app.** Supported ([A25]). Apple does not publish a connection limit; handle `connectionLimitReached` ([F3], [F4]).
- **Pairing.** Windows External Apps neither need nor want it. GATT works unpaired on Windows ([M1]). Wahoo tells SYSTM users to connect in the app, not in the OS Bluetooth settings ([W1]). QZ's iOS FTMS uses plain, unencrypted permissions ([Q1]).
  - FTMS v1.0 nominally lists "Encryption" for the Control Point ([B3] Table 4.1). Recommend not requiring it.
  - A bond a user creates by pairing in Windows Settings can only be removed by forgetting the device in iOS Settings; the app cannot do it ([F9]).
- **Apple TV.** A tvOS app is foreground-only and central-only, with 2 simultaneous BLE connections per Apple's WWDC 2017 slides ([A27]). The Virtual Trainer takes one of them.

## 1. Advertising

### What can go in the packet (Confirmed)

- `startAdvertising` accepts only `CBAdvertisementDataLocalNameKey` and `CBAdvertisementDataServiceUUIDsKey`. Any other key is an error ([A1], [A24]).
- **Space in the foreground** ([A1]):
  - The app gets up to 28 bytes of the initial advertisement for any mix of the two keys.
  - If that is used up, there are 10 more bytes in the scan response, usable only for the local name.
  - Neither figure counts the 2-byte header per AD type.
  - Service UUIDs that don't fit go to an "overflow" area that only iOS devices scanning for them can see.
- **In the background** the name is not advertised and all UUIDs move to overflow ([A1]). The map already rules out background running.
- **Best effort:** other apps on the phone may be advertising at the same time ([A1], [A23]).
- **What the Virtual Trainer can't advertise:** Service Data, Manufacturer Data, TX Power, Appearance.
  - FTMS §3.1 makes a Service Data AD mandatory: Flags bit 0 "Fitness Machine Available" plus a Fitness Machine Type field whose bit 5 is "Indoor Bike Supported" ([B3]). iOS can't send it.
  - **Inferred:** an External App that filters on that AD would never list the Virtual Trainer. Zwift evidently doesn't, since QZ advertises only a name and UUIDs ([Q1] L366-383). Whether SYSTM or MyWhoosh do is open.
- Advertise only primary services ([A24]). A 16-bit UUID costs 2 bytes, so 0x1826, plus 0x1818 if the Cycling Power question goes that way, fits easily.

### Where the name actually ends up

- **On paper it fits.** "VirtualCog Bridge" is 17 bytes, and 0x1826 adds 2: 19 bytes, or 23 with AD headers. That is within the documented 28 bytes (Inferred from [A1]).
- **Observed behaviour is different.**
  - On iOS 18.5, a developer's sniffer showed the local name in the scan response (SCAN_RSP), not the main packet ([F7]).
  - On iOS 26 the name has been seen cut to 6–7 bytes in the main packet, sent as a shortened name, with Manufacturer Specific Data added to the scan response ([F7]). One report is exactly a 17-character name cut to 7 ([F6]).
  - An Apple DTS engineer called it a behaviour change under investigation. He also said N1-chip iPhones (iPhone 17) changed BLE behaviour in places the spec allows more than one reading ([F6], [F7], [F8]).
  - Confirmed that these reports exist; not confirmed for the iOS version on the owner's phone.
- **Windows:** `BluetoothLEAdvertisementWatcher` scans passively by default. Scan-response data arrives only with active scanning ([M2]).
- **Inferred:** a Windows External App may see only the main packet. It gets 0x1826, and possibly a truncated name or no name.
- **Spec consequences:**
  - Discovery must rely on 0x1826.
  - Treat the name as cosmetic, or choose a local name of about 6 characters or fewer.
  - Check with nRF Connect on a PC or Android phone which packet carries the name and whether it is shortened (fits ticket #2).

### Which name Windows and tvOS show

- **The Bridge can't set the GAP Device Name (Confirmed).** iOS implements the Generic Access and Generic Attribute services itself, and third-party apps "shall not" publish them ([A26] §57.14).
- **Inferred:** the GAP Device Name the iPhone serves is its user-visible name (Settings > General > About > Name). Read 0x2A00 with nRF Connect to confirm.
- **Apple centrals, including tvOS (Confirmed for iOS by an Apple engineer; Inferred for tvOS, which uses the same stack):**
  - A peripheral that has never connected is reported under its advertised name.
  - Once connected, iOS reads the GAP name, caches it, and reports the cached name on later discoveries ([F5]).
  - So after the first ride, an Apple TV app that shows `peripheral.name` will likely list the Virtual Trainer under the iPhone's name.
- **Windows:** its BLE stack keeps a system-wide per-device cache of GATT attributes ([M3]). Microsoft documents no rule for whether apps show the advertised LocalName or the cached device name, and what SYSTM displays is unknown. Open: test it.
- **Zero-code mitigation (Inferred):** give the iPhone a recognisable name.

## 2. Setting up the FTMS characteristics

### Lifecycle (Confirmed)

- Call `CBPeripheralManager` methods only in `.poweredOn` ([A2], [A10]).
- **Below `.poweredOn`,** advertising stops and connected centrals are dropped. Reaching `.poweredOff` clears the local GATT database, so the app must re-add its services and restart advertising ([A10]).
- `add(_:)` publishes a service and `peripheralManager(_:didAdd:error:)` reports the result ([A9]). Once published, a service is cached and can't be changed ([A23]).
- **Order:** publish first, then advertise ([A23]).
  - **Inferred hazard:** advertising before all `didAdd` callbacks succeed lets a central connect to a half-built database. Another iOS FTMS bridge waits for every service for this reason ([U1] L227-229, L440-441).
  - QZ calls `startAdvertising` from every `didAdd` callback, once per service ([Q1] L359-383). Repeat calls likely fail with `CBError.alreadyAdvertising` ([A20]; Inferred). The spec should start advertising once.
- **The GATT database is shared by all apps on the device.** `removeAllServices()` removes only this app's services ([A17]).
- `NSBluetoothAlwaysUsageDescription` is required in Info.plist ([A21]). Check `CBManager.authorization` in the state callback ([A21b]).

### Static vs dynamic values (Confirmed)

- **Static:** a non-nil `value` is cached, and the characteristic is forced to read-only.
- **Dynamic:** anything writeable, or anything that changes while the service is published, must have `value: nil`. Core Bluetooth then calls `didReceiveRead` or `didReceiveWrite` for each request ([A8], [A23]).

FTMS Table 4.1 says properties not listed as mandatory or optional are excluded ([B3]). Mapped to Core Bluetooth:

| FTMS characteristic | UUID | FTMS properties | Core Bluetooth properties / permissions | Value |
|---|---|---|---|---|
| Fitness Machine Feature | 0x2ACC | Read (M) | `.read` / `.readable` | Static if fixed; `nil` if it should depend on the Real Trainer, which connects after publishing |
| Indoor Bike Data | 0x2AD2 | Notify | `.notify` / no read permission needed | `nil` |
| Training Status | 0x2AD3 | Read, Notify (O) | `.read, .notify` / `.readable` | `nil` |
| Supported Resistance Level Range | 0x2AD6 | Read (if resistance target supported) | `.read` / `.readable` | Static |
| Supported Power Range | 0x2AD8 | Read (if power target supported) | `.read` / `.readable` | Static |
| Fitness Machine Control Point | 0x2AD9 | Write, Indicate | `.write, .indicate` / `.writeable` | `nil` |
| Fitness Machine Status | 0x2ADA | Notify (mandatory once the Control Point exists, §4.17) | `.notify` | `nil` |

QZ departs from the table in two places: it adds `.notify` to the Control Point and `.read` to Indoor Bike Data ([Q1] L187, L194). The spec should follow FTMS exactly. The "no read permission" row matches another bridge's notify-only setup ([U1]; Inferred to work).

### CCCD and subscriptions

- **Confirmed:** iOS creates the CCCD and the extended-properties descriptor itself. An app can add only User Description and Presentation Format descriptors ([A11]).
- **Confirmed:** CCCD writes reach the app as `peripheralManager(_:central:didSubscribeTo:)` and `didUnsubscribeFrom`, per central and per characteristic ([A28], [A29]). `subscribedCentrals` lists the current subscribers ([A12]).
- **No connect or disconnect callback** on the peripheral side. The delegate covers state, adding services, advertising, subscriptions, reads and writes, and L2CAP only ([A30]). An Apple DTS engineer confirms there is no peripheral-side event for a central's failed connection ([F9]).
  - The Bridge knows an External App is there only through its reads, writes and subscriptions.
  - **Inferred:** iOS sends `didUnsubscribeFrom` when a subscribed central drops. Verify it, and also time out when Control Point traffic and subscriptions go silent.
- **FTMS error rules** ([B3] §4.16.3):
  - A Control Point write while its CCCD isn't set for indications gets ATT error 0xFD, "CCCD Improperly Configured".
  - A write while a procedure is in progress gets 0xFE, "Procedure Already In Progress".
  - The Bridge can detect the first case by checking whether `controlPoint.subscribedCentrals` contains `request.central` ([A12], [A13]).
  - `CBATTError.Code` lists only the standard ATT errors, not 0xFD or 0xFE ([A19]). Whether a raw 0xFD passed to `respond(to:withResult:)` reaches the wire is **unverified**. Hand this to #11 and test with nRF Connect.

### Answering reads and writes (Confirmed)

- Call `respond(to:withResult:)` exactly once per `didReceiveRead` and once per `didReceiveWrite` ([A5], [A6], [A7]).
- **For writes,** pass the first request of the array, and treat the array all-or-nothing ([A6], [A23]).
- **For reads,** check `offset` and set `request.value` ([A23]).
- A client sends nothing else to a server until the response arrives ([B1] §3.3.2). **Inferred:** call `respond` at once; never wait for the Real Trainer before answering the External App.
- **FTMS ordering** ([B3] §4.16.4): a successful write response starts the Control Point procedure. When it completes, the server indicates the Control Point with 0x80, the request op code and a result code.
- **What QZ does:** it responds, then immediately indicates `[0x80, op, 0x01]` ([Q1] L447-454). It added that indication in December 2021 in the commit labelled for issue #540, where Zwift had stopped changing the resistance target with the gradient ([Q2], [Q2b]). The causal link is Inferred.

## 3. Sending notifications and indications

- **Confirmed:** `updateValue(_:for:onSubscribedCentrals:)` returns `false` when the transmit queue is full ([A3]). Core Bluetooth later calls `peripheralManagerIsReady(toUpdateSubscribers:)`, and the app resends then ([A4]). Apple DTS describes the loop: send while `true`, and on `false` wait for the callback ([F1]).
- **The queue is shallow in practice.**
  - A developer saw only the first call succeed, then `false` until the callback, even with 1-byte payloads ([F2]).
  - Another iOS FTMS bridge found its heart-rate notifications starved until it kept the latest unsent payload for each characteristic and resent it from the callback ([U1] L88-92, L148-158, L515-531).
  - QZ ignores the return value when it sends the Control Point response ([Q1] L454), so a busy queue can drop it silently. **Inferred:** avoid that pattern.
- **Size (Confirmed):** a value longer than the central's `maximumUpdateValueLength` is truncated ([A3], [A14]). The default LE ATT_MTU is 23 ([B2] §5.2.1), and an indication carries at most ATT_MTU−3 = 20 bytes ([B1] §3.4.7.2).
  - FTMS splits a record larger than the MTU across notifications using the More Data bit ([B3] §4.1, §4.19).
  - **Inferred:** keep Indoor Bike Data at 20 bytes or less and MTU never matters. Flags, speed, cadence, resistance and power come to about 10 bytes.
- **Indications (Confirmed in the Bluetooth spec)** ([B1] §3.3.2, §3.4.7.2):
  - A server must not send another indication to the same client until the previous confirmation arrives.
  - Notifications have no flow control and can be sent while an indication is outstanding.
  - Core Bluetooth has no "indication confirmed" callback ([A30]). **Inferred:** iOS holds later indications until the confirmation comes, and `true` from `updateValue` means "queued", not "confirmed".
- **Targeting:** with `nil` for the centrals parameter, the update goes to every subscribed central ([A3]). **Inferred:** send a Control Point response only to `[request.central]`.
- **Rate.**
  - FTMS says Indoor Bike Data is "typically" sent once per second ([B3] §4.9.1).
  - QZ runs a 0.2 s timer that rotates through 4–5 characteristics, about 1 Hz each ([Q1] L765-773, L887-941). It raised that timer from 1 s to 0.2 s in 2022 ([Q5]).
  - The other iOS bridge notifies at 2 Hz ([U1] L43).
- **Is 4 Hz comfortable? Inferred yes.**
  - The load is 4 × 20 bytes, about 0.6 kbit/s, plus an indication only when the External App writes.
  - Apple's accessory guidelines allow connection intervals from 15 ms up to 2 s ([A26] §57.6). Even at 100 ms there are 10 connection events a second.
  - The central (the Windows PC or Apple TV) picks the interval; an iOS app can't ([F2]). `setDesiredConnectionLatency` is a hint without guarantees ([A15]).
- **FTMS §4.18 (Confirmed):** a time-sensitive notification that failed to send must not be stored and replayed later ([B3]). With the shallow queue, this argues for a latest-value outbox: one pending value per characteristic, overwritten by fresher data, and Control Point responses sent first and never dropped.

## 4. Central and peripheral in one app

- **Confirmed:** Core Bluetooth supports apps that implement both roles. Background modes and state restoration exist for "central role, peripheral role, or both" ([A25]). Apple's WWDC 2017 slides list iOS as supporting central and peripheral ([A27]).
- **Prior art:** QZ runs both roles in one iOS app. It connects to the gym equipment and feeds those values into its FTMS peripheral ([Q1] L44-55). QZ's caveat that some Android phones can't do both roles is Android-only ([Q4]).
- **Connection limits (Confirmed):** Apple does not publish the number of simultaneous connections. It varies by device, model and iOS version, and by other apps' connections. Detect the limit with `CBError.connectionLimitReached` ([F3], [F4], [A20]).
- **Budget (Inferred):** Real Trainer 1 + Zwift Click 1–2 + Di2 1 + External App 1 = 4–5 links. The phone's own Apple Watch and AirPods links share the same controller.
- **Queue (Confirmed):** with a `nil` queue, Core Bluetooth delivers events on the main queue ([A23]). **Inferred:** give the peripheral manager its own serial queue, so SwiftUI work can't delay `respond` or `updateValue`.

## 5. Windows and pairing

- **What FTMS says (Confirmed):** v1.0 Table 4.1 lists the Control Point's security permission as "Encryption" and every other characteristic as "None" ([B3]). Errata Correction 23224 is mandatory but titled "Update Conformance Section"; its contents weren't checked.
- **What encryption would mean on iOS (Confirmed):**
  - Requiring encryption means `writeEncryptionRequired` or the `...EncryptionRequired` properties.
  - Core Bluetooth then tries to pair when a central touches the characteristic ([A16], [A24]).
  - Apple's accessory guidelines say pairing should follow an ATT "Insufficient Authentication" error ([A26] §57.10).
- **What Windows apps expect:**
  - Windows GATT APIs work with unpaired devices, for example a `DeviceWatcher` over `GetDeviceSelectorFromPairingState(false)`, or `FromBluetoothAddressAsync` after an advertisement watcher ([M1]).
  - Wahoo: SYSTM connects sensors from its own device-connection screen. Sensors connected through the computer's Bluetooth settings should be removed ([W1], [W2]).
  - QZ's wiki tells iOS users to unpair their devices in Bluetooth settings ([Q4]).
  - QZ and the other iOS bridge both use plain `.writeable` Control Points with no encryption ([Q1] L187-192, [U1]).
- **Conclusion (Inferred):** Windows External Apps don't expect pairing, and the Virtual Trainer should not require encryption. This departs from FTMS Table 4.1 but matches shipping prior art.
- **If a bond gets created anyway** (the user pairs in Windows Settings), the Bridge has no API to remove it. The user must forget the device in iOS Settings ([F9]).
- **Windows GATT cache.** The cache is system-wide and invalidated when the remote device indicates a service change, or when it is unpaired ([M3]). iOS implements Service Changed because its database "can change at any time" ([A26] §57.14). For an unbonded client the Core spec makes the cache valid only for the current connection ([B2] §2.5.2).
  - **Inferred:** keep the Bridge's services and their order identical across launches. If the layout changes during development, remove the device on the PC or toggle the PC's Bluetooth.
- **Addresses (Inferred):** the iPhone advertises with a random device address ([A26] §57.8). An unpaired PC may see a new address on a later session, so an External App's "remembered device" may not reconnect by itself, and you choose the Virtual Trainer again.
- **Hardware (prior art):** QZ's wiki warns that not all PC Bluetooth dongles work with Zwift ([Q4]).

## 6. Gotchas the spec must handle

1. **Services first, then advertise once.** Start advertising only after every `didAdd` succeeds. Re-add and re-advertise after a power-off ([A10], [A23]).
2. **Shared GATT database.** iOS publishes its own services next to the Bridge's: GAP, GATT, Battery, Current Time, ANCS, and HID. Third-party apps must not publish those ([A26] §57.12.4, §57.14). `CBError.uuidNotAllowed` exists, probably for this case ([A20]; Inferred). Whether iOS already serves a Device Information Service is unverified; check in nRF Connect before adding one.
3. **Name.** The GAP name is the iPhone's (Inferred). The advertised name may be truncated, or sit in a scan response Windows never requests. See §1.
4. **Two centrals subscribe**, for example SYSTM on the PC and a second app.
   - `updateValue(..., onSubscribedCentrals: nil)` sends to both ([A3]), and each central has its own `maximumUpdateValueLength` ([A14]).
   - Address Control Point responses to `request.central`.
   - FTMS ties control permission to one connection, via Request Control ([B3] §4.16.2.1). Rejecting a second controller belongs to #11.
   - **Inferred:** stop advertising once an External App subscribes to the Control Point. Apple says to advertise only when needed ([A24]), and existing connections survive `stopAdvertising`.
5. **Foreground only.**
   - Without the `bluetooth-peripheral` background mode, the services stop working while the app is in the background or suspended, and centrals get errors ([A2]).
   - Background advertising drops the name and moves UUIDs to overflow ([A1]).
   - Reads and writes may fail when the owning app isn't in the foreground ([A26] §57.14).
   - Keep the screen on with `isIdleTimerDisabled` ([A22]).
6. **State restoration doesn't apply.** It is opt-in through a restore identifier and only matters when iOS relaunches a terminated app in the background ([A18], [A25]). A foreground-only Bridge should not opt in.
7. **No connect, disconnect or indication-confirmed callbacks** on the peripheral side ([A30], [F9]). Track presence from subscriptions and traffic.
8. **Shallow transmit queue.** Keep a latest-value outbox, and never drop a Control Point response ([A3], [A4], [F1], [F2]).
9. **BLE behaviour is still changing** on iOS 26 and N1-chip iPhones ([F6], [F7], [F8]). Test on the actual phone and iOS version.
10. **Apple TV** (WWDC 2017): foreground app only, central role only, 2 simultaneous connections, 30 ms minimum connection interval ([A27]). The Virtual Trainer uses one of those two connections.
11. **The External App can't run on the Bridge's iPhone.** QZ's wiki says Zwift on the same iPhone can't use QZ ([Q4]).

## 7. Prior art

**qdomyos-zwift** (`src/ios/virtualbike_zwift.swift`, [Q1]) is the main reference.

- **GATT and advertising:**
  - On `.poweredOn` it publishes FTMS, Heart Rate, CSC and Cycling Power services. Feature, Supported Resistance Level Range and Training Status have static values, and the rest are dynamic.
  - It advertises the local name "QZ" plus the 16-bit UUIDs.
- **Writes:** it handles only `requests.first`. It responds `.success`, then indicates `0x80 op 0x01` for any op code.
- **Notifications:** a round-robin timer sends one characteristic per tick.
- **Problems it hit:**
  - Zwift stopped changing the resistance target with the gradient until QZ began indicating Control Point responses (Jan 2022, [Q2], [Q2b]).
  - In Dec 2021 it renamed the advertisement to a Wahoo KICKR-style name because "Zwift seems that filter QZ devices". The next day it reverted to "QZ" in the same commit that added the Control Point response ([Q3], [Q2]).
  - Its notify timer was raised from 1 s to 0.2 s ([Q5]).
  - In Nov 2026 it fixed coalescing so the External App's latest load command wins over an older unread one ([Q6]).
  - Its wiki says to unpair iOS devices in Bluetooth settings and to run Zwift on a different device ([Q4]).
- **Patterns to avoid:**
  - `startAdvertising` called from every `didAdd`.
  - Ignoring `updateValue`'s return value for Control Point responses.
  - Sending Control Point responses to all subscribers.
  - A single `connected` flag cleared by any unsubscribe ([Q1] L752-763).

**Upcycle** (louiskl/upcycle-source, `PitPatBridge/FTMSPeripheralManager.swift`, [U1]) is a small, recent iOS bridge from a proprietary exercise bike to FTMS. Its comments name MyWhoosh and Zwift as External Apps.

- **Patterns worth copying:**
  - Advertise only after all services are added.
  - Keep a per-characteristic pending payload, resent from `peripheralManagerIsReady`.
  - Use notify-only Indoor Bike Data.
  - Keep the local name short ("Upcycle Bike", 12 characters) so the 31-byte packet holds the UUIDs.
- **Weak spots:**
  - It indicates Control Point responses to all subscribers and ignores `false` on them.
  - It queues the indication before calling `respond(to:withResult:)` (`didReceiveWrite` at L468 calls the handler first). That is the reverse of the FTMS order, where the write response starts the procedure and the indication ends it ([B3] §4.16.4).

**Apple's sample** "Transferring Data Between Bluetooth Low Energy Devices" shows `CBPeripheralManager` flow control end to end ([A31]).

## Questions this raises for the map

- **Do SYSTM (Windows) and MyWhoosh list a trainer that lacks the FTMS Service Data AD?** iOS can't send it. Zwift doesn't need it (QZ). Belongs with #5 or the on-device test plan.
- **What does the owner's iPhone actually advertise for "VirtualCog Bridge"?** Which packet carries the name, and is it shortened? Belongs with #2 (nRF Connect). A truncated name would argue for a shorter local name, about 6 characters or fewer.
- **Which name does SYSTM display:** the advertised name or the iPhone's name?
- **Does `respond(to:withResult:)` with a raw 0xFD or 0xFE value reach the wire?** Belongs with #11. If not, the spec needs a fallback for writes from a central that isn't subscribed to the Control Point.
- **Should the Bridge stop advertising once an External App holds control?** This prevents a second External App connecting; decide in #11 or the resilience work.

## Sources

Apple, current documentation (developer.apple.com/documentation/corebluetooth/…)

- [A1] `startAdvertising(_:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/startadvertising(_:)
- [A2] `CBPeripheralManager` overview: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager
- [A3] `updateValue(_:for:onSubscribedCentrals:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/updatevalue(_:for:onsubscribedcentrals:)
- [A4] `peripheralManagerIsReady(toUpdateSubscribers:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanagerisready(toupdatesubscribers:)
- [A5] `respond(to:withResult:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/respond(to:withresult:)
- [A6] `peripheralManager(_:didReceiveWrite:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:didreceivewrite:)
- [A7] `peripheralManager(_:didReceiveRead:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:didreceiveread:)
- [A8] `CBMutableCharacteristic.init(type:properties:value:permissions:)`: https://developer.apple.com/documentation/corebluetooth/cbmutablecharacteristic/init(type:properties:value:permissions:)
- [A9] `add(_:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/add(_:)
- [A10] `peripheralManagerDidUpdateState(_:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanagerdidupdatestate(_:)
- [A11] `CBMutableDescriptor`: https://developer.apple.com/documentation/corebluetooth/cbmutabledescriptor
- [A12] `CBMutableCharacteristic.subscribedCentrals`: https://developer.apple.com/documentation/corebluetooth/cbmutablecharacteristic/subscribedcentrals
- [A13] `CBATTRequest.central`: https://developer.apple.com/documentation/corebluetooth/cbattrequest/central
- [A14] `CBCentral.maximumUpdateValueLength`: https://developer.apple.com/documentation/corebluetooth/cbcentral/maximumupdatevaluelength
- [A15] `setDesiredConnectionLatency(_:for:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/setdesiredconnectionlatency(_:for:)
- [A16] `CBAttributePermissions`: https://developer.apple.com/documentation/corebluetooth/cbattributepermissions
- [A17] `removeAllServices()`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanager/removeallservices()
- [A18] `peripheralManager(_:willRestoreState:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:willrestorestate:)
- [A19] `CBATTError`: https://developer.apple.com/documentation/corebluetooth/cbatterror-swift.struct
- [A20] `CBError` (`alreadyAdvertising`, `connectionLimitReached`, `uuidNotAllowed`): https://developer.apple.com/documentation/corebluetooth/cberror-swift.struct
- [A21] `NSBluetoothAlwaysUsageDescription`: https://developer.apple.com/documentation/bundleresources/information-property-list/nsbluetoothalwaysusagedescription
- [A21b] `CBManager.authorization`: https://developer.apple.com/documentation/corebluetooth/cbmanager/authorization-swift.type.property
- [A22] `UIApplication.isIdleTimerDisabled`: https://developer.apple.com/documentation/uikit/uiapplication/isidletimerdisabled
- [A28] `peripheralManager(_:central:didSubscribeTo:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:central:didsubscribeto:)
- [A29] `peripheralManager(_:central:didUnsubscribeFrom:)`: https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate/peripheralmanager(_:central:didunsubscribefrom:)
- [A30] `CBPeripheralManagerDelegate` (full list of callbacks): https://developer.apple.com/documentation/corebluetooth/cbperipheralmanagerdelegate
- [A31] Sample, Transferring Data Between Bluetooth Low Energy Devices: https://developer.apple.com/documentation/corebluetooth/transferring-data-between-bluetooth-low-energy-devices

Apple, guides, guidelines and WWDC

- [A23] Core Bluetooth Programming Guide, Performing Common Peripheral Role Tasks: https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/PerformingCommonPeripheralRoleTasks/PerformingCommonPeripheralRoleTasks.html
- [A24] Core Bluetooth Programming Guide, Best Practices for Setting Up Your Local Device as a Peripheral: https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/BestPracticesForSettingUpYourIOSDeviceAsAPeripheral/BestPracticesForSettingUpYourIOSDeviceAsAPeripheral.html
- [A25] Core Bluetooth Programming Guide, Core Bluetooth Background Processing for iOS Apps: https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html
- [A26] Accessory Design Guidelines for Apple Devices, R32 Update 1 (2026-10-30), chapter 57 "Bluetooth Low Energy" (§57.6 connection parameters, §57.8 privacy, §57.10 pairing, §57.12.4 available services, §57.14 GATT server): https://developer.apple.com/accessories/Accessory-Design-Guidelines.pdf
- [A27] WWDC 2017 session 712 "What's New in Core Bluetooth", slides (platform table: iOS/macOS central + peripheral, 15 ms minimum interval; tvOS foreground only, central only, 2 connections, 30 ms): https://devstreaming-cdn.apple.com/videos/wwdc/2017/712jqzhsxoww3zn/712/712_whats_new_in_core_bluetooth.pdf (session page https://developer.apple.com/videos/play/wwdc2017/712/)

Apple Developer Forums (answers by Apple engineers unless noted)

- [F1] updateValue / peripheralManagerIsReady usage pattern (DTS, Aug 2025): https://developer.apple.com/forums/thread/796390
- [F2] Peripheral throughput low because updateValue returns false. The OP's observations; DTS (Feb 2025) says only the connecting accessory can request interval, MTU or PHY: https://developer.apple.com/forums/thread/774300
- [F3] Maximum number of connections is not published (DTS, Oct 2024): https://developer.apple.com/forums/thread/766537
- [F4] Use `connectionLimitReached` instead of assuming a number (Apple engineer, Jun 2025): https://developer.apple.com/forums/thread/786878
- [F5] Advertised name vs cached GAP name (Apple engineer, Nov 2015): https://developer.apple.com/forums/thread/25556
- [F6] iOS 26: 17-character local name truncated to 7 in ADV_IND (developer report; DTS reply Sep 2025): https://developer.apple.com/forums/thread/801718
- [F7] iOS 26 beta: local name truncated to 6 bytes and Manufacturer Data added to SCAN_RSP; on iOS 18.5 the name was in SCAN_RSP (developer report; DTS reply Jun 2025): https://developer.apple.com/forums/thread/789025
- [F8] BLE behaviour changes on N1-chip iPhones (DTS, Feb 2026): https://developer.apple.com/forums/thread/815922
- [F9] Bonds when the app is the peripheral: no app API to remove keys, and no peripheral-side events (DTS, Jul 2026): https://developer.apple.com/forums/thread/839787

Bluetooth SIG

- [B1] Core Specification 5.4, Vol 3 Part F (ATT), §3.3.2 Sequential protocol, §3.4.7.2 Handle Value Indication: https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Core-54/out/en/host/attribute-protocol--att-.html
- [B2] Core Specification 5.4, Vol 3 Part G (GATT), §2.5.2 Attribute caching, §5.2.1 ATT_MTU (LE default 23), §7.1 Service Changed: https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Core-54/out/en/host/generic-attribute-profile--gatt-.html
- [B3] Fitness Machine Service v1.0 (2017-02-14): §3.1 Service Data AD, Table 4.1, §4.9.1, §4.16.2.1, §4.16.3, §4.16.4, §4.17, §4.18, §4.19. https://www.bluetooth.org/DocMan/handlers/DownloadDoc.ashx?doc_id=423422 (listed at https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0/)

Microsoft

- [M1] Bluetooth GATT Client (Windows apps): https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-client
- [M2] `BluetoothLEScanningMode` (Passive is the default; Active requests scan responses): https://learn.microsoft.com/en-us/uwp/api/windows.devices.bluetooth.advertisement.bluetoothlescanningmode
- [M3] `BluetoothCacheMode` (system-wide GATT cache, invalidated on service change or unpair): https://learn.microsoft.com/en-us/uwp/api/windows.devices.bluetooth.bluetoothcachemode

Wahoo

- [W1] SYSTM: My Bluetooth sensors aren't showing up ("Connect through the SYSTM app only"): https://support.wahoofitness.com/hc/en-us/articles/4402738896402-My-Bluetooth-sensors-aren-t-showing-up
- [W2] SYSTM: Connecting Bluetooth Sensors: https://support.wahoofitness.com/hc/en-us/articles/4402702687378

Prior art

- [Q1] qdomyos-zwift `src/ios/virtualbike_zwift.swift` at 3cccda7: https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/ios/virtualbike_zwift.swift
- [Q2] qdomyos-zwift commit 1f556508 "virtualbike/treadmill fixed on swift #540", adds the Control Point response indication: https://github.com/cagnulein/qdomyos-zwift/commit/1f556508f8771d123ac17af8041c75bb90272169
- [Q2b] qdomyos-zwift issue #540: https://github.com/cagnulein/qdomyos-zwift/issues/540
- [Q3] qdomyos-zwift commit 00873f3b, renames the advertisement to a Wahoo KICKR-style name: https://github.com/cagnulein/qdomyos-zwift/commit/00873f3b16955b92b298ebaa87b59b90670d5e54
- [Q4] qdomyos-zwift wiki, "I can't connect QZ to Zwift": https://github.com/cagnulein/qdomyos-zwift/wiki/I-can%27t-connect-QZ-to-Zwift
- [Q5] qdomyos-zwift commit c2235ffc, notify speed 1 s → 0.2 s: https://github.com/cagnulein/qdomyos-zwift/commit/c2235ffc7494fd7fd04b67feb0695a5593332888
- [Q6] qdomyos-zwift commit 3cccda7d, the app's latest command wins: https://github.com/cagnulein/qdomyos-zwift/commit/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb
- [U1] louiskl/upcycle-source `PitPatBridge/FTMSPeripheralManager.swift` at 6279fa9: https://github.com/louiskl/upcycle-source/blob/6279fa9b7455f8746bf4b7b4bc0d23e2fdc04366/PitPatBridge/FTMSPeripheralManager.swift

# Shimano Di2 12-speed (R8100) as a shift input

Research for [#4](https://github.com/Alexey-Stp/my_ride_control/issues/4). Researched 2026-12-01.

How sure each claim is:

- **[Shimano]**: Shimano's own manuals, FAQ or product pages.
- **[Code]**: open-source code that reads a Di2, written from reverse engineering. Shimano publishes none of this.
- **[Report]**: an issue, log or maintainer comment from someone who used real hardware.
- **[Inferred]**: my conclusion from the above. Not seen directly.

## Short answer

- **Yes, an iOS CoreBluetooth app can receive Di2 button presses, but only for buttons that E-TUBE has set to a D-FLY channel (Ch.1–4).** The rear derailleur (RD-R8150) holds the Bluetooth radio. It sends those presses as indications on characteristic `0x2AC2` of a Shimano service, `0x18EF`. Both UUIDs use Shimano's own 128-bit base `0000xxxx-5348-494d-414e-4f5f424c4500`, whose bytes spell "SHIMANO_BLE". There is no Shimano SDK. Zwift staff describe D-FLY as a protocol Shimano licenses to selected partners. Everything about the bytes comes from reverse engineering. Four open-source projects agree on it, and two of them (BikeControl and ORQWA) were tested on real 12-speed derailleurs. BikeControl ships this on the iOS App Store. **[Code] [Report]**
- **Pairing:** the D-FLY path has no proprietary authentication. One project says it needs no bond. Another says the unit must be paired first. On iOS either case works. If the derailleur asks for encryption, iOS shows its own pairing prompt and the rider types the Shimano passkey (default `000000`). An app cannot supply the passkey itself. **[Shimano] [Code] [Inferred]**
- **Byte format:** 5 bytes, `[counter][Ch1][Ch2][Ch3][Ch4]`. In each channel byte, the high nibble is the event: `F` none or idle, `1` short press, `2` long press, `4` quick repeat, `0` released. The low nibble counts presses on that channel. A channel's byte stays until its next event, so a press is a channel whose byte changed since the last indication. **[Code]**
- **Main levers:** yes. E-TUBE PROJECT Cyclist lets you pick a function for each button, and D-FLY Ch.1–4 is in the list. A shift lever or shift button set to a D-FLY channel no longer moves the derailleur, outdoors too, until you set it back. There are only four channels, which is enough for the four main switches (two per shifter). The hood buttons then have to share a channel or do something else. **[Shimano] [Report]**
- **Do not use the other route, "button mode".** It uses the E-TUBE configuration service `0x18FF` and puts the derailleur in its connection (PC) mode, so every button becomes an input and the derailleur stops shifting, but only while the app stays connected. It needs a bond plus a proprietary challenge–response with the passkey. That protocol is undocumented, and its only implementation is closed source (BikeControl's private module). If the link drops, the derailleur shifts for real. **[Code] [Report]**
- **Limits:**
  - Treat the derailleur as accepting one Bluetooth phone or app at a time, so E-TUBE and other apps must be disconnected. **[Shimano] [Inferred]**
  - Pressing a shifter wakes the system. After about 30 minutes without use, the derailleur's Bluetooth goes into standby. **[Secondary source]**
  - Several fast presses can merge into one "quick repeat" event, or get lost. **[Report]**
  - No latency has been measured or published.
- **For the map:** Di2 stays in scope. The Bridge reads D-FLY. The rider sets channels once in E-TUBE: hood buttons only (the main levers keep shifting the real derailleur), or a trainer profile with the main levers on D-FLY.

## Which shifter is it? (check this)

The ticket says "R8150 shifters, built-in wireless". In Shimano's range, **ST-R8150** is the Ultegra Di2 *rim-brake* lever. **ST-R8170** is the hydraulic-disc lever, and only that one is sold as wireless. **[Shimano]** ([ST-R8150](https://bike.shimano.com/en-NA/products/components/pdp.P-ST-R8150-R.html), [ST-R8170](https://bike.shimano.com/en-NA/products/components/pdp.P-ST-R8170-R.html)). Either way, the radio the Bridge talks to sits in the **RD-R8150** rear derailleur. The derailleur sends gear and battery information to cycle computers "via Bluetooth LE connection or ANT connection" **[Shimano]** ([DM-RARD010, Wireless function](https://si.shimano.com/en/dm/RARD010/wireless_function)). The lever model changes two things:

- **Wake behaviour.** On wired (rim-brake) systems only the derailleur's Bluetooth/ANT radio goes into standby. Wireless systems have to be woken by a first press ([BetterShifting](https://bettershifting.com/12-speed-di2-new-user-guide/), secondary).
- **Whether BikeControl's automatic setup works.** It cannot set up wired levers ([BikeControl #470](https://github.com/OpenBikeControl/bikecontrol/issues/470#issuecomment-6770968916)). Assigning D-FLY channels in E-TUBE works for wired levers too (same thread).

Shimano's wired-lever manual (ST-R9250/ST-R8150) says the hood button by default "sends signals via the wireless unit … or via the rear derailleur to compatible products" **[Shimano]** ([UM-6VE0C, Hood button](https://si.shimano.com/en/um/6VE0C/6EV0C_hood_button)). By default the hood buttons are D-FLY Ch.1 and Ch.2 ([BetterShifting](https://bettershifting.com/12-speed-di2-new-user-guide/), secondary).

## 1. Bluetooth services the derailleur exposes

A user posted an nRF Connect export from an **RD-R7150** (105 Di2, the same 12-speed derailleur generation as RD-R8150) in [BikeControl #108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3476677441). The `SHIMANO_BLE` base is written `…` below. **[Report]**

| Service | Characteristics (properties) | Role |
|---|---|---|
| `0x180A` Device Information | 2A29, 2A25, 2A26 (read) | Manufacturer, serial number, firmware |
| `0x180F` Battery | 2A19 (read, notify) | Battery level |
| `000018ef-…` | 2AC0 (read, indicate), 2AC1 (notify), **2AC2 (indicate)**, 2AC3 (read, indicate), 2AC4 (write, indicate) | D-FLY and bike information. **2AC2 carries the D-FLY channels.** |
| `000018ff-…` | 2AF3 (write, indicate, signed write), 2AF4 (read), 2AF5–2AFF (mixed read, write, notify) | E-TUBE configuration. Needs a bond and proprietary authentication (§2). |
| `000018fe-…` | 2AE2, 2AE3 (read) | Unknown |

- **Names.** One project names 18EF "Shimano Bicycle Information", 2AC2 "D-Fly channels" and 2AC3 "D-Fly switch", and says the details are community reverse engineering it has not checked on hardware ([ratas di2.ts L4–L31](https://github.com/siikasmaa/ratas/blob/8e8b93f99d49996c07a5737e3b02fd58b93e39c9/src/di2.ts#L4-L31)). A document taken from Shimano's decompiled e-bike app names them differently ([KROMI L3–L19](https://github.com/rpad300/KROMI_BIKECONTROL/blob/bd0ae9b7089557e1b76f2935675d82496b802b4f/docs/SHIMANO_STEPS_PROTOCOL.md?plain=1#L3-L19)). The difference does not matter: every working Di2 reader subscribes to 2AC2. **[Code]**
- **Finding it in a scan.** A 12-speed derailleur advertises its model as its name, for example `RDR7150` or `RDR9250`. Shimano's company ID `0x044A` appears in most adverts. The services are not always advertised, so match by name or manufacturer data too ([BikeControl bluetooth_device.dart L316](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/bluetooth_device.dart#L316), [ORQWA ble.rs L118 and L153–L156](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/ble.rs#L153-L156), [ORQWA di2.rs L17](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/di2.rs#L17)). Shimano crank power meters also advertise 18FF, but not 18EF ([BikeControl L155–L161](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/bluetooth_device.dart#L155-L161)). **[Code]**
- **Bluetooth must be on in E-TUBE.** In E-TUBE, the wireless unit's "Wireless communication method" can be ANT+/Bluetooth LE, ANT+ only, Bluetooth LE only, or OFF **[Shimano]** ([UM-7J4MA, Other settings](https://si.shimano.com/en/um/7J4MA/other_settings)). This setting controls the link to cycle computers and E-TUBE RIDE, not to E-TUBE PROJECT ([FAQ NM-5160](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-5160)). D-FLY over Bluetooth needs a setting that includes Bluetooth LE. **[Inferred]**

## 2. Connecting from iOS: pairing, bonding, passkey, authentication

**Shimano's passkey is ordinary Bluetooth passkey-entry pairing, handled by the phone's operating system.**

- It is "a 6-digit number that you need to enter on your smartphone when pairing your smartphone with a Bluetooth device such as a wireless unit". The default is `000000` and it can be changed ([FAQ NM-6170](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-6170)). A new passkey must be 6 digits that do not start with 0 ([UM-7J4MA, Other settings](https://si.shimano.com/en/um/7J4MA/other_settings)).
- iOS stores the passkey at system level. After it changes, the rider has to "Forget This Device" in iOS Settings ([FAQ NM-3010](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-3010)).
- E-TUBE connects in a dedicated mode. Hold the derailleur's function button 0.5–2 s and the LED flashes blue ([DM-RARD010, Switching operation modes](https://si.shimano.com/en/dm/RARD010/shift_operation_mode)). When the app disconnects, "the bicycle will switch from the connection mode to the normal operation mode" ([UM-7J4MW](https://si.shimano.com/en/um/7J4MW/for_RD-R9250_R8150_R7150)). **[Shimano]**

**D-FLY (service 18EF) needs no connection mode and no proprietary authentication.**

- D-FLY receivers connect while the bike is in normal operation. BikeControl only asks the rider to wake the Di2 by pressing a shifter ([BikeControl guide](https://bikecontrol.app/use-shimano-di2-with-other-training-app/)). **[Report]**
- Bonding is disputed:
  - BikeControl says the D-FLY channel buttons "need no pairing", which makes them the fallback where Windows cannot pair ([shimano_di2.dart L277–L280](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L277-L280)). It needs a bond only for 18FF ([L1155–L1158](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L1155-L1158)).
  - ORQWA says "The unit must be paired before it sends the presses" ([di2.rs L1–L6](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/di2.rs#L1-L6)).
  - The nRF export cannot settle it, because a client cannot see a server's permissions. **[Code]**
- Either way, iOS can do it. If the derailleur rejects the subscription with "insufficient authentication", the system starts pairing by itself and shows the passkey prompt. BikeControl relies on this: "Android and iOS pair on their own" ([L1155–L1157](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L1155-L1157)). CoreBluetooth has no API for an app to supply a passkey. Apple's developer support points to the Accessory Design Guidelines for how pairing works ([Apple forum](https://developer.apple.com/forums/thread/765687)). **[Code] [Inferred]**
- **iOS receiving D-FLY is confirmed.**
  - BikeControl's maintainer says Di2 "works with standard Bluetooth Low Energy on all platforms" ([#108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3477948300)).
  - A user's iPhone 13 mini log shows `Buttons: D-Fly Channel 3/4` events ([#241](https://github.com/OpenBikeControl/bikecontrol/issues/241#issuecomment-3700148366)). That bike was an 11-speed Di2 with a separate wireless unit, not 12-speed.
  - RD-R8150 itself has been confirmed on desktop: ORQWA tested a real RD-R8150 ([ADR 0003 L45–L52](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/docs/adr/0003-virtual-shifting.md?plain=1#L45-L52)), and a user ran an R8150 bike through BikeControl on Windows ([#233](https://github.com/OpenBikeControl/bikecontrol/issues/233)).
  - **iPhone with RD-R8150 has not been seen directly** (check it in #2). **[Report]**

**The configuration service (18FF) uses proprietary authentication.**

- An HCI capture of E-TUBE shows it writing opaque 16-byte values to 2AF3 right after subscribing. The BikeControl maintainer calls this the authentication step ([#108](https://github.com/OpenBikeControl/bikecontrol/issues/108#issuecomment-3479570818)).
- Another project saw 2AF4 return a fresh 16-byte value on each session. Other 18FF reads failed with "read not permitted" even when bonded. It concluded there are two layers: the bond, then a Shimano session authentication ([shimano-webble L96–L123](https://github.com/galah92/shimano-webble/blob/53ab3af7f6074a0435528be920bd3067650a87d6/docs/legacy-html-handoff.md?plain=1#L96-L123); that unit was an e-bike display).
- BikeControl's implementation of this layer is in a private submodule. Its public stub uses fake UUIDs and says "contact me if you need the full implementation" ([shimano_config.dart L1–L27](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/devices/shimano/shimano_config.dart#L1-L27)).
- BikeControl's current license is non-commercial. Read it for facts only and do not copy its code ([LICENSE](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/LICENSE)). **[Code] [Report]**

**Can the iPhone app connect while E-TUBE is closed? Yes**, and it has to be. While E-TUBE (or anything that enters connection mode) is connected, the bike is not in normal operation:

- BetterShifting warns the bike "may stay in maintenance mode and will not respond to any button presses" if the app does not disconnect ([BetterShifting](https://bettershifting.com/enable-the-buttons-on-your-di2-shifter-hoods/), secondary).
- BikeControl notes that connection (PC) mode "silences" the D-FLY channels ([L287–L294](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L287-L294), [#470](https://github.com/OpenBikeControl/bikecontrol/issues/470#issuecomment-6770968916)).
- BikeControl tells riders to close E-TUBE so it can connect ([intl_en.arb L3662](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L3662)). **[Report]**

## 2a. A press, byte by byte

Subscribe to **indications** on `00002ac2-5348-494d-414e-4f5f424c4500` in service `000018ef-5348-494d-414e-4f5f424c4500`. On the RD-R7150 this characteristic is indicate-only and cannot be read. **[Code] [Report]**

Each indication is 5 bytes. These are real RD-R7150 captures from BikeControl's tests ([test L788–L820](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/test/shimano_di2_test.dart#L788-L820)):

```
20 f0 11 f0 f0   first report of the link: Ch2 short press
21 f0 11 f0 11   Ch4 short press
22 f0 11 f0 12   Ch4 short press again (its low nibble counts 1 → 2)
```

- **Byte 0** is a report counter that goes up by one per indication. On a fresh link it starts at `0x20` ([BikeControl L176–L185](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L176-L185), [ShiftBridge L3–L9](https://github.com/renoua/ShiftBridge/blob/4960b23728fc040ef123347a6ff640a81879f85f/src/ShiftBridge.Core/Controllers/Decoders/ShimanoDi2Decoder.cs#L3-L9)). The BikeControl maintainer once reported `0xFF` instead ([#233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3710226697)).
- **Bytes 1–4** are D-FLY Ch.1 to Ch.4. Each byte splits into an event (high nibble) and a press counter for that channel (low nibble):

  | High nibble | Meaning |
  |---|---|
  | `0xF` | No press yet, or idle. It appears at the start of a link and when the derailleur enters configuration mode. ORQWA reads `0xF0` as "channel not assigned". |
  | `0x1` | Short press. After a long press it means "still held". |
  | `0x2` | Long press (held). |
  | `0x4` | A quick follow-up press. BikeControl counts it as one press, ShiftBridge as two. |
  | `0x0` | Released, after a long press. |

  Sources: [BikeControl L175–L223](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L175-L223), [ORQWA di2.rs L19–L30](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/core/orqwa-devices/src/di2.rs#L19-L30), [ratas L55–L70](https://github.com/siikasmaa/ratas/blob/8e8b93f99d49996c07a5737e3b02fd58b93e39c9/src/di2.ts#L55-L70). Logs show the low nibble counting up per press, with different runs for quick and slow presses ([#233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3715528494)).
- **How to read a press.** A channel's byte stays the same until its next event, and every indication repeats all four channels. So a press is a channel whose byte changed since the previous indication. On a real RD-R8150, counting flagged channels instead of changed ones produced false presses ([ORQWA ADR 0003 L45–L52](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/docs/adr/0003-virtual-shifting.md?plain=1#L45-L52)).
- **The first indication.** If its counter is `0x20`, it is the first report of the link and already carries a press: compare it against all `0xF0`. Otherwise use it only as the starting state ([BikeControl L176–L185](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L176-L185)).
- **Real shifts never appear here.** Buttons that still shift the derailleur produce nothing on 2AC2. One user saw that a real gear change did not count as D-FLY activity ([#241](https://github.com/OpenBikeControl/bikecontrol/issues/241)).

All of this is **[Code]**: four projects agree, two of them tested on 12-speed hardware, and nothing here comes from Shimano.

## 3. Can E-TUBE put the main levers on D-FLY?

- **Shimano's documentation:**
  - E-TUBE PROJECT Cyclist → Customize → Switch: "Assign functions to the buttons on the left and right switches". The pull-down offers Rear/Front shift up and down, FRONT SHIFT NEXT, **D-FLY Ch.1–4**, RD function and others. Shimano adds: "If you tap a switch that you cannot change the assigned function for, a dialog indicating so is displayed" ([UM-7J4MA, Switch](https://si.shimano.com/en/um/7J4MA/switch)).
  - Shimano's FAQ says to "assign D-FLY ch. to a button on the connected shifter/switch" after updating the app and all firmware ([FAQ D-7110](https://bike.shimano.com/en-NA/support-and-service/faq/DI20A.html#D-7110)).
  - D-FLY is a function "that allows you to operate wirelessly connected third-party products … with a SHIMANO wireless shifter/switch" ([FAQ D-7090](https://bike.shimano.com/en-NA/support-and-service/faq/DI20A.html#D-7090)). **[Shimano]**
- **Third parties confirm the shift switches can be reassigned.**
  - BikeControl's in-app E-TUBE guide has riders set the shift button and shift lever of each shifter to D-FLY channels, and warns that "paddles on a D-Fly channel don't shift your Di2, outdoors too" ([intl_en.arb L3650–L3658](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L3650-L3658)). Its mapping: Ch1 left button, Ch2 left lever, Ch3 right button, Ch4 right lever ([setup sheet L491–L493](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_setup_sheet.dart#L491-L493)).
  - BikeControl's automatic "E-TUBE channels" setup writes the same assignment through 18FF. Afterwards "the Di2 never shifts from the paddles, even if BikeControl disconnects" ([CHANGELOG L92](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/CHANGELOG.md?plain=1#L92)).
  - BetterShifting found that on Ultegra R8070 levers "every button function can be changed" ([BetterShifting](https://bettershifting.com/enable-the-buttons-on-your-di2-shifter-hoods/)). **[Report]**
- **Status: confirmed by third parties and consistent with Shimano's screen. Not yet seen on the rider's own levers.** Check in E-TUBE that the dialog about switches you cannot change does not appear.
- **Only four channels.** If all four main switches go on D-FLY, the hood buttons must reuse a channel or keep another function. The plan's "hood buttons only" setup needs two channels and leaves the main levers shifting the real derailleur. BikeControl suggests exactly that ([intl_en.arb L3657](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L3657)). On a single-speed Cog a real shift is a hazard: BikeControl warns that an unexpected real shift on a single-cog trainer could drop the chain ([BikeControl 7.3 post](https://bikecontrol.app/blog/bikecontrol-7-3-di2-biketerra-steering/)). **[Report]**

### What other apps do

- **BikeControl** (iOS, iPadOS, Android, macOS, Windows) offers three Di2 modes ([CHANGELOG L92 and L120](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/CHANGELOG.md?plain=1#L92), [mode texts L1912–L1916](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L1912-L1916)):
  1. The rider sets D-FLY channels in E-TUBE.
  2. BikeControl writes the main switches onto D-FLY through 18FF after authenticating with the passkey. It keeps a backup and offers "Restore my shifting".
  3. **Button mode:** connection (PC) mode through 18FF. Every button, hood buttons included, becomes an input, and the derailleur does not shift while connected. "If BikeControl disconnects, your Di2 shifts for real" ([L326–L333](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L326-L333), [L636–L642](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L636-L642)).
- **ShiftLink** (Android, GPL): reads D-FLY channels, with channels 1 and 3 shifting up and 2 and 4 shifting down ([README L133](https://github.com/alixdevapp/Shiftlink/blob/c9102b39c2bdc69776e6b4881b8eb17f9b2d8afa/README.md?plain=1#L133)).
- **ORQWA** (desktop, GPL): reads D-FLY channels 1–4, and the rider assigns what each press, hold and double press does ([ADR 0003](https://github.com/ORQWA/ORQWA/blob/da7c04ec54d1da57cd0d488055e5e64299b5e7db/docs/adr/0003-virtual-shifting.md?plain=1#L45-L55)).
- **ShiftBridge** (C#, GPL): has a D-FLY decoder ([source](https://github.com/renoua/ShiftBridge/blob/4960b23728fc040ef123347a6ff640a81879f85f/src/ShiftBridge.Core/Controllers/Decoders/ShimanoDi2Decoder.cs#L3-L9)).
- **qdomyos-zwift** has no Di2 support. A sniffing attempt in 2025 only captured adverts and stopped ([#3090](https://github.com/cagnulein/qdomyos-zwift/issues/3090)).
- **Training apps.** I found no native Di2 virtual shifting in Zwift, MyWhoosh or Wahoo SYSTM. In 2023 a Zwift staff member said Shimano licenses "DFly" to selected head-unit partners and that it "is not an open flavor of Bluetooth" ([Zwift forum](https://forums.zwift.com/t/di2-shift-data/599068)). Shimano's D-FLY page lists "Di2 Connected Partners", including icTrainer, and its partner page lists an "Indoor Trainer" category ([D-FLY](https://bike.shimano.com/technologies/details/d-fly.html), [Connected Partners](https://bike.shimano.com/en-NA/technologies/details/shimano-connected-partners.html)). Riders get Di2 virtual shifting today through bridges like BikeControl.

## 4. Limits

- **Simultaneous connections.** Shimano's connection checklist says to disconnect the bike from "another SHIMANO application" and from "another device (e.g. smartphone)" ([FAQ NM-6200](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#NM-6200)). BikeControl tells riders to close other apps holding the Di2 ([guide](https://bikecontrol.app/use-shimano-di2-with-other-training-app/)). **Treat it as one Bluetooth central at a time [Inferred].** ANT+ is a separate radio, so a head unit on ANT+ should be able to run alongside the Bridge **[Inferred]**. A head unit connected over Bluetooth would compete with it.
- **Wake and sleep.**
  - With wireless levers, the system has to be woken by a first press, which may not shift. It goes into standby after 30 minutes without use. On wired (rim-brake) systems only the derailleur's Bluetooth/ANT radio goes into standby ([BetterShifting](https://bettershifting.com/12-speed-di2-new-user-guide/), secondary).
  - BikeControl tells riders to press a button to wake the Di2 and reconnects by itself ([guide](https://bikecontrol.app/use-shimano-di2-with-other-training-app/)).
  - On iOS, a `connect` request never times out, so the Bridge can keep one pending and reconnect when the derailleur wakes ([Apple, connect(_:options:)](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/connect(_:options:))).
  - Shimano notes Bluetooth drops more often when the app runs in the background and recommends the foreground ([FAQ R-5021](https://bike.shimano.com/en-NA/support-and-service/faq/EPC0A.html#R-5021)). Running in the background is a separate Bridge concern.
- **Latency.** Nothing has been measured or published. The derailleur answers a GATT request in about 50 ms ([BikeControl transport L39–L42](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_ble_transport.dart#L39-L42)). Each indication has to be confirmed before the next one, which caps how fast events can arrive **[Inferred]**.
- **Fast presses.** A rider on R8150 reported that of three quick shifts "only the first one goes through". The maintainer's view is that the Di2 "does not send every event if the keys are pressed in fast succession" ([#233](https://github.com/OpenBikeControl/bikecontrol/issues/233#issuecomment-3699911700)). Quick repeats arrive as `0x4N` ([BikeControl L238–L239](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/shimano/shimano_di2.dart#L238-L239)). The low-nibble counter might let the Bridge recover missed presses, but nobody has verified that. **[Report]**
- **Firmware.** Shimano says to update E-TUBE and every component's firmware before assigning D-FLY ([FAQ D-7110](https://bike.shimano.com/en-NA/support-and-service/faq/DI20A.html#D-7110)).

## Confirmed and inferred

| Claim | Status |
|---|---|
| The derailleur sends button presses over Bluetooth LE and ANT to "compatible products"; D-FLY channels can be assigned to buttons | Confirmed **[Shimano]** |
| D-FLY presses arrive as indications on 18EF/2AC2 in the format above | Confirmed by four projects, two tested on 12-speed hardware **[Code]**; not documented by Shimano |
| An iOS app receives them | Confirmed (BikeControl on iOS; iPhone log from an 11-speed Di2). iPhone with RD-R8150 not yet seen **[Report]** |
| The 18EF path needs no bond | Disputed (BikeControl says no, ORQWA says yes). On iOS it works either way **[Inferred]** |
| The 18EF path needs no proprietary authentication | Confirmed: no project does any on it **[Code]** |
| The main levers can go on D-FLY in E-TUBE and then stop shifting | Confirmed by third parties **[Report]**; Shimano's screen allows it per button |
| Button mode (18FF) needs a bond plus a proprietary challenge–response | Confirmed **[Report] [Code]**; the protocol is not public |
| One phone or app connection at a time | Inferred from Shimano's FAQ and BikeControl's guidance |
| 30-minute standby; first press only wakes | Secondary source (BetterShifting) |
| Latency | Unknown |

## What the nRF Connect fingerprint (#2) should check on the Di2

Use an iPhone with nRF Connect, E-TUBE closed, and the Di2 woken by a shifter press.

1. **Advert:** the name (expect `RDR8150…`), manufacturer data (company `0x044A`), advertised service UUIDs, and whether it advertises without a shifter press.
2. **Pairing:** connect and subscribe to 18EF/2AC2 indications. Does iOS show a pairing or passkey prompt? Afterwards, does the RD appear in iOS Settings → Bluetooth? If a prompt appears, the passkey is `000000` unless it was changed.
3. **Service list:** record all services and characteristics with their properties, especially 18EF (2AC0–2AC5), 18FF, 18FE, 180A and 180F. Read 180A (firmware 2A26) and battery 2A19.
4. **Raw 2AC2 values with timestamps, first with the hood buttons on D-FLY:**
   - a. one short press per hood button;
   - b. two, then three, quick presses;
   - c. a hold of about 2 s, then release;
   - d. a main-lever shift, which should produce nothing;
   - e. the first indication after a fresh connect (is the counter `0x20`?).
5. **Main levers in E-TUBE:** set them to D-FLY and confirm E-TUBE accepts it (no "cannot change" dialog). Then repeat step 4a with a main lever and check that the derailleur does not move.
6. **Concurrency:** while nRF Connect holds the connection, can a second phone or E-TUBE see or connect to the RD? If the rider uses a head unit, does it still get Di2 data over ANT+?
7. **Sleep:** leave it idle. When does the link drop, and does a shifter press bring the RD back to a pending connection on its own?
8. **Rough latency:** film the press and the nRF log together, or note the timestamps.
9. **Lever model:** the exact lever (ST-R8150 rim brake or ST-R8170 disc) and the firmware versions E-TUBE shows.

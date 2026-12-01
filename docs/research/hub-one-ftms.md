# Zwift Hub One: FTMS support and native shifting

Research for issue #7. Terms (Bridge, Real Trainer, Virtual Trainer, External App, Virtual Gear, Control Mode) are as in [GLOSSARY.md](../../GLOSSARY.md). Researched 2026-12-01.

## Short answer

- **FTMS.** The Hub One (firmware 5.2.2, model number `06`) reports the same FTMS feature set as the original Zwift Hub. Machine features are `0x00004487`: average speed, cadence, total distance, resistance level, heart rate and power. Target settings are `0x0000E00C`: resistance level (`0x04`), power (`0x05`), indoor-bike simulation (`0x11`), wheel circumference (`0x12`) and spin-down (`0x13`). It has no target-inclination support and no inclination range. The resistance range is raw 0–100 in steps of 1, which the spec's 0.1 unit makes levels 0.0–10.0. The power range is 0–1000 W in 1 W steps. Request Control (`0x00`) returns Success. Start/Resume (`0x07`) returns Success the first time and Operation Failed (`0x04`) if the session has already started. Simulation writes (`0x11`) return Success, and the Hub then sends status `0x12`, which repeats the parameters it received. [S1][S2]
- **Second controlling connection.** Over Bluetooth this cannot happen: the Hub accepts only one BLE connection at a time [S11]. ANT+ FE-C is a separate path, so an External App on ANT+ could still control the Hub alongside the Bridge. No source tests Control Not Permitted (`0x05`).
- **Native shifting by a non-Zwift app: yes.** The Hub runs an unencrypted, protobuf-based "Zwift protocol" on service `00000001-19CA-4651-86E5-FA29DCDD09D1`, added in Hub firmware 5.2.0 [S9]. Rouvy (by reverse engineering [S12], and named in Zwift's own FAQ [S10]), QZ/qdomyos-zwift, Incyclist and BikeControl all drive it. A QZ user ran a Hub One with MyWhoosh through QZ on an iPhone, the same layout as the Bridge, and reported it "100% stable" [S6]. Byte for byte:
  - **Handshake:** write `52 69 64 65 4F 6E 02 01` ("RideOn" plus `02 01`).
  - **Init:** write `41 08 05`.
  - **Gear:** write `04 2A <len> 10 <varint ratio×10000>`. Gear 12 (2.40) is `04 2A 04 10 C0 BB 01`.
  - **Grade:** write `04 22 <len> 10 <zigzag-varint grade×100> …`.
  - **Read-back:** write `00 08 88 04`. The Hub answers with a `0x3C` frame whose field 8 holds the current gear ratio.

  Details are in §3.
- **It changes how grade is sent.** Once the Bridge uses native gears, it should send the External App's grade over the native protocol (HubCommand field 4) without changing it, and stop writing FTMS `0x11` to the Hub. The gear goes as a separate native message, so the grade carries no gear offset. When QZ sent the grade over FTMS and the gears natively, shifting stopped working after a short time. Moving the grade to the native protocol fixed it [S5][S3]. Incyclist routes grade the same way [S7]. ERG is less certain: both QZ and Incyclist still send FTMS `0x05`, but QZ does so without a prior Request Control [S3][S7]. Test it on the Real Trainer.
- **Firmware.** The native protocol and virtual shifting need Hub firmware **5.2.0 or later** (September 2023). The latest release is **5.2.2** (October 2023). Zwift staff said in May 2025 that no newer firmware exists, and a Hub One captured in November 2026 still ran 5.2.2 [S9][S2]. The FTMS feature set is identical on a pre-5.2 Hub (captured by February 2023) and on the 5.2.2 Hub One [S1][S2], so firmware does not change FTMS behaviour.

## Confidence legend

- **Confirmed**: observed in a hardware capture or a primary spec.
- **Code**: what working open-source code sends or expects. The code was written against real hardware, but no capture is attached.
- **Inferred**: reasoned from the above, or seen only on a related trainer such as the KICKR CORE or JetBlack Victory.

## 1. Identity of the Real Trainer

| Item | Value | Confidence |
|---|---|---|
| Name, manufacturer | `Zwift Hub`, `Zwift` (DIS) | Confirmed, Hub One [S2] and original Hub [S1] |
| Model number (DIS `0x2A24`) | `06` on both the Hub One and the original Hub | Confirmed [S1][S2] |
| Firmware (DIS `0x2A26`) | `5.2.2` on the Hub One, 2026-11-27 | Confirmed [S2] |
| Hardware revision (DIS `0x2A27`) | `1` | Confirmed [S2] |
| Power accuracy, maximum load, maximum grade | ±2.5 %, 1,800 W, 16 % | Secondary [S11] |

The same model number, and Makinolo's description of the Hub One as "essentially their Hub Classic" [S14], suggest the Hub One uses the original Hub's electronics with the Cog added (Inferred).

## 2. FTMS support

### 2.1 GATT

A Web Bluetooth capture of a Hub One on firmware 5.2.2 lists the following [S2]:

- **FTMS (`0x1826`):**
  - Feature `0x2ACC`: read.
  - Indoor Bike Data `0x2AD2`: notify.
  - Supported Resistance Level Range `0x2AD6`: read.
  - Supported Power Range `0x2AD8`: read.
  - Control Point `0x2AD9`: write and indicate.
  - Machine Status `0x2ADA`: notify.
- **Absent from FTMS:** Supported Inclination Range `0x2AD5`. The original-Hub client log also found no Training Status `0x2AD3` [S1].
- **Other services:**
  - Cycling Power `0x1818`, including control point `0x2A66`.
  - Heart Rate `0x180D`: the Hub relays a paired strap.
  - Device Information `0x180A`.
  - The Zwift service (§3).

The original Hub (before 5.2) advertised 16-bit UUIDs `0x1816` (CSC), `0x1826` (FTMS), `0x1818` (CPS) and `0x180A` (DIS) [S1, line 13]. What firmware 5.2.x advertises, such as `0xFC82` or Zwift manufacturer data, is **not established**. The fingerprint should record it (§7).

### 2.2 Feature bits (`0x2ACC`)

Raw `87 44 00 00 0C E0 00 00` on both units [S1, line 27][S2, line 21]. Bit meanings are from FTMS 1.0, Tables 4.3 and 4.4 [S15, pp. 19–22].

| Field | Value | Bits set |
|---|---|---|
| Fitness Machine Features | `0x00004487` | 0 Average Speed, 1 Cadence, 2 Total Distance, 7 Resistance Level, 10 Heart Rate, 14 Power |
| Target Setting Features | `0x0000E00C` | 2 Resistance, 3 Power, 13 Indoor Bike Simulation, 14 Wheel Circumference, 15 Spin Down |

### 2.3 Control Point opcodes

| Opcode | Meaning [S15, Table 4.15, pp. 50–53] | Hub support | Evidence |
|---|---|---|---|
| `0x00` | Request Control | Yes. Returns `80 00 01`, including a repeat request on the same connection | Confirmed [S1][S2] |
| `0x01` | Reset | Mandatory in the spec | Not observed |
| `0x03` | Set Target Inclination | No (target bit 1 is clear) | Confirmed by feature bits |
| `0x04` | Set Target Resistance Level, UINT8 in 0.1 units | Yes (target bit 2) | Feature bit only; no capture |
| `0x05` | Set Target Power, SINT16 in W | Yes (target bit 3) | Feature bit; QZ sends it to the Hub [S3 L534-L539] |
| `0x07` | Start or Resume | Yes. Returns `80 07 01` and status `04`. A second `0x07` returns `80 07 04` (Operation Failed) | Confirmed [S1][S2]. The spec requires Operation Failed when the session is already started [S15, p. 65] |
| `0x08` | Stop or Pause | Mandatory in the spec | Not observed |
| `0x11` | Set Indoor Bike Simulation Parameters | Yes. Returns `80 11 01`, then status `12 <same 6 bytes>` | Confirmed: dozens of grades from −1.63 % to +5 % [S1, lines 103–200][S2] |
| `0x12`, `0x13` | Wheel circumference, spin-down | Feature bits 14 and 15 | Not observed |

Formats from the spec:

- **`0x11` payload:** wind SINT16 in 0.001 m/s, grade SINT16 in 0.01 %, Crr UINT8 in 0.0001, Cw UINT8 in 0.01 kg/m [S15, Table 4.20, p. 62]. The External App's typical write is `11 00 00 F4 01 28 33`: grade 5.00 %, Crr 0.0040, Cw 0.51 [S2].
- **Result codes:** `01` Success, `02` Op Code not supported, `03` Invalid Parameter, `04` Operation Failed, `05` Control Not Permitted [S15, Table 4.24, p. 64].
- **Control permission:** it lasts until the connection drops, Control Permission Lost (status `0xFF`) is sent, or Reset is run [S15, §4.16.2.1, p. 55].

### 2.4 Ranges

- **Supported Resistance Level Range `0x2AD6`:** raw `00 00 64 00 01 00`, so minimum 0, maximum 100, increment 1 [S1, line 45][S2]. In the 2017 GATT definition all three fields are 16-bit with 0.1 resolution [S16], which makes the range levels 0.0–10.0. The `0x04` parameter is a UINT8 in 0.1 units [S15, p. 50], so send raw bytes 0–100.
  - Note: the current Bluetooth GSS has redefined this characteristic as three UINT8 fields. The Hub sends the older 6-byte form (Confirmed by length).
- **Supported Power Range `0x2AD8`:** raw `00 00 E8 03 01 00`, so 0–1000 W in 1 W steps [S1, line 47][S2]. This is lower than the 1,800 W hardware maximum.

### 2.5 Data

- **Indoor Bike Data flags:** `0x0264` (instantaneous speed, cadence, resistance level, power, heart rate) before Start, and `0x02FE` (adding averages and distance) after Start [S1][S2].
- **Resistance Level field:** read a constant 20 throughout one original-Hub log [S1].
- **Rate:** about 1 Hz on the pre-5.2 original Hub [S1]. Firmware 5.2.0 raised power data to 10 Hz without naming the channel [S9].

### 2.6 Multiple controllers

- **BLE:** DC Rainmaker's review table lists the original Hub as supporting "just one" concurrent Bluetooth connection [S11]. That review is secondary and describes 2022 firmware (Inferred for the Hub One on 5.2.2). If it holds, the Bridge takes the only BLE slot. The External App, Zwift Companion and nRF Connect then cannot connect to the Hub at the same time.
- **ANT+:** the Hub also accepts control over ANT+ FE-C [S11], so a desktop External App with an ANT+ dongle could control the Hub at the same time as the Bridge. The rider must pair the External App only to the Virtual Trainer.

## 3. Native ("Zwift protocol") shifting

### 3.1 Who drives it

- **Zwift:** shifting has worked with Zwift since Hub firmware 5.2.0 and game 1.50 [S9][S13]. Zwift's FAQ says virtual shifting is not supported when the trainer connects over ANT+ [S10].
- **Rouvy:** supports Zwift virtual shifting on compatible trainers by reverse engineering the protocol [S12]. Zwift's FAQ sends Rouvy users to Rouvy support [S10]. One Hub One owner reported a Rouvy release that broke it [S12, reader comment].
- **QZ (qdomyos-zwift):**
  - It discovers characteristic `…0003`, sends the handshake and gears, and converts the External App's FTMS grade into native grade [S3].
  - The work is in PR #2757, November 2024 [S5]. That PR names the tester's trainer only as a Zwift-protocol trainer.
  - Issue #2785 is a Hub One with MyWhoosh through QZ on an iPhone. After the fix the user reported it "100% stable" [S6].
- **Incyclist:**
  - Detects the service, pairs, sends gear ratio and grade natively, and reads back the gear [S7].
  - When virtual shifting is on, it routes grade through the native protocol [S7 fm/adapter.ts L585-L628].
- **BikeControl:**
  - It drives a `zwiftHub` control protocol and prefers it ("the trainer applies your gear itself") [S8].
  - It confirms each gear with a read-back, and falls back to FTMS when the trainer acknowledges no gear commands [S8].
  - Its protocol code is closed, and its public constants are deliberately fake [S8].

The trainer link is **not encrypted** [S14][S4]. The Zwift Click and Play are encrypted, which is ticket #3.

### 3.2 Service and characteristics (Confirmed on a Hub One [S2])

| UUID | Properties | Role |
|---|---|---|
| `00000001-19CA-4651-86E5-FA29DCDD09D1` | service | Zwift protocol |
| `00000002-19CA-4651-86E5-FA29DCDD09D1` | notify | Asynchronous messages: riding data `0x03`, plus others |
| `00000003-19CA-4651-86E5-FA29DCDD09D1` | write without response | Commands. Incyclist and QZ write without response [S7 L349-L353][S3 L281-L282] |
| `00000004-19CA-4651-86E5-FA29DCDD09D1` | read, indicate | Synchronous replies: the RideOn reply and `0x3C` data |

Some newer trainers advertise this protocol under the 16-bit service `0xFC82` with the same three characteristics [S4][S7 consts]. On the Hub One the service is the 128-bit UUID above [S2].

### 3.3 Message framing

Every frame is one message-type byte followed by a protobuf message (proto2). The field map comes from Makinolo's `.proto`, which QZ and Incyclist both use [S3-proto][S7-proto][S14].

| Type | Direction | Message | Fields |
|---|---|---|---|
| `0x00` | write `…0003` | HubRequest | 1 DataId (uint32). 0 means general info; 520 reads the gear ratio and settings; 512–525 return settings |
| `0x04` | write `…0003` | HubCommand | 3 PowerTarget (uint32); 4 Simulation (message); 5 Physical (message) |
| (within 4) | | SimulationParam | 1 wind (sint32, m/s ×100); 2 incline (sint32, % ×100); 3 CWa (uint32, ×10000; Zwift sends 5100); 4 Crr (uint32, ×100000; Zwift sends 400) |
| (within 5) | | PhysicalParam | 2 GearRatioX10000 (uint32); 4 bike weight (kg ×100); 5 rider weight (kg ×100) |
| `0x41` | write `…0003` | init or info request, sent as `41 08 05` | Meaning not established. Incyclist waits for the first `0x03` frame after it [S7 L542] |
| `0x03` | notify `…0002` | HubRidingData | 1 power W; 2 cadence rpm; 3 speed km/h ×100; 4 HR; 5 and 6 unknown |
| `0x3C` | indicate `…0004` (also handled on `…0002`) | DeviceDataEnvelope | 1 message type (echoes the DataId); 2 payload. For DataId 512–525 the payload is DeviceSettings, whose field 1 SubContent holds 5 wind, 6 incline, **8 gear ratio ×10000**, 11 bike weight, 12 rider weight, 13 Crr [S7-proto L177-L194][S7 L673-L697] |
| `0x42`, `0x2A`, `0x15` | notify | init confirmation, trainer text response, empty message | Seen in Incyclist's dispatch; not needed for shifting [S7 L395-L425] |

### 3.4 Session setup, byte for byte

Each step gives the bytes and the source that sends or expects them.

1. **Subscribe** to notifications on `…0002` and indications on `…0004` before writing anything [S7 L196-L199, L451-L506][S4 L151-L177].
2. **Handshake.** Write `52 69 64 65 4F 6E 02 01` to `…0003`.
   - This is what Zwift sends to a Hub. QZ replays it from a capture of Zwift talking to a Hub [S3 L491][S5, author's comment 2024-11-10], and Incyclist sends it to an FTMS trainer with the Zwift service [S7 L879].
   - Other trainers use other suffixes: KICKR CORE `01 02` [S4], Click v2 `02 03`, JetBlack a bare `RideOn` [S18]. BikeControl notes that the two trailing bytes "don't actually seem to matter" [S8 constants.dart L42].
   - **Expected reply** on `…0004`: bytes starting with `RideOn`. Incyclist treats any such reply as paired and unencrypted [S7 L756-L815]. The exact reply bytes from a Hub One are **not captured**; see §7.
3. **Init.** Write `41 08 05`, then wait up to about 2 s for the first `0x03` riding-data frame [S7 L509-L547]. Zwift's captured sequence also sends this frame [S3 L494-L495].
4. **Optional info request.** Write `00 08 00` (HubRequest DataId 0) [S3 L500].
5. **Rider and bike weight, plus starting gear.** Zwift's capture sends `04 2A 0A 10 C0 BB 01 20 BF 06 28 B4 42`: gear 2.40, bike 8.31 kg, rider 85.00 kg [S3 L508]. Makinolo notes that the trainer uses the weights in its simulation physics, and that FTMS has no way to set them [S5, 2024-11-12].
6. **Initial grade before the first gear.** Zwift's capture sends `04 22 0B 08 00 10 DA 02 18 EC 27 20 90 03`: wind 0, grade 1.73 %, CWa 0.51, Crr 0.004 [S3 L511].
   - QZ found that gear commands do not take effect until a native grade has been sent, so it sends 0.4 % first [S3 L1107-L1112].
   - Incyclist also sends an initial simulation after init [S7 L528-L535].

### 3.5 Commands, byte for byte

The protobuf tags are: HubCommand field 4 → `0x22`, field 5 → `0x2A`, field 3 → `0x18`. Inside those, field 1 → `0x08`, field 2 → `0x10`, field 3 → `0x18`, field 4 → `0x20`, field 5 → `0x28`. Values are base-128 varints. Wind and incline are **zigzag-encoded** (sint32) [S5, Makinolo 2024-11-11].

- **Shift (gear only).** Write `04 2A <n+1> 10 <varint(ratio×10000)>`, where n is the varint length.
  - Gear 12 (2.40, value 24000): `04 2A 04 10 C0 BB 01`. Zwift sends these exact bytes [S3 L497].
  - Gear 1 (0.75, value 7500): `04 2A 03 10 CC 3A`.
  - Gear 24 (5.49, value 54900): `04 2A 04 10 F4 AC 03`.
  - Same encoding in KICKR code [S4 L129-L149], wattcade [S17 L19-L28] and QZ, which builds it with SwiftProtobuf [S3-swift L25-L37].
- **Read the gear back.** Write `00 08 88 04` (HubRequest DataId 520).
  - Zwift sends it after each gear change [S3 L1159-L1160][S3-proto L8-L11], and KICKR code calls it "ratio info" [S4 L17, L98-L102].
  - The reply is a `0x3C` frame whose DeviceSettings field 8 is the current ratio ×10000 [S4 L274-L295][S7-proto L181-L189].
  - Incyclist requests DataId 512 instead, as `00 08 80 04` [S7 L287, L337].
- **Grade.** Write `04 22 <len> [08 <zz wind>] 10 <zz(grade×100)> [18 <CWa>] [20 <Crr>]`.
  - 8 % with Zwift's constants: `04 22 0B 08 00 10 C0 0C 18 EC 27 20 90 03`. Makinolo gave these bytes [S5, 2024-11-11].
  - Grade only: 8 % is `04 22 03 10 C0 0C`; 1 % is `04 22 03 10 C8 01`; −0.85 % is `04 22 03 10 A9 01` [S3 L517]; 0 % is `04 22 02 10 00` [S3 L523].
  - Incyclist never sends exactly 0 and substitutes 0.01 % [S7 L267-L268] (reason not stated).
  - **Mapping from the External App's FTMS `0x11`:** grade×100 equals the FTMS raw grade unchanged. Crr×100000 is the FTMS raw Crr ×10. CWa×10000 is the FTMS raw Cw ×100. Wind ×100 is the FTMS raw wind ÷10.
- **ERG.** Write `04 18 <varint watts>`; for example 150 W is `04 18 96 01`. The field is defined [S14][S3-proto L40]. **No Hub capture or open-source Hub implementation uses it.** QZ and Incyclist send ERG over FTMS `0x05` instead [S3 L1187][S7 fm/adapter.ts L606].

### 3.6 Gear ratios and how the Hub applies them

- **Zwift's table.** The default table has 24 ratios [S13]:

  | Gears | Ratios |
  |---|---|
  | 1–6 | 0.75, 0.87, 0.99, 1.11, 1.23, 1.38 |
  | 7–12 | 1.53, 1.68, 1.86, 2.04, 2.22, 2.40 |
  | 13–18 | 2.61, 2.82, 3.03, 3.24, 3.49, 3.74 |
  | 19–24 | 3.99, 4.24, 4.54, 4.84, 5.14, 5.49 |

  Incyclist uses this table unchanged [S7 antble-smarttrainer.ts L36-L39]. Penguin Pass claims Zwift writes 26099, 42399 and 54899 for gears 13, 20 and 24. It cites "trainer captures" but does not include them (Unverified) [S19].
- **Arbitrary ratios are accepted (Code).** KICKR code ships its own evenly spaced table [S4], and QZ sends custom gear tables to the Hub [S3 L1113-L1126]. The Bridge can therefore define its own 24 Virtual Gear ratios.
- **The ratio is absolute, and the trainer handles the real gear.**
  - Firmware 5.2.0 added "real gear ratio auto-detection" from pedal cadence and flywheel speed [S9].
  - Zwift detects the physical gear "in the first few seconds of pedaling" and maps virtual gears onto it [S13].
  - Incyclist sends the plain ratio [S7].
  - QZ's default settings (42/14) also send the plain ratio; it rescales only when the rider enters a different physical chainring and cog [S3 L1113-L1123].
  - Inferred: the Bridge sends ratio ×10000 and does not need the Cog's tooth count. The rider must pedal steadily in one real gear after connecting so detection can run.
- **Trainer-side physics.** The Hub computes resistance from the ratio, grade, CWa, Crr and weights, so it reacts faster than an app adjusting ERG [S14][S5].
  - After an upshift, resistance spikes briefly and then settles. Makinolo calls this deliberate momentum simulation that also happens in Zwift [S5, 2024-11-11].
  - A tester saw the same effect in Zwift itself [S5].

## 4. Interaction with FTMS

| Control Mode | What works with native gears | Confidence |
|---|---|---|
| SIM | Convert the External App's FTMS `0x11` into native HubCommand field 4 with the grade unchanged, and send gears as native field 5. Do **not** also write FTMS `0x11` to the Hub. QZ forwards only `0x05` over FTMS once the native service is active [S3 L284-L300, L2678-L2681]. In PR #2757, sending grade over FTMS alongside native gears made shifting stop "after a very short time". Moving grade to the native protocol fixed it [S5, 2024-11-09 to 11-11]. Incyclist does the same [S7] | Code, plus a tester report |
| ERG | Zwift itself turns gears into an FTP bias in ERG [S13][S10], so gears do not matter here. QZ and Incyclist send FTMS `0x05` after the native handshake [S3][S7]. Reading QZ's code, it appears to send `0x05` **without** Request Control, because its FTMS writer blocks `0x00` and `0x07` while the native service is in use [S3 L284-L300, L411-L460]. Under FTMS rules that write could get Control Not Permitted [S15, p. 64]. Alternative: native PowerTarget, which is untested | Open; test it |
| LEVEL | The native protocol has no resistance-level message. FTMS `0x04` would mix the two protocols. Whether that breaks the native session is unknown | Open |

Risks seen on related trainers (Inferred for the Hub):

- **JetBlack Victory.** Writing `RideOn` made the trainer stop servicing the FTMS control point: Request Control timed out and ERG was lost. Native commands were acknowledged but not applied [S18]. QZ users have not reported this on the Hub One [S6].
- **Session latching.** BikeControl's maintainers write that a trainer "latches its control session to the protocol that was live at connect time". Switching between native and FTMS therefore needs a reconnect [S8 control_protocol_section.dart L196-L212]. The Bridge should pick its control path at connect time.

## 5. Firmware dependence

| Firmware | Relevant change |
|---|---|
| 3.x–4.0.1 (2022 to March 2023) | FTMS and FE-C only. The FTMS feature set matches 5.2.2 [S1][S9] |
| **5.2.0** (September 2023) | Introduced the "Zwift Protocol" and virtual shifting with Zwift Click and Play. Added real gear ratio auto-detection and 10 Hz power. Changed BLE connection parameters [S9] |
| **5.2.2** (9–11 October 2023) | Recovery fix only. Still current: Zwift staff confirmed no newer firmware in May 2025, and a Hub One captured on 2026-11-27 ran 5.2.2 [S9][S2] |

The Bridge should read DIS `0x2A26` and require version 5.2.0 or later before offering native gears.

## 6. Confirmed vs inferred

| Claim | Status |
|---|---|
| FTMS feature bits, ranges, `0x00`, `0x07`, `0x11` behaviour on the Hub One with 5.2.2 | Confirmed [S2] |
| `0x04` and `0x05` are accepted | Feature bits only; not captured |
| Zwift service UUIDs and properties on the Hub One | Confirmed [S2] |
| Handshake `RideOn 02 01`, init `41 08 05`, gear, grade and read-back bytes | Code, replayed from a Zwift-to-Hub capture [S3][S5]. Not captured independently |
| Reply bytes to `RideOn` from a Hub One | Unknown |
| Grade must move to the native protocol when native gears are used | Code plus a tester report [S5] |
| FTMS `0x05` ERG still works after `RideOn`, with or without Request Control | Open |
| Native PowerTarget for ERG on the Hub | Unverified |
| The Hub uses the absolute ratio and its own detected real gear | Inferred from Zwift notes and the code [S9][S13][S7] |
| The Hub One allows only one BLE connection | Secondary, 2022 Hub [S11] |
| `0x41` meaning; DataId 512 vs 520 | Unknown and Code respectively |

## 7. What the nRF Connect fingerprint (ticket #2) should check on the Hub

Close Zwift and Zwift Companion first, because the Hub probably allows only one BLE connection.

1. **Advertising packet.** Record the service UUID list, including whether `0xFC82` or the 128-bit `…19CA…` UUID appears, the manufacturer data, and whether the Hub keeps advertising once nRF Connect connects. The last item tests the single-connection limit.
2. **Device Information.** Read model, firmware, hardware and serial (`0x2A24`, `0x2A26`, `0x2A27`, `0x2A25`). Expect `06`, `5.2.2` and `1`.
3. **GATT tree with properties.** Confirm `…0002` notify, `…0003` write-without-response (and whether write-with-response is also offered), and `…0004` read and indicate. Note any extra characteristics.
4. **FTMS reads.** Read `0x2ACC`, `0x2AD6` and `0x2AD8`. Expect the bytes in §2.
5. **FTMS control point sequence**, with indications enabled:
   1. `00`
   2. `07`, then `07` again
   3. `11 00 00 F4 01 28 33`
   4. `05 96 00` (150 W)
   5. `04 32` (level 5.0)
   6. `03 00 00`, which should be unsupported and return `80 03 02`

   Log every reply and every `0x2ADA` status.
6. **Native sequence** (enable `…0002` and `…0004` first, and pedal gently):
   1. `52 69 64 65 4F 6E 02 01`: log the exact reply on `…0004`.
   2. `41 08 05`: log what arrives, and the rate of `0x03` frames.
   3. `00 08 00`: device info.
   4. `04 22 03 10 C8 01`: grade 1 %.
   5. `04 2A 04 10 C0 BB 01`: gear 12. Then send `00 08 88 04` and check the `0x3C` reply. Field 8 should be 24000.
   6. Gear 1 (`04 2A 03 10 CC 3A`), then gear 24 (`04 2A 04 10 F4 AC 03`). Feel the difference at the same cadence.
7. **Coexistence.** After `RideOn` and a native gear, repeat FTMS `00` and `05 96 00`.
   - Are they accepted, and does ERG hold?
   - Then send FTMS `11 …`. Does the gear still change resistance?
   - Then `04 18 96 01` (native ERG 150 W). Does power hold?
8. **Rates.** Record notification rates of `0x2AD2`, `0x2A63` and the native `0x03` frames, to see where the 10 Hz power from 5.2.0 appears.

## Sources

All GitHub links are pinned to the commit that was read.

- **[S1]** Berg0162/simcline. nRF52 FTMS client log against an original Zwift Hub, committed 2023-02-23: [nRF52_FTMS_Client_Zwift_Hub.txt](https://github.com/Berg0162/simcline/blob/652458be3d834001d8e3e72a3351ae35d3d725ab/FTMS%20Enabled/FTMS_Client/nRF52_FTMS_Client_Zwift_Hub.txt#L13-L200)
- **[S2]** henrysachs/voltonaut. Hub One hardware capture from 2026-11-27, firmware 5.2.2:
  - [summary](https://github.com/henrysachs/voltonaut/blob/3a0b8a02742af231a1e73d8ca754830bf417caaf/fixtures/ble/zwift-hub-click-hardware-20261127.md#L17-L25)
  - [raw JSON](https://github.com/henrysachs/voltonaut/blob/3a0b8a02742af231a1e73d8ca754830bf417caaf/fixtures/ble/zwift-hub-one-hardware-20261127.json): GATT at lines 47–66; reads at 291–313; failed second Start at 2597
- **[S3]** cagnulein/qdomyos-zwift (QZ) at `5796ed9`:
  - [ftmsbike.cpp](https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/ftmsbike/ftmsbike.cpp):
    - FTMS writes blocked except `0x05`: L284-L300
    - Init/handshake: L486-L527
    - Native grade: L818-L851
    - Gear send, grade-first workaround and read-back: L1107-L1161
    - Power routing: L1187
    - Riding data: L1415-L1427
    - Discovery: L2483-L2488
    - FTMS `0x11` to native grade: L2678-L2681
  - [S3-swift] [zwifthubbike.swift](https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/zwifthubbike/zwifthubbike.swift#L11-L53)
  - [S3-proto] [Zwift hub.proto](https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/zwifthubbike/Zwift%20hub.proto#L7-L43)
- **[S4]** csanz91/kickr_esp32. KICKR CORE firmware 1.5.36, same protocol:
  - [kickr_constants.h](https://github.com/csanz91/kickr_esp32/blob/d32898c0ea88550e2b7c93007f96ee934b135eda/kickr_constants.h#L6-L33)
  - [kickr_protocol.cpp](https://github.com/csanz91/kickr_esp32/blob/d32898c0ea88550e2b7c93007f96ee934b135eda/kickr_protocol.cpp#L129-L295)
- **[S5]** QZ PR #2757, "Zwift hub gear custom", 2024-11-09 to 2024-11-13. Comments by the author, a tester and Makinolo: <https://github.com/cagnulein/qdomyos-zwift/pull/2757>
- **[S6]** QZ issue #2785. Hub One with MyWhoosh through QZ on an iPhone: <https://github.com/cagnulein/qdomyos-zwift/issues/2785>
- **[S7]** incyclist/devices at `8e84679`:
  - [zwift/play/sensor.ts](https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/src/ble/zwift/play/sensor.ts)
  - [fm/adapter.ts](https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/src/ble/fm/adapter.ts#L585-L628)
  - [antble-smarttrainer.ts](https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/src/modes/antble-smarttrainer.ts#L36-L55)
  - [S7-proto] [protos/zwift_hub.proto](https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/protos/zwift_hub.proto#L177-L194)
  - [consts.ts](https://github.com/incyclist/devices/blob/8e846794b13685a4ee5ea9d8ecafefaae1f117f2/src/ble/fm/consts.ts#L105-L111)
- **[S8]** OpenBikeControl/bikecontrol, formerly jonasbark/swiftcontrol, at `e5d9317`:
  - [control_protocol_section.dart](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/pages/proxy_device_details/control_protocol_section.dart#L105-L212)
  - [fitness_bike_definition.dart](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/emulators/definitions/fitness_bike_definition.dart#L158-L381)
  - [intl_en.arb](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L2352-L2364)
  - [zwift/constants.dart](https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L8-L45)
- **[S9]** Zwift, "Zwift Hub Firmware Release Notes" (forum, staff):
  - Release notes: <https://forums.zwift.com/t/zwift-hub-firmware-release-notes/607074>
  - Staff statement, 2025-05-15: <https://forums.zwift.com/t/zwift-hub-hasnt-updated-firmware-since-oct-2023/653051>
- **[S10]** Zwift Support, "Virtual Shifting FAQ": <https://support.zwift.com/virtual-shifting-faq-r16UiRFlT>
- **[S11]** DC Rainmaker, "Zwift Hub In-Depth Review", October 2022 (secondary): <https://dcrainmaker.com/2022/10/zwift-trainer-review.html>
- **[S12]** DC Rainmaker, "ROUVY adds Zwift Cog/Click/Ride virtual shifting", February 2025 (secondary): <https://dcrainmaker.com/2025/02/rouvy-adds-zwift-cog-click-ride-virtual-shifting-battle-royale-begins.html>
- **[S13]** Zwift. Hub virtual shifting announcement, October 2023: <https://forums.zwift.com/t/introducing-virtual-shifting-for-zwift-hub-october-2023/613157>. Zwift Insider, "All About Virtual Shifting", for the gear table and detection (secondary): <https://zwiftinsider.com/virtual-shifting/>
- **[S14]** Makinolo (GT Bike V author). Original reverse engineering, done on a KICKR CORE:
  - "Zwift trainer protocol", 2024-10-20: <https://www.makinolo.com/blog/2024/10/20/zwift-trainer-protocol/>
  - "Virtual gear shifting", 2023-11-06: <https://www.makinolo.com/blog/2023/11/06/virtual-gear-shifting/>
- **[S15]** Bluetooth SIG, Fitness Machine Service 1.0: <https://www.bluetooth.org/DocMan/handlers/DownloadDoc.ashx?doc_id=423422>
  - Feature bits: Tables 4.3 and 4.4, pp. 19–22
  - Control point opcodes: Table 4.15, pp. 50–53
  - Request Control: §4.16.2.1, p. 55
  - Simulation parameters: Table 4.20, p. 62
  - Result codes: Table 4.24, pp. 64–65
  - Machine Status: Table 4.26, pp. 66–67
- **[S16]** Bluetooth SIG GATT XML `org.bluetooth.characteristic.supported_resistance_level_range` (2017), via a mirror: <https://github.com/oesmith/gatt-xml/blob/master/org.bluetooth.characteristic.supported_resistance_level_range.xml>
- **[S17]** BrianBland/wattcade. KICKR CORE native-shift codec: <https://github.com/BrianBland/wattcade/blob/a9c7b810ec93167040ec0fac84ff7784d583694f/src/devices/zwiftTrainer/codec.ts#L4-L28>
- **[S18]** MaximumTrainer/MaximumTrainer_Redux. JetBlack Victory findings: <https://github.com/MaximumTrainer/MaximumTrainer_Redux/blob/353b5b7bafbba29eb59f0d4f982b60dcab91cb0e/notes/zwift-cog-protocol-findings.md#L9-L72>
- **[S19]** shotah/penguin_pass. Gear table claims, unverified: <https://github.com/shotah/penguin_pass/blob/40e3968cd40ccb3a7528531857ecd056028494f0/crates/pp-ftms/src/zwift.rs#L24-L33>

# What Wahoo SYSTM and MyWhoosh send over FTMS

Research for [#5](https://github.com/Alexey-Stp/my_ride_control/issues/5). Written 2026-12-01. Terms follow [GLOSSARY.md](../../GLOSSARY.md).

Confidence labels used below:

- **Confirmed**: seen in a captured log or stated in a primary source (spec, official docs, source code).
- **Reported**: stated by a third party (forum post, open-source contributor) without a capture we could read.
- **Inferred**: our conclusion from the evidence. It has not been tested.

## Short answer

1. **SYSTM's Level mode sends `0x11` Set Indoor Bike Simulation Parameters, not `0x04` Set Target Resistance Level.** This is **confirmed** in two captured SYSTM sessions against an FTMS virtual trainer. The payload in both sessions was always `11 00 00 32 00 28 3C`: wind 0 m/s, grade +0.50 %, Crr 0.0040, Cw 0.60 kg/m. SYSTM re-sent it about every 31 s. We have **not** established how SYSTM's level number (0–9) maps to these parameters, or whether changing level changes the payload at all. That is the main open question.
2. **SYSTM's ERG mode sends `0x05` Set Target Power** (SINT16 watts). **Confirmed.** A workout can open in ERG even when the rider then switches to Level (**confirmed**). The Half Monty test does its ramp in ERG and then tells the rider to switch to Level for the constrained effort (**confirmed**, Wahoo docs). So the Virtual Trainer will see `0x05` followed by `0x11` in the middle of one workout.
3. **SYSTM's connect sequence** (**confirmed**):
   - It subscribes to `0x2AD9` indications and `0x2AD2` notifications, tries to subscribe to `0x2AD3` Training Status, reads `0x2ACC`, and subscribes to Cycling Power (`0x2A63`) and Cycling Speed and Cadence (`0x2A5B`) when they are offered.
   - It then writes `0x00` Request Control followed by `0x01` Reset.
   - When Reset came back with result `0x02` (Op Code Not Supported), SYSTM repeated the `00`/`01` pair three times about 2 s apart, then went ahead with its commands.
   - It never read `0x2AD6` or `0x2AD8`, and it never sent `0x07` Start/Resume.
4. **MyWhoosh's free-ride (SIM) mode sends `0x11`** with a 0.01 % grade, Crr about 0.0050–0.0053 and Cw 0.51 (**confirmed**, two captures). Its ERG mode sends `0x05`, including 0 W targets during free-ride segments of ERG workouts (**reported**, with a log). MyWhoosh has a "Gradient" (trainer difficulty) setting: at 0 % it sends nearly flat grades (**confirmed** support case).
5. **MyWhoosh trusts the Feature characteristic** (**reported** by a contributor who traced MyWhoosh's code, plus a capture):
   - It reads `0x2ACC` first. It ignores power in Indoor Bike Data unless Feature bit 14 (Power Measurement) is set.
   - It locks in which fields the trainer reports from the **first** `0x2AD2` frame it receives.
   - It drops Cycling Power `0x1818` whenever FTMS `0x1826` is present.
   - These details come from MyWhoosh's Wi-Fi (DIRCON) path. They have not been confirmed over Bluetooth.
6. **Neither app was seen sending `0x04`**, so the Glossary's LEVEL Control Mode may never be triggered by either priority External App (**inferred**).
7. **The Cycling Power service is not needed**:
   - MyWhoosh ignores it when FTMS is present (**reported**).
   - SYSTM subscribes to it if offered, but nothing shows it depends on it (**inferred**).
   - Recommendation: leave it out, and add one test-plan check that SYSTM on Windows shows power and cadence from FTMS alone.
8. **A phone acting as an FTMS peripheral works with MyWhoosh on Windows 11**: an iPhone running QZ controlled ERG (**reported**). In that report the phone's own link to the real bike dropped after 5–15 minutes. SYSTM against an iPhone was captured only over Wi-Fi (DIRCON), not Bluetooth.

## Sources of evidence

The most useful primary material is two QZ (qdomyos-zwift) debug logs. Both were attached to [qdomyos-zwift#5508](https://github.com/cagnulein/qdomyos-zwift/issues/5508) by a rider using SYSTM on a Mac:

- [10:44 session](https://github.com/user-attachments/files/34138084/debug-Thu_Oct_29_10_44_27_2026.log)
- [09:18 session](https://github.com/user-attachments/files/34134918/debug-Thu_Oct_29_09_18_59_2026.log)

In both sessions:

- The Mac connected to QZ running on an iPhone. The phone presented itself as "Wahoo KICKR 0000" over Wahoo Direct Connect (DIRCON: the same GATT services and characteristics carried over TCP on Wi-Fi).
- QZ logs every write it receives as `req?=1 uuid=… dat=…`.
- QZ also offered Wahoo's proprietary `0xE005` characteristic inside the FTMS service ([dirconmanager.cpp](https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/devices/dircon/dirconmanager.cpp)). SYSTM still controlled the trainer through FTMS `0x2AD9` and never used `0xE005`.
- The rider confirmed the first session "opens with ERG then I changed it to level" ([#5508 comment thread](https://github.com/cagnulein/qdomyos-zwift/issues/5508)).

**Caveat:** this is one rider, on a Mac, over DIRCON rather than Bluetooth. The GATT-level behaviour should be the same over Bluetooth, but that is **inferred**.

## 1. Control Point opcodes, by app and mode

| App and mode | Opcode sent | Example payload (decoded) | Confidence and source |
|---|---|---|---|
| SYSTM, ERG | `0x05` Set Target Power | `05 31 00` = 49 W | Confirmed: 10:44 log; [PR #5511](https://github.com/cagnulein/qdomyos-zwift/pull/5511) also reads it as ERG 49 W |
| SYSTM, Level | `0x11` Indoor Bike Simulation | `11 00 00 32 00 28 3C` = wind 0, grade +0.50 %, Crr 0.0040, Cw 0.60 | Confirmed: both logs, identical payload every time |
| SYSTM, connect | `0x00` then `0x01` | `00`, `01` (repeated 3×, about 2 s apart) | Confirmed: both logs |
| SYSTM, `0x04` / `0x07` / `0x08` | not seen | none | Not observed in either session |
| MyWhoosh, SIM / free ride | `0x11` | `11 00 00 14 00 32 33` = +0.20 %, Crr 0.0050, Cw 0.51 | Confirmed: capture in [QZ PR #4983](https://github.com/cagnulein/qdomyos-zwift/pull/4983) |
| MyWhoosh, SIM (grade changes) | `0x11` | +0.98 %, +11.48 %, −2.01 % with Crr 0.0053, Cw 0.51 | Confirmed: trace recorded in [QZ test](https://github.com/cagnulein/qdomyos-zwift/blob/86908787f2ce26de3267c2e3757698caa65ff639/tst/Devices/TestFtmsBikeParser.cpp) |
| MyWhoosh, ERG | `0x05` | 0 W during free-ride segments of an ERG workout | Reported with log: [SmartSpin2k#735](https://github.com/doudar/SmartSpin2k/issues/735) |
| MyWhoosh, connect | not established | the excerpts show only subscriptions, then `0x11` | Unknown whether it sends `0x00` / `0x07` |

What SYSTM's Level mode is, from Wahoo:

- It applies "a standard resistance curve" that rises with speed. Each level is a steeper curve, and levels 0–3 suit most riders ([Wahoo: A Guide to using Level Mode](https://support.wahoofitness.com/hc/en-us/articles/4402565219218); [Choosing a level](https://support.wahoofitness.com/hc/en-us/articles/4402745436690)).
- With a KICKR CLIMB attached, each level is tied to a fixed gradient ([Wahoo: KICKR CLIMB with SYSTM](https://support.wahoofitness.com/hc/en-us/articles/4402696804242)).
- Riders describe the scale as levels 0 to 9 and call the mode "Level/Slope" ([Wahoo forum: Zwift Cog & SYSTM](https://wahoox.forum.wahoofitness.com/t/zwift-cog-systm/30180)).
- On a Zwift Ride (an FTMS trainer), riders report that changing the SYSTM level does change resistance ([Wahoo forum: Zwift Ride and Level mode](https://wahoox.forum.wahoofitness.com/t/zwift-ride-and-level-mode/26679)).

Together with the captures, this fits a simulation grade or curve chosen per level (**inferred**). The captured sessions only ever show +0.50 %. In the 10:44 session there was also a burst of identical re-sends at 10:45:42–46, which may or may not have been level changes. So the level-to-payload mapping is **unknown**.

Half Monty: "ERG mode is the best way to do the RAMP portion of this test". After the ramp the rider stops pedalling and switches to Level mode for the constrained effort ([Wahoo: The Half Monty](https://support.wahoofitness.com/hc/en-us/articles/4404067414418)). A Wahoo team member told a Zwift Cog user there is "not a great solution" for Level-mode workouts on a single-speed Cog, and suggested Half Monty in ERG ([forum post 11](https://wahoox.forum.wahoofitness.com/t/zwift-cog-systm/30180)).

## 2. Connection sequence

**SYSTM (confirmed, both logs).** After service discovery (FTMS `0x1826`, Cycling Power `0x1818`, CSC `0x1816`), SYSTM did the following within about one second:

1. Enabled indications on `0x2AD9` and notifications on `0x2AD2`.
2. Tried to enable notifications on `0x2AD3`. QZ's DIRCON server exposes `0x2AD3` as read-only and refused, and SYSTM carried on anyway.
3. Read `0x2ACC`. QZ returned `83 14 00 00 0C E0 00 00`, which does **not** set the power-measurement bit (bit 14).
4. Enabled `0x2A63` and read `0x2A65`.
5. Enabled `0x2A5B` and read `0x2A5C`.
6. Wrote `00` (QZ answered `80 00 01`), then `01` (QZ answered `80 01 02`, Op Code Not Supported).
7. Repeated the `00`/`01` pair twice more, about 2 s apart.
8. Sent its first mode command: `0x05` in the 10:44 session, `0x11` in the 09:18 session.

SYSTM never read `0x2AD6` or `0x2AD8`. QZ's DIRCON bike exposes neither `0x2AD8` nor `0x2ADA` ([dirconmanager.cpp](https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/devices/dircon/dirconmanager.cpp)), and SYSTM still ran ERG and Level.

A 2022 report from a Raspberry Pi FTMS emulator shows an app reading the Feature characteristic and then writing Request Control before it had enabled indications on `0x2AD9`. The reporter said the app was "Wahoo Systm or RGT", so it is unclear which one did it ([kettlerUSB2BLE#24](https://github.com/360manu/kettlerUSB2BLE/issues/24)). That is weak evidence that a client may write before subscribing.

**MyWhoosh (Wi-Fi / DIRCON on Windows; Bluetooth behaviour not confirmed).** Source: [QZ PR #4983](https://github.com/cagnulein/qdomyos-zwift/pull/4983).

- It reads `0x2ACC` first and believes it. With bit 14 clear it subscribed only to CSC `0x2A5B` and showed 0 W.
- When it decided Indoor Bike Data was useless, it disabled `0x2AD9` and `0x2AD2`.
- In the working session it enabled `0x2AD2` and `0x2A5B` and then wrote `0x11`.
- The contributor also reported, from reading MyWhoosh's code, that MyWhoosh fixes which quantities the trainer reports from the first `0x2AD2` frame and never revisits that. A frame with zero flags cost it the power source for the whole session.

## 3. Characteristics read and subscribed, and what happens when one is missing

| Characteristic | SYSTM | MyWhoosh |
|---|---|---|
| `0x2ACC` Feature | Read at connect. Worked with bit 14 clear (**confirmed**) | Read first and trusted. Bit 14 clear means power is ignored (**reported**) |
| `0x2AD2` Indoor Bike Data | Subscribed (**confirmed**) | Subscribed. Field set fixed from the first frame (**reported**) |
| `0x2AD3` Training Status | Tried to subscribe; continued after refusal (**confirmed**) | Unknown |
| `0x2AD6` Resistance Range | Never read; worked while it was present (**confirmed**) | Unknown. Worked against QZ on iOS, which exposes it (**reported**) |
| `0x2AD8` Power Range | Never read; ERG worked without it (**confirmed**) | ERG worked over Bluetooth against QZ on iOS, which does not expose it (**inferred** from [virtualbike_zwift.swift](https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/ios/virtualbike_zwift.swift) and [#5170](https://github.com/cagnulein/qdomyos-zwift/issues/5170)) |
| `0x2ADA` Machine Status | Worked without it (**confirmed**, the DIRCON bike has none) | Unknown |
| `0x2A63` / `0x2A5B` (Cycling Power / CSC) | Subscribed when offered (**confirmed**) | Drops Cycling Power when FTMS is present (**reported**). Uses CSC for cadence (**confirmed**) |

## 4. Control Point responses: timeouts, retries, tolerated result codes

- **SYSTM**:
  - Tolerated `0x02` Op Code Not Supported for Reset. It retried the Request Control + Reset pair three times, then proceeded (**confirmed**). That the retry was caused by the `0x02` is **inferred**.
  - Accepted `0x01` Success for `0x05` and `0x11` (**confirmed**).
  - Re-sends the current `0x11` about every 31 s even when nothing changed (**confirmed**: 10:44:58 → 10:45:30, and 09:20:18 → 09:20:49 → 09:21:20 → 09:21:51).
- **MyWhoosh**: no captured response handling. The only observed reaction is disabling `0x2AD9` when the Feature or first-frame data looked wrong (**reported**).
- **Timeouts**:
  - The FTMS spec defines when a procedure starts and that the server must indicate when it completes. It gives **no** timeout value (FTMS v1.0 §4.16.4; same in v1.0.1).
  - Neither app's timeout is known.
  - QZ answers immediately, sending the write response and then the `80 op 01` indication ([virtualbike_zwift.swift](https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/ios/virtualbike_zwift.swift)), and both apps work with that.

## 5. Cycling Power (`0x1818`) and Cycling Speed and Cadence (`0x1816`)

- **MyWhoosh** drops `0x1818` whenever `0x1826` is present (**reported**, [PR #4983](https://github.com/cagnulein/qdomyos-zwift/pull/4983)), so it needs power inside `0x2AD2` with Feature bit 14 set. It subscribed to CSC `0x2A5B` (**confirmed**).
- **SYSTM** subscribed to `0x2A63` and `0x2A5B` because they were offered (**confirmed**). We found no evidence that it needs them.
- **Recommendation (inferred):** expose FTMS only, plus Device Information if #6 wants it. Add one test-plan step: SYSTM on Windows shows power and cadence with FTMS alone. Cycling Power stays a cheap fallback if that step fails.

## 6. Reports of a phone acting as the FTMS peripheral

- **MyWhoosh on Windows 11 with QZ on an iPhone 12 over Bluetooth** ([qdomyos-zwift#5170](https://github.com/cagnulein/qdomyos-zwift/issues/5170)):
  - ERG worked at first.
  - After 5–15 minutes the phone's link to the *real* bike dropped ("LowEnergy controller disconnected") and the data froze. This happened only in ERG workouts.
  - Unresolved.
  - QZ's iOS peripheral advertises only a local name and service UUIDs, with no FTMS Service Data, and MyWhoosh still found it (**inferred** from [virtualbike_zwift.swift](https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/ios/virtualbike_zwift.swift)).
- **MyWhoosh on the same iPhone as QZ** works with QZ's background keep-alive beta. An earlier iPad build could not discover QZ's virtual trainer ([QZ FAQ: MyWhoosh](https://github.com/cagnulein/qdomyos-zwift/blob/06d4498fff721a8a76b189fa9a4663d425c4dae2/docs/faq/mywhoosh.md)).
- **SYSTM on a Mac with QZ on an iPhone**: works over Wi-Fi/DIRCON ([#5508](https://github.com/cagnulein/qdomyos-zwift/issues/5508)). No Bluetooth capture found. An iPhone-plus-SYSTM report from 2022 does not say which transport was used ([#1081](https://github.com/cagnulein/qdomyos-zwift/issues/1081)).
- **MyWhoosh has its own virtual shifting**:
  - MyShift has 30 gears, starts in gear 15, and can be turned off ([MyWhoosh: MyShift](https://mywhoosh.com/myshift-mywhooshs-virtual-shifting-explained/)).
  - QZ can forward controller buttons to MyWhoosh over its local-network "MyWhoosh Link / OpenBikeControl" integration ([QZ FAQ](https://github.com/cagnulein/qdomyos-zwift/blob/06d4498fff721a8a76b189fa9a4663d425c4dae2/docs/faq/mywhoosh.md)).

## 7. What the Virtual Trainer should advertise (inferred proposal for #11)

| Item | Proposal | Why |
|---|---|---|
| `0x2ACC` machine features | Cadence (bit 1) + Power Measurement (bit 14), plus Resistance Level (bit 7) if `0x2AD2` reports it. For example `82 40 00 00` | MyWhoosh needs bit 14. SYSTM did not care |
| `0x2ACC` target settings | Resistance (bit 2) + Power (bit 3) + Simulation (bit 13) = `0C 20 00 00`. Do **not** set wheel circumference (14) or spin-down (15) unless they are implemented | Covers `0x04` / `0x05` / `0x11`. QZ sets 14 and 15 without implementing them properly; neither app was seen using them |
| `0x2AD2` | Notify about 1 Hz. Flags include cadence (bit 2) and power (bit 6). Send the **first frame only after the client subscribes**, and with real flags | MyWhoosh fixes the field set from the first frame |
| `0x2AD3` | Read + Notify | SYSTM subscribes. Spec Table 4.1 mandatory properties |
| `0x2AD6` | Present (required when bit 2 is set). Use the 6-byte legacy layout, see §8.6 | Matches QZ and SmartSpin2k. SYSTM never read it |
| `0x2AD8` | Present (required when bit 3 is set), 6 bytes | Spec C.4. Neither app was seen to need it |
| `0x2AD9` | Write + Indicate | See §8.7 on the spec's "Encryption" column |
| `0x2ADA` | Notify | Spec C.6 (required when the Control Point exists) |

Control Point behaviour:

- Answer every write with an indication `80 <op> <result>`.
- Return Success for `0x00`, `0x01`, `0x07` and `0x08`. Returning Success for Reset avoids SYSTM's retry loop.
- Accept commands even if `0x00` was not sent first (MyWhoosh's sequence is unknown).
- Accept `0x04` with a 1-byte parameter (UINT8 per spec) or a 2-byte one (SINT16, which [SmartSpin2k parses](https://github.com/doudar/SmartSpin2k/blob/782c2b5e303115f90bf8f81b724da5717362de39/src/BLE_Fitness_Machine_Service.cpp)).
- Treat a repeated identical `0x11` as a refresh, not a new grade, so the Virtual Gear is kept.

## 8. FTMS reference (Bluetooth SIG FTMS v1.0, 2017-02-14; checked against v1.0.1, 2024-10-01)

Sources:

- [FTMS v1.0 spec page](https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0/) ([PDF](https://www.bluetooth.org/DocMan/handlers/DownloadDoc.ashx?doc_id=423422))
- [FTMS v1.0.1 (HTML)](https://www.bluetooth.com/specifications/specs/html/?src=ftms-v1-0-1_1756429637/FTMS_v1.0.1/out/en/index-en.html)
- [GATT Specification Supplement, 2026-09-09](https://btprodspecificationrefs.blob.core.windows.net/gatt-specification-supplement/GATT_Specification_Supplement.pdf)

All values are little-endian (§1.7).

### 8.1 Control Point (`0x2AD9`) opcodes (Table 4.15)

| Op | Name | Parameter |
|---|---|---|
| `0x00` | Request Control (M) | none |
| `0x01` | Reset (M) | none |
| `0x02` | Set Target Speed | UINT16, km/h, 0.01 |
| `0x03` | Set Target Inclination | SINT16, %, 0.1 |
| `0x04` | Set Target Resistance Level | **UINT8**, unitless, **0.1** (same in v1.0.1) |
| `0x05` | Set Target Power | SINT16, W, 1 |
| `0x06` | Set Target Heart Rate | UINT8, bpm, 1 |
| `0x07` | Start or Resume (M) | none |
| `0x08` | Stop or Pause (M) | UINT8: `01` stop, `02` pause |
| `0x09`–`0x10` | Targeted energy / steps / strides / distance / time / HR-zone times | various (not used by bikes here) |
| `0x11` | Set Indoor Bike Simulation Parameters | wind SINT16 m/s 0.001; grade SINT16 % 0.01; Crr UINT8 0.0001; Cw UINT8 kg/m 0.01 (7 bytes in total) |
| `0x12` | Set Wheel Circumference | UINT16, mm, 0.1 |
| `0x13` | Spin Down Control | UINT8: `01` start, `02` ignore. On success the response carries target speed low/high (UINT16 0.01 km/h each) |
| `0x14` | Set Targeted Cadence | UINT16, rpm, 0.5 |
| `0x80` | Response Code | see below |

Each optional opcode is mandatory if its Target Setting feature bit is set, and excluded otherwise (C.1–C.15).

Every procedure except Request Control needs control permission. Permission lasts until disconnection, until the server sends status `0xFF` Control Permission Lost, or until the client sends Reset (§4.16.2.1).

### 8.2 Response indication (§4.16.2.22, Table 4.24)

Format: `80 <request op> <result> [response parameter]`.

| Result | Meaning |
|---|---|
| `0x01` | Success |
| `0x02` | Op Code Not Supported |
| `0x03` | Invalid Parameter (bad format or out of range) |
| `0x04` | Operation Failed (for example Start when already started) |
| `0x05` | Control Not Permitted |

The server sends the write response first, then the indication (App. 2).

ATT error responses that reject a write outright (§4.16.3), named by reference to the Core Specification Supplement Part B §1.2 (byte values not re-checked here):

- **Procedure Already In Progress**: a write arrived before the previous procedure's indication.
- **Client Characteristic Configuration Descriptor Improperly Configured**: indications on `0x2AD9` are not enabled.

A write rejected with an ATT error is not a started procedure (§4.16.4). **No timeout value is specified.**

### 8.3 Fitness Machine Status (`0x2ADA`) opcodes (Table 4.26)

| Op | Meaning |
|---|---|
| `01` | Reset |
| `02` | Stopped or paused by user (+ UINT8) |
| `03` | Stopped by safety key |
| `04` | Started or resumed by user |
| `05` | Target speed changed |
| `06` | Target incline changed |
| `07` | Target resistance level changed (UINT8 0.1 in v1.0; **SINT16** 0.1 in v1.0.1) |
| `08` | Target power changed (SINT16 W) |
| `09`–`11` | Other targets changed |
| `12` | Indoor bike simulation parameters changed (+ the 6-byte array) |
| `13` | Wheel circumference changed |
| `14` | Spin-down status: `01` requested, `02` success, `03` error, `04` stop pedalling |
| `15` | Targeted cadence changed |
| `FF` | Control Permission Lost |

When a client changes something, the server notifies the *other* clients (§4.17.1).

### 8.4 Feature (`0x2ACC`) bits: two UINT32 fields (Tables 4.3, 4.4)

- **Machine features:**

  | Bit | Feature |
  |---|---|
  | 0 | Average speed |
  | 1 | Cadence |
  | 2 | Total distance |
  | 3 | Inclination |
  | 4 | Elevation gain |
  | 5 | Pace |
  | 6 | Step count |
  | 7 | Resistance level |
  | 8 | Stride count |
  | 9 | Expended energy |
  | 10 | Heart rate |
  | 11 | Metabolic equivalent |
  | 12 | Elapsed time |
  | 13 | Remaining time |
  | 14 | **Power measurement** |
  | 15 | Force on belt and power output |
  | 16 | User data retention |

- **Target settings:**

  | Bit | Feature |
  |---|---|
  | 0 | Speed |
  | 1 | Inclination |
  | 2 | **Resistance** |
  | 3 | **Power** |
  | 4 | Heart rate |
  | 5–12 | Targeted energy / steps / strides / distance / time / HR zones |
  | 13 | **Indoor bike simulation** |
  | 14 | Wheel circumference |
  | 15 | Spin down |
  | 16 | Targeted cadence |

- **Range characteristics** (Table 4.1):
  - `0x2AD6` is mandatory when target bit 2 is set.
  - `0x2AD8` is mandatory when target bit 3 is set.
  - `0x2ADA` is mandatory when the Control Point exists.

### 8.5 Indoor Bike Data (`0x2AD2`) (FTMS §4.9 and GSS §3.139)

- 16-bit flags. Bit 0 is More Data; when it is **0**, Instantaneous Speed is present.
- Fields in order, each present when its flag bit is set:

  | Flag bit | Field | Type and unit |
  |---|---|---|
  | (bit 0 = 0) | Instantaneous speed | UINT16, 0.01 km/h |
  | 1 | Average speed | UINT16 |
  | 2 | Instantaneous cadence | UINT16, 0.5 rpm |
  | 3 | Average cadence | UINT16 |
  | 4 | Total distance | UINT24, m |
  | 5 | Resistance level | see §8.6 |
  | 6 | Instantaneous power | SINT16, W |
  | 7 | Average power | SINT16 |
  | 8 | Energy | total UINT16, per hour UINT16, per minute UINT8 |
  | 9 | Heart rate | UINT8 |
  | 10 | MET | UINT8, 0.1 |
  | 11 | Elapsed time | UINT16, s |
  | 12 | Remaining time | UINT16, s |

- Notify "typically once per second" (§4.9.1).
- Training Status (`0x2AD3`) is a flags byte plus a status byte (plus an optional string). Common values: `01` Idle, `0C` Watt Control, `0D` Manual Mode (Table 4.13).

### 8.6 Spec drift to watch

- **`0x2AD6` Supported Resistance Level Range.**
  - The original SIG XML that most firmware was written against defines SINT16 min, SINT16 max and UINT16 increment, each with 0.1 resolution, 6 bytes in total ([gatt-xml mirror](https://github.com/oesmith/gatt-xml/blob/master/org.bluetooth.characteristic.supported_resistance_level_range.xml)).
  - The current GSS (2026-09-09, §3.231) defines three **uint8** fields, labelled "M = 1, d = 1, b = 0".
  - QZ (`0A 00 96 00 0A 00`) and SmartSpin2k (`01 00 64 00 01 00`) both use the 6-byte layout.
  - Proposal: use 6 bytes (**inferred**).
- **Indoor Bike Data resistance field.** The old XML says SINT16 with resolution 1; the current GSS says uint8.
- **`0x04` parameter.** The spec says UINT8, but at least one widely used server parses SINT16 (see §7).
- **Status `0x07` parameter.** v1.0 says UINT8; v1.0.1 says SINT16.

### 8.7 Security and advertising

- Table 4.1 (v1.0 and v1.0.1) lists the Control Point's security permission as **Encryption**; every other characteristic is "None".
- QZ's iOS server does not require encryption, and both apps work with it ([virtualbike_zwift.swift](https://github.com/cagnulein/qdomyos-zwift/blob/3cccda7d6cfe0dcfb179ee025adf547d9d58d3eb/src/ios/virtualbike_zwift.swift)).
- Requiring encryption would force pairing on Windows. Proposal: no encryption (**inferred**; #6 and #11 to decide).
- §3 defines FTMS Service Data in the advertisement: Flags with bit 0 = available, and Machine Type with bit 5 = indoor bike. CoreBluetooth cannot advertise it (#6). MyWhoosh found a peripheral without it (§6).

## 9. Open questions

1. **How does SYSTM's level index (0–9) map to the `0x11` parameters, and does a level change re-send `0x11` at all?** To settle: have the Bridge log every Control Point write, then step through levels 0–9 in SYSTM on Windows.
2. **Does MyWhoosh over Bluetooth on Windows send `0x00` / `0x07`, and does it behave the same as over Wi-Fi?** It is known to read the Feature first, trust bit 14 and fix the field set from the first frame. To settle: the same logging, in a MyWhoosh free ride and an ERG workout.
3. **What are each app's Control Point timeouts and retry limits?** Unknown. Answer quickly and always indicate.
4. **Does SYSTM on Windows Bluetooth list a trainer that has no Cycling Power service?** Expected yes, but untested.

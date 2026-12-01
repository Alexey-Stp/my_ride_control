# Zwift Click BLE protocol (v1 and v2)

Research for issue #3. Researched 2026-12-01. Every source link is pinned to a commit, so line numbers stay valid. Terms (Bridge, Shifter, Shift, Virtual Gear, External App) are as defined in `GLOSSARY.md`.

## Short answer

- **Both generations work from iOS through plain CoreBluetooth with no crypto.** Both use Zwift's "ZAP" custom service `00000001-19CA-4651-86E5-FA29DCDD09D1` and its three characteristics: Async `…0002` (notify, button frames), SyncRX `…0003` (write, commands) and SyncTX `…0004` (indicate, handshake replies). Write the ASCII bytes `RideOn` to SyncRX and the Click sends **plaintext** protobuf frames.
- **How to tell them apart:** both advertise the name `Zwift Click`. The manufacturer data has company ID `0x094A` (Zwift, Inc.). Its first payload byte is `0x09` for a v1, `0x0A` for the v2 right pod and `0x0B` for the v2 left pod. A v2 is **two BLE peripherals**, one per pod.
- **Click v1:** a single unit. After `RideOn`, frame type `0x37` carries protobuf `{1: plus, 2: minus}`, where `0` means pressed and `1` released. No lock and no keep-alive are known.
- **Click v2:** two pods. The host sends `RideOn 02 03` (plus two optional GET probes). Frame type `0x23` carries a 32-bit button bitmap where a cleared bit means pressed: `+` is `0x1000` (right pod), `−` is `0x100` (left pod), and `B` is `0x20` (right pod).
  - The right pod is never locked.
  - **The left pod (the one with `−`) is locked by Zwift.** It stops sending buttons about a minute after connecting unless it holds a time-limited unlock (about 24 h). Only Zwift's servers can sign that unlock, normally through the Zwift app.
  - Idle pods also go to sleep after about 65 s.
- **Encryption (ECDH P-256, then HKDF-SHA256, then AES-256-CCM with a 4-byte tag) is optional.** It is a legacy, opt-in mode of the same protocol and is not needed on current firmware. If it is ever needed, CryptoKit covers ECDH and HKDF, but **AES-CCM is not in CryptoKit or in public CommonCrypto**. It would have to be written by hand on top of AES-ECB.
- **What this means for the Bridge:**
  - A Click v1 is a clean Shifter.
  - With a Click v2, the Bridge can use the right pod alone without help: `+` for Shift up, and remap `B` for Shift down.
  - Using the left pod's `−` needs one of three things: a daily unlock in the Zwift app, a reset about once a minute with a 1–2 s gap each time, or calling Zwift's private unlock API with the rider's Zwift login (not recommended).

## 1. Recognising a Click and its generation

| Field | Click v1 | Click v2 left pod | Click v2 right pod | Source |
|---|---|---|---|---|
| Local name | `Zwift Click` | `Zwift Click` | `Zwift Click` | [bc-detect-test], [bc-emu-v2] |
| Manufacturer company ID | `0x094A` (2378, Zwift, Inc.) | same | same | [bc-const-uuids], [zp-const], [zb-proto-const] |
| First manufacturer-data payload byte | `0x09` ("BC1") | `0x0B` | `0x0A` | [bc-const-types], [zp-const], [zb-proto-const], [rc-const] |
| Buttons | `+`, `−` | D-pad (up/down/left/right) and `−` | `Y` `Z` `A` `B` and `+` | [bc-v2-left], [bc-v2-right], [zb-proto-buttons] |
| Advertised service | `00000001-19CA-4651-86E5-FA29DCDD09D1` (zwiftplay filters its scan on it; BikeControl's native detection requires it, or `FC82`, in the advertised services) | same (assumed) | same (assumed) | [zp-scan], [bc-detect] |

Other Zwift device-type bytes for context: Play left `0x03`, Play right `0x02`, Play firmware 2 `0x0E`, Ride right `0x07`, Ride left `0x08` ([bc-const-types]).

**iOS specifics (inferred from the BLE spec, not from Click code):** CoreBluetooth hands back `kCBAdvDataManufacturerData` *including* the 2-byte little-endian company ID. So the bytes read `4A 09 <type> …`, and the type byte is at index 2, not 0. The Android, Qt and Dart libraries quoted above strip the company ID, which is why they read index 0.

**Conflicting source:** qdomyos-zwift labels device byte `11` (`0x0B`) as "v1" ([qz-detect]). That comment arrived in an AI-assisted commit ([qz-commit-4746]). Before that commit, qdomyos-zwift used `11` only to *pick the preferred* "Zwift Click" peripheral when several were present. Three independent sources say otherwise: BikeControl's detection unit test (`0x09` is `ZwiftClick`, `0x0B` is `ZwiftClickV2`, [bc-detect-test]), zwiftboard's hardware-tested constants (`0x0B` left, `0x0A` right, [zb-proto-const]) and zwiftplay (`BC1 = 9`, [zp-const]). **Treat `0x09` as v1 and `0x0A`/`0x0B` as v2.** The fingerprint in #2 should confirm this.

## 2. GATT layout

| UUID | Name in sources | Properties | Use | Source |
|---|---|---|---|---|
| `00000001-19CA-4651-86E5-FA29DCDD09D1` | ZAP custom service | — | — | [zp-uuids], [bc-const-uuids] |
| `00000002-19CA-…` | ASYNC | Notify | Button, battery and status frames from the Click; the v2 `FF 03` unlock challenge also arrives here | [zp-readme-gatt], [bc-subscribe], [zb-agents-unlock] |
| `00000003-19CA-…` | SYNC_RX | Write, Write Without Response | Host-to-Click commands (`RideOn`, GETs, `FF 04 00`, reset `18`, vibrate) | [zp-readme-gatt], [bc-handshake], [qz-ios-write] |
| `00000004-19CA-…` | SYNC_TX | Indicate, Read | Click-to-host handshake reply (the `RideOn…` echo) | [zp-readme-gatt], [bc-subscribe], [zb-echo] |
| `00000005-19CA-…` | "DEBUG" in the Companion app | Notify/Indicate (has CCCD) | Unused by every implementation | [zp-uuids], [jt-gatt] |
| `00000006-19CA-…` | "UNKNOWN_6" | Indicate, Read, Write, WWR | Unused by every implementation | [zp-uuids], [zp-readme-gatt], [jt-gatt] |
| `00000100-` and `00000101-19CA-…` | "Click V2 unlock" | Write | Present only in BikeControl's *emulated* v2 profile; **not confirmed on hardware** | [bc-emu-v2] |

Standard services on a real Click v1: Generic Attribute `0x1801`, Device Information `0x180A` (manufacturer `2A29`, serial `2A25`, hardware rev `2A27`, firmware rev `2A26`) and Battery `0x180F`/`2A19` ([jt-gatt]). The dump shows **no HID service (`0x1812`)**, so iOS does not take the device over as a system HID device and CoreBluetooth can reach it. A second address (MAC+1) can advertise the Nordic DFU service `0xFE59` ([zp-readme-dfu]).

Newer Zwift hardware (Ride, Click v2) may expose the same three characteristics under the 16-bit service `0xFC82` instead. BikeControl looks for `FC82` first, then the 128-bit UUID ([bc-services]). zwiftboard matches the characteristics by UUID across *all* services ([zb-readme-proto]). **The Bridge should do the same: match on the characteristic UUIDs, not on the service.**

## 3. Handshake

### 3.1 Click v1 — plaintext (what every current implementation uses)

1. Connect, then discover the characteristics.
2. Turn on notifications on Async `…0002` and indications on SyncTX `…0004` ([bc-subscribe], [qz-ios-subscribe]).
3. Write `52 69 64 65 4F 6E` (`RideOn`, 6 bytes, nothing after it) to SyncRX `…0003`. Write Without Response works ([bc-handshake], [qz-ios-write], [qz-handshake]).
4. The Click replies with a bare `RideOn` on SyncTX, the "unencrypted mode" response ([zp-dispatch]). From then on Async carries plaintext frames (section 4).

**Provenance:** cagnulein found this on 2024-02-06 ("if i send `52 69 64 65 4f 6e` the click sends the data without any encryption", [zp-pr3-discovery]). ajchellew confirmed it: the encrypted path only starts when the 2-byte suffix and a key follow `RideOn` ([zp-bypass-comment]).

If no frames arrive, qdomyos shows "UPGRADE THE FIRMWARE" after about 10 s ([qz-fw-toast]). BikeControl's troubleshooting gives the same advice for "does not send any data" ([bc-troubleshoot]). A BikeControl user with a v1 fixed "disconnects right away" by updating the firmware ([bc-issue-127]). **Inference: very old firmware may not offer the plaintext path.**

### 3.2 Click v1 — encrypted (legacy and optional; documented for completeness)

| Step | Bytes | Source |
|---|---|---|
| Host to SyncRX | `RideOn` + `00 09` + 64-byte host P-256 public key (X‖Y, no `04` prefix) | [zp-handshake-build], [zp-const] |
| Click to SyncTX | `RideOn` + `01 03` + 64-byte device public key | [zp-const], [zp-dispatch] |
| Every later frame | `counter (4 bytes)` ‖ `AES-CCM ciphertext` ‖ `tag (4 bytes)`; the plaintext is `type byte` ‖ protobuf | [zp-decrypt-frame], [zp-crypto-decrypt] |

zwiftplay notes that the two bytes after `RideOn` "don't actually seem to matter" as long as the header is 8 bytes. Zwift's own capture used `01 02`, and a Play replied `01 01` ([zp-const], [zp-readme-capture]). The primitives are covered in section 5.

### 3.3 Click v2 — plaintext with a locked left pod

Each pod is its own peripheral and gets its own session:

1. Subscribe to Async and SyncTX as for v1.
2. Write the activation frames to SyncRX, about 100 ms apart:
   - `52 69 64 65 4F 6E 02 03` (`RideOn 02 03`)
   - `00 08 00`
   - `00 08 10`

   The two short frames decode as ZP `GET` (opcode `0x00`) of data object `0` (`PAGE_DEV_INFO`) and of data object `16` (`PAGE_CLIENT_SERVER_CONFIGURATION`) ([zb-activation], [bc-opcode], [bc-do-enum], [bc-get-field]). BikeControl sends only `RideOn 02 03` ([bc-v2-right-hs], [bc-v2-left-hs]).
3. **An unlocked pod** echoes `RideOn…` on SyncTX ([zb-echo]). BikeControl treats `RideOn 02 03` as the v2 reply prefix ([bc-const-req]).
4. **The pod also sends a challenge on Async:** `FF 03 00 <protobuf payload>` (opcode `0xFF` = `VENDOR_MESSAGE`, sub-type `03`) ([zb-agents-unlock], [bc-vendor-capture]).
   - A bare `FF 04 00` written to SyncRX keeps an *already-unlocked* pod streaming. BikeControl sends `RideOn`, then `FF 04 00`, when its stored unlock is less than 24 h old ([bc-unlock-hs], [bc-unlock-window]).
   - The bare `FF 04 00` does **not** create or renew an unlock ([zb-unlock-go], [zb-agents-unlock]).
5. **Granting an unlock (left pod):** the Zwift game POSTs the challenge payload to Zwift's d-lock service, authenticated as the "Zwift Game Client" Keycloak client with the rider's Zwift account. It then writes the server's reply back as `FF 04 00 <reply>` ([zb-unlock-client], [zb-agents-unlock]). BikeControl relays Rouvy's reply the same way and counts a reply of at least 11 bytes as an unlock ([bc-rouvy-reply]). **"No local forge is known"** ([zb-agents-unlock]): the signing key lives on Zwift's servers.

**How the lock behaves:**

- The **right pod is never locked** ([bc-never-locked], [bc-blog]).
- The **left pod**, without a valid unlock, sends buttons for roughly 45–65 s after connecting. Then its button engine goes silent while the link and the battery and status frames keep flowing ([zb-agents-unlock], [bc-l10n-v2]).
- An unlock lasts about **24 h** ([bc-unlock-window], [bc-l10n-v2], [bc-blog]). The firmware tested was 1.1 and 1.2 ([bc-blog]).
- Users unlock by pairing the Click v2 in the **full Zwift app** (a free account is enough; Companion does not work), then quitting Zwift before connecting another app ([bc-troubleshoot], [qz-faq]).

**Restart workaround:** writing the single byte `18` (ZP `RESET`, opcode 24) to SyncRX reboots a pod. The pod re-advertises within seconds and gets another minute of buttons. BikeControl's "restart every minute" mode is built on this; the left pod drops out for 1–2 s each time ([bc-opcode], [zb-reset], [bc-l10n-v2]). BikeControl's exact timing logic is closed-source; its `ClickLogic` is a stub ([bc-clicklogic-stub]).

**Pairing between the pods:** the left pod is the pair's BLE "anchor". The right pod's presses are mirrored to the left pod over a private radio link, so they arrive on **both** pods' streams. The left pod's own presses arrive only on its own stream ([zb-agents-mirror]). This is why BikeControl's legacy mode connects to the left pod only and still shows every button ([bc-v2-unified]). However, the left pod is the locked one.

### 3.4 Is encryption required?

| | Click v1 | Click v2 |
|---|---|---|
| Plaintext path | **Yes**: bare `RideOn` (current firmware) | **Yes**: `RideOn 02 03` |
| ECDH/AES-CCM link encryption | Optional legacy mode; nobody uses it today | No source uses it or needs it |
| Zwift authorization | None known | **Left pod only**: server-signed, time-limited (~24 h) unlock |
| Confirmed in code | qdomyos, BikeControl, zwiftplay and jat255 all run plaintext | zwiftboard ("verified on Click V2 hardware") and BikeControl |

## 4. Message formats

**Framing:** every frame is `type/opcode byte` ‖ `protobuf message`. The messages are proto2-style, so fields are sent even when they hold the default value, which is why Click v1 frames always have both fields ([bc-get-field] shows a `required` field).

| Type byte | Meaning | Direction | Seen on | Source |
|---|---|---|---|---|
| `0x37` (55) | Click v1 keypad status (`ClickKeyPadStatus`) | Click → host, Async | v1 | [bc-const-msg], [bc-click-proto] |
| `0x23` (35) | `CONTROLLER_NOTIFICATION` (`RideKeyPadStatus`: field 1 = bitmap, field 3 = analog) | Click → host, Async | v2, Ride, Play fw2 | [bc-opcode], [bc-ride-proto], [zb-proto-notes] |
| `0x15` (21) | "Empty" or idle frame | Click → host | v1 | [zp-const], [bc-processdata] |
| `0x19` (25) | Battery (`BATTERY_NOTIF`, field 2 = percent) | Click → host | v1 and v2 (e.g. `19 10 50` = 80 %) | [zp-const], [bc-battery-field], [zb-agents-unlock] |
| `0x2A` (42) | `LOG_DATA` | Click → host | v2 | [bc-opcode], [zb-agents-unlock] |
| `0x3C` / `0x3E` | `GET_RESPONSE` / `STATUS_RESPONSE` | Click → host | v2 | [bc-opcode], [bc-ride-process] |
| `0xFF` | `VENDOR_MESSAGE`: `FF 03 …` challenge (Click → host); `FF 04 00 …` answer (host → Click); `FF 05 …` status frames | both | v2 | [bc-vendor-capture], [zb-agents-unlock], [bc-const-req] |
| `0x00` | `GET` (host → Click, e.g. `00 08 00`) | host → Click | v2 | [bc-opcode], [zb-activation] |
| `0x18` (24) | `RESET` (host → Click, single byte) | host → Click | v2 (and probably v1, untested) | [bc-opcode], [zb-reset] |
| `0x12 …` | Vibrate (`12 12 08 0A 06 08 02 10 00 18 <pattern>`) | host → Click | Play and Ride only; BikeControl turns it off for Click v1 and v2 | [bc-vibrate], [qz-vibrate] |

### 4.1 Click v1 buttons (`0x37`)

Protobuf `ClickKeyPadStatus`: field 1 is `Button_Plus` and field 2 is `Button_Minus`. Both are the enum `PlayButtonStatus`, where **`ON = 0` means pressed and `OFF = 1` means released** ([bc-click-proto], [bc-btn-enum], [zp-click-parse]). These bytes were captured from a real Click ([zp-pr3-bytes], [zp-click-test]):

| State | Async bytes |
|---|---|
| Nothing pressed | `37 08 01 10 01` |
| `+` held | `37 08 00 10 01` |
| `−` held | `37 08 01 10 00` |

The Click sends the **same state several times**, so treat the frames as levels and act on edges. BikeControl drops repeats ([bc-dedupe]). jat255 logged a single press as 2–4 frames ([jt-app]). qdomyos checks byte offsets 2 and 4 directly ([qz-0x37]). A proper protobuf decode is safer.

### 4.2 Click v2 buttons (`0x23`)

Field 1 is a uint32 varint bitmap, and **bit = 0 means pressed** ([zb-proto-notes], [qz-ride-mask], [bc-ride-masks]).

| Bit | Button | Pod | Source |
|---|---|---|---|
| `0x00001` / `0x00002` / `0x00004` / `0x00008` | Left / Up / Right / Down | left | [zb-proto-buttons], [qz-ride-mask] |
| `0x00010` / `0x00020` / `0x00040` / `0x00080` | A / B / Y / Z | right | same |
| `0x00100` | **`−`** (`SHFT_UP_L` in Ride naming) | left | same; [bc-emu-v2] |
| `0x01000` | **`+`** (`SHFT_UP_R` in Ride naming) | right | same; [bc-emu-v2] |

Example frames below are **derived** by varint-encoding the bitmap with every other bit set, as in BikeControl's "released" frame `08 FF FF FF FF 0F` ([bc-released]). qdomyos's byte-offset fallback matches them: byte 3 = `0xDF` for "right top" and `0xFD` for "left top" ([qz-0x23-fallback]).

- Idle: `23 08 FF FF FF FF 0F`
- `+` held: `23 08 FF DF FF FF 0F`
- `−` held: `23 08 FF FD FF FF 0F`
- `B` held: `23 08 DF FF FF FF 0F`

**Decode by masks, never by matching whole frames.** The generated `zwift.proto` enum in BikeControl lists different values for some bits (e.g. `Z_BTN = 256`) ([bc-proto-enum-stale]). The hand-written mask table that BikeControl actually uses ([bc-ride-masks]) matches qdomyos and zwiftboard, so the generated enum is stale.

### 4.3 Keep-alive and periodic traffic

- **Click v1:** the Click sends idle `0x15` frames and battery `0x19` frames on its own ([zp-const], [jt-app]). No implementation sends a host keep-alive, and none reports idle disconnects on v1. The Zwift support article on the LED going dark is about saving battery, not a disconnect ([bc-issue-68]).
- **Click v2:** zwiftboard writes `RideOn` every 3 s as a *liveness probe* only; it does not keep a pod awake. A **pod sleeps about 65 s after its last own button frame** (observed on Windows with a lone right pod), whatever the host writes. zwiftboard's workaround writes `18` after 55 s of button silence, so the pod reboots on schedule ([zb-agents-keepalive], [zb-reset]). BikeControl says its closed-source keep-awake needs the left pod powered on nearby, though not connected ([bc-l10n-keepawake], [bc-changelog-sleep]).

## 5. Crypto, only if the encrypted path is ever needed

These parameters are cross-checked in three independent implementations: Kotlin with BouncyCastle ([zp-crypto-dir]), C# with .NET `AesCcm` ([zp-net-crypto]) and C++ with OpenSSL ([qz-crypto]).

| Step | Parameters | CryptoKit (iOS 13+/14+) | Notes |
|---|---|---|---|
| Key pair | ECDH on **secp256r1 / P-256** ([zp-curve]) | `P256.KeyAgreement.PrivateKey()` | — |
| Public key on the wire | 64 bytes = X‖Y, each 32 bytes big-endian, **no `04` prefix** | `publicKey.rawRepresentation` *is* exactly this ([sc-raw]); init with `PublicKey(rawRepresentation:)` | zwiftplay's Kotlin can produce a shorter key when X or Y has a leading zero byte ([zp-pubkey-bug]); OpenSSL pads to 32 ([qz-pad]). CryptoKit is correct. |
| Shared secret | ECDH X-coordinate, 32 bytes | `sharedSecretFromKeyAgreement(with:)` | — |
| KDF | **HKDF-SHA256**, IKM = shared secret, **salt = devicePub(64) ‖ hostPub(64)**, **info = empty**, **L = 36** ([zp-hkdf-salt], [zp-hkdf], [qz-hkdf]) | `HKDF<SHA256>.deriveKey(inputKeyMaterial:salt:info:outputByteCount:)` ([sc-hkdf]) or `SharedSecret.hkdfDerivedSymmetricKey(using:salt:sharedInfo:outputByteCount:)` | jat255's failed attempt used `info = "handshake data"` and 65-byte keys ([jt-app]), so don't copy that. |
| Key and IV | key = OKM[0..<32] (**AES-256**), iv = OKM[32..<36] (4 bytes) ([zp-split]) | Slicing | — |
| Cipher | **AES-256-CCM**, **nonce = iv(4) ‖ counter(4) = 8 bytes** (so L = 7), **tag = 4 bytes** (M = 4), **no AAD** ([zp-ccm], [zp-nonce], [zp-crypto-const]) | **Not available.** CryptoKit has only AES-GCM and ChaChaPoly. | Public `CommonCryptor.h` offers only the ECB/CBC/CFB/CTR/OFB/RC4/CFB8 modes ([cc-public-modes]). `kCCModeCCM` is in the **private** `CommonCryptorSPI.h` ([cc-spi-ccm]), which an App Store app should not use. |
| Counter | The 4 bytes sent before each ciphertext go into the nonce *as they appear on the wire* ([zp-nonce]) | — | The README shows them little-endian (`01 00 00 00`) ([zp-readme-capture]). |

**Writing AES-CCM by hand:** about 100 lines of Swift following NIST SP 800-38C. It needs CBC-MAC over `B0` and the payload, plus CTR encryption with counter blocks `A_i = flags ‖ nonce ‖ i`. Both are built from single-block AES-256 encryption through public `CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, …)`. Test it against an OpenSSL `EVP_aes_256_ccm` vector made with 8-byte nonces and 4-byte tags before trusting it. **Recommendation: don't build this unless the fingerprint in #2 shows the plaintext path is refused.**

The Click v2 unlock is a **different** mechanism: a server-signed challenge reply. No on-device cryptography can produce it ([zb-agents-unlock]).

## 6. v1 vs v2 at a glance

| | Click v1 | Click v2 |
|---|---|---|
| Form | One unit, two buttons | Two pods, 10 buttons |
| BLE peripherals | 1 (type `0x09`) | 2 (left `0x0B`, right `0x0A`) |
| Start frame | `RideOn` | `RideOn 02 03` (+ `00 08 00`, `00 08 10`) |
| Reply suffix after `RideOn` | none (plaintext) / `01 03` (encrypted) | `02 03` |
| Button frame | `0x37`, two enums, 0 = pressed | `0x23`, bitmap, 0 = pressed |
| `+` / `−` | field 1 / field 2 | `0x1000` (right pod) / `0x100` (left pod) |
| Lock | none known | left pod needs a ~24 h server-signed unlock |
| Idle behaviour | no known disconnects | pod sleeps ~65 s after its last press (seen on Windows) |
| Latest firmware known to BikeControl | 1.1.0 ([bc-click-fw]) | 1.2.0 ([bc-v2-fw]) |

## 7. Implications for the Bridge

- **Detection:** match the name `Zwift Click` and/or the ZAP service UUID, then read byte index 2 of `kCBAdvDataManufacturerData` (`4A 09 xx`). `0x09` means v1. `0x0A`/`0x0B` means a v2 pod, and each pod is a separate `CBPeripheral`.
- **Click v1:** subscribe, write `RideOn`, decode `0x37`, then send Shift up on the `+` released→pressed edge and Shift down on the `−` edge. Ignore repeated frames. Whether a held button repeats Shifts is a product decision; qdomyos repeats every 500 ms ([qz-autorepeat]).
- **Click v2, no Zwift at all:** connect the **right pod only**. Map `+` to Shift up and `B` to Shift down, which is what BikeControl's "right side only" mode does ([bc-right-only-remap]). Handle the ~65 s idle sleep by resetting with `18` before it hits, or by reconnecting quickly.
- **Click v2 with `−` on the left pod:** pick one.
  - (a) The rider unlocks it once a day in the Zwift app on the same or another device and closes Zwift. The Bridge then sends `RideOn 02 03` and answers the `FF 03` challenge with `FF 04 00`.
  - (b) Reset the left pod about once a minute, accepting 1–2 s gaps.
  - (c) Call Zwift's d-lock API as the "Zwift Game Client" with the rider's Zwift login. This impersonates Zwift's own client, needs a network connection and stored Zwift tokens, and probably breaks Zwift's terms. **Not recommended.**
- **Firmware risk:** Zwift has already shipped lock-enforcing firmware for the Ride V2 (≥1.3.0) and the Click v2 ([bc-ride-lock], [bc-blog]). The rider should **not update Click firmware** without checking first. The Bridge should read `2A26` and warn when the version is newer than any it has been tested with.

## 8. Confirmed vs inferred

| Claim | Status |
|---|---|
| UUIDs and characteristic roles | Confirmed by five codebases and a real v1 GATT dump |
| v1 plaintext via bare `RideOn` and the `0x37` frame bytes | Confirmed: real bytes from a real Click |
| Device-type bytes 09 / 0A / 0B | Confirmed by BikeControl tests and zwiftboard hardware; qdomyos's "11 = v1" label conflicts and looks wrong |
| v2 activation trio and `0x23` bitmap masks | Confirmed in zwiftboard ("verified on Click V2 hardware") and qdomyos; BikeControl agrees |
| Full v2 example frames (`23 08 FF DF FF FF 0F`) | Derived; consistent with qdomyos offsets |
| Left-pod lock, ~1 min cutoff, ~24 h unlock, server-signed | Confirmed by two independent projects and their user reports |
| v1 has no lock | Inferred: no source reports one, but it is firmware-dependent |
| ~65 s idle sleep of v2 pods | Observed on Windows only (zwiftboard); unverified on iOS |
| iOS manufacturer-data layout `4A 09 type` | Inferred from the BLE spec and CoreBluetooth behaviour |
| AES-CCM missing from CryptoKit and public CommonCrypto | Confirmed in Apple's headers and swift-crypto |
| `00000100/0101` unlock characteristics on v2 | Unconfirmed (emulator only) |

## 9. Open questions the nRF Connect fingerprint (#2) should settle

1. **Generation:** one unit or two pods? Record the manufacturer data bytes (expect `4A 09 09`, or `4A 09 0A`/`0B`) and the advertised name.
2. Is `00000001-19CA-…` (or `FC82`) in the **advertisement** or scan response? This decides whether iOS can scan with a service filter, which background scanning needs.
3. The full GATT table with properties. On a v2, are `00000100/00000101-19CA-…` present? Is the service 128-bit or `FC82`?
4. The firmware revision (`2A26`) and hardware revision (`2A27`).
5. Write `RideOn` (v1) or `RideOn 02 03` (v2) to `…0003` with Async and SyncTX subscribed, and record:
   - the SyncTX echo bytes;
   - the idle, `+` and `−` frames;
   - for a v2, whether an `FF 03 …` challenge arrives and whether `−` stops working after about 60 s.
6. Does a v1 or v2 drop the link or go silent after several minutes without a press?

## Sources

All links are pinned to the commit read on 2026-12-01.

- **BikeControl** (formerly jonasbark/swiftcontrol), `OpenBikeControl/bikecontrol` @ `e5d9317`
- **zwiftplay**, `ajchellew/zwiftplay` @ `f1c1fe4`
- **qdomyos-zwift**, `cagnulein/qdomyos-zwift` @ `5796ed9`
- **zwiftboard** (Click v2, Go), `thomaschampagne/zwiftboard` @ `ee4b1f2`
- **jat255/zwift_click_handling** (Click v1, Python) @ `7cf896d`
- **RideControl** @ `a7c1ac3`
- **Apple CommonCrypto** (open-source headers) @ `a0ac082`
- **apple/swift-crypto** (CryptoKit API in open source) @ `b0b1963`

The BikeControl blog is the BikeControl author's own write-up and is used only as corroboration. Makinolo's blog (2023-10, Zwift Play encryption) was the origin of the crypto findings that the code above implements; it is not cited directly.

[bc-const-uuids]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L8-L16
[bc-const-types]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L22-L37
[bc-const-req]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L39-L48
[bc-const-msg]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/constants.dart#L50-L62
[bc-vibrate]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L257-L266
[bc-services]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L36-L86
[bc-subscribe]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L88-L89
[bc-handshake]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L138-L146
[bc-processdata]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L180-L205
[bc-dedupe]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L207-L214
[bc-click-fw]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_click.dart#L11-L24
[bc-v2-unified]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2.dart#L19-L42
[bc-v2-fw]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2.dart#L53-L57
[bc-v2-left]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_left_side.dart#L14-L24
[bc-v2-left-hs]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_left_side.dart#L77-L86
[bc-v2-right]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_right_side.dart#L23-L34
[bc-never-locked]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_right_side.dart#L42-L58
[bc-v2-right-hs]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_right_side.dart#L82-L122
[bc-right-only-remap]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_clickv2_right_side.dart#L173-L213
[bc-clicklogic-stub]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/devices/click_logic.dart#L1-L5
[bc-ride-process]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_ride.dart#L155-L243
[bc-ride-masks]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_ride.dart#L329-L353
[bc-ride-lock]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_device.dart#L132-L136
[bc-unlock-window]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_unlock.dart#L264-L274
[bc-rouvy-reply]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_unlock.dart#L243-L262
[bc-unlock-hs]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_unlock.dart#L300-L311
[bc-vendor-capture]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/zwift_unlock.dart#L365-L382
[bc-released]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/zwift/controller_keep_alive.dart#L3-L6
[bc-opcode]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zp.pbenum.dart#L19-L55
[bc-do-enum]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zp.pbenum.dart#L103-L115
[bc-get-field]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zp.pb.dart#L2499
[bc-battery-field]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zp.pb.dart#L3122-L3124
[bc-btn-enum]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zwift.pbenum.dart#L16-L18
[bc-proto-enum-stale]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zwift.pbenum.dart#L32-L48
[bc-ride-proto]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zwift.pb.dart#L503-L505
[bc-click-proto]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/prop_public/lib/protocol/zwift.pb.dart#L563-L565
[bc-detect]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/devices/bluetooth_device.dart#L485-L517
[bc-detect-test]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/test/bluetooth_device_detection.dart#L71-L94
[bc-emu-v2]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/bluetooth/emulation/profiles/zwift_profiles.dart#L213-L256
[bc-l10n-v2]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L227-L252
[bc-l10n-keepawake]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/lib/i10n/intl_en.arb#L1297
[bc-changelog-sleep]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/CHANGELOG.md#L186
[bc-troubleshoot]: https://github.com/OpenBikeControl/bikecontrol/blob/e5d9317cbfd029a9dc3b2ddf4bbf4bd8cdff51ac/TROUBLESHOOTING.md#L9-L35
[bc-issue-68]: https://github.com/OpenBikeControl/bikecontrol/issues/68
[bc-issue-127]: https://github.com/OpenBikeControl/bikecontrol/issues/127
[bc-blog]: https://bikecontrol.app/blog/zwift-click-v2-with-other-trainer-apps/

[zp-const]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/ZapConstants.kt#L5-L29
[zp-uuids]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/ZapBleUuids.kt#L12-L19
[zp-scan]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/app/src/main/java/com/che/zwiftplayhost/ble/BleControllerScanner.kt#L36-L49
[zp-click-parse]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/proto/ClickNotification.kt#L11-L37
[zp-click-test]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/test/java/com/che/zap/ZwiftClickTest.kt#L8-L16
[zp-bypass-comment]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/AbstractZapDevice.kt#L19-L21
[zp-dispatch]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/AbstractZapDevice.kt#L42-L48
[zp-decrypt-frame]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/AbstractZapDevice.kt#L59-L69
[zp-handshake-build]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/device/common/AbstractZapDevice.kt#L90-L94
[zp-split]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/ZapCrypto.kt#L25-L29
[zp-crypto-decrypt]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/ZapCrypto.kt#L43-L59
[zp-nonce]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/ZapCrypto.kt#L47
[zp-ccm]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/ZapCrypto.kt#L51-L59
[zp-hkdf-salt]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/ZapCrypto.kt#L61-L66
[zp-crypto-const]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/EncryptionUtils.kt#L20-L22
[zp-pubkey-bug]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/EncryptionUtils.kt#L24-L33
[zp-hkdf]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/EncryptionUtils.kt#L54-L63
[zp-curve]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto/LocalKeyProvider.kt#L27
[zp-net-crypto]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/Windows/ConsoleApp/Zap/Crypto/ZapCrypto.cs#L20-L60
[zp-readme-gatt]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/README.md#L26-L35
[zp-readme-dfu]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/README.md#L37-L45
[zp-readme-capture]: https://github.com/ajchellew/zwiftplay/blob/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/README.md#L55-L80
[zp-pr3-discovery]: https://github.com/ajchellew/zwiftplay/pull/3#issuecomment-1929003146
[zp-pr3-bytes]: https://github.com/ajchellew/zwiftplay/pull/3#issuecomment-1929016996
[zp-crypto-dir]: https://github.com/ajchellew/zwiftplay/tree/f1c1fe42ca84df2ef3df23d4132ecc0a4aad9e56/zaplibrary/src/main/java/com/che/zap/crypto

[qz-0x37]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/abstractZapDevice.h#L63-L102
[qz-0x23-fallback]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/abstractZapDevice.h#L237-L268
[qz-ride-mask]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/abstractZapDevice.h#L386-L406
[qz-autorepeat]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/abstractZapDevice.h#L39-L42
[qz-handshake]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/abstractZapDevice.h#L297-L306
[qz-fw-toast]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/zwiftclickremote.cpp#L36-L50
[qz-vibrate]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/zwiftclickremote.cpp#L355-L365
[qz-ios-subscribe]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/ios/ios_zwiftclickremote.mm#L109-L140
[qz-ios-write]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/ios/ios_zwiftclickremote.mm#L157-L172
[qz-detect]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/devices/bluetooth.cpp#L4047-L4085
[qz-commit-4746]: https://github.com/cagnulein/qdomyos-zwift/commit/4b5c8b758ddeb5533cb94d5ac20c63a894540323
[qz-faq]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/docs/faq/zwift.md#L9-L19
[qz-crypto]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/zapCrypto.h#L54-L104
[qz-hkdf]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/zapCrypto.h#L129-L131
[qz-pad]: https://github.com/cagnulein/qdomyos-zwift/blob/5796ed905b85ff204e846735b75d10e74e9467a5/src/zwift_play/encryptionUtils.h#L20-L24

[zb-proto-notes]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/zwift/protocol.go#L4-L18
[zb-proto-const]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/zwift/protocol.go#L27-L45
[zb-proto-buttons]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/zwift/protocol.go#L81-L103
[zb-reset]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/ble.go#L51-L64
[zb-activation]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/ble.go#L514-L519
[zb-echo]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/ble.go#L620-L628
[zb-unlock-go]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/ble/unlock.go#L22-L55
[zb-unlock-client]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/internal/unlock/client.go#L21-L27
[zb-readme-proto]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/README.md#L299-L345
[zb-agents-mirror]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/AGENTS.md#L148-L165
[zb-agents-keepalive]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/AGENTS.md#L166-L195
[zb-agents-unlock]: https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/AGENTS.md#L216-L250

[jt-gatt]: https://github.com/jat255/zwift_click_handling/blob/7cf896da3785d2971f5c7b489aeb810404d65cec/bluetoothctl_characteristics.txt
[jt-app]: https://github.com/jat255/zwift_click_handling/blob/7cf896da3785d2971f5c7b489aeb810404d65cec/app.py
[rc-const]: https://github.com/RideControlOrg/RideControl/blob/a7c1ac3cd6c637d233ac7d127b96d435f95f2f64/src/lib/zwift-click.ts#L27-L35

[cc-public-modes]: https://github.com/apple-oss-distributions/CommonCrypto/blob/a0ac082c490b65585ade764511acfdbf1d97bc5e/include/CommonCryptor.h#L650-L658
[cc-spi-ccm]: https://github.com/apple-oss-distributions/CommonCrypto/blob/a0ac082c490b65585ade764511acfdbf1d97bc5e/include/Private/CommonCryptorSPI.h#L73-L75
[sc-raw]: https://github.com/apple/swift-crypto/blob/b0b1963823fe828065ef49c09c8c9489f43cf7be/Sources/Crypto/Keys/EC/BoringSSL/NISTCurvesKeys_boring.swift#L426-L486
[sc-hkdf]: https://github.com/apple/swift-crypto/blob/b0b1963823fe828065ef49c09c8c9489f43cf7be/Sources/Crypto/Key%20Derivation/HKDF.swift#L79-L90

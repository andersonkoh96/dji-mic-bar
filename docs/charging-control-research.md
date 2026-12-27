# Charging control research — DJI Mic Mini 2S

Updated 2026-12-27. This is an investigation record, not a working charging-control implementation.

## Hardware and observations

- RX: USB VID/PID `2ca3:4015`, vendor bulk interface 4, firmware 30.01.06.01; also the Mac's USB audio input.
- TX: Mini 2S, firmware 30.00.03.00, linked wirelessly to RX; magnetic charging cable normally powered separately.
- Actual device dumps showed RX and TX both reporting `charging: true` when connected to power. Removing TX power changed TX to false while RX remained true and the wireless link remained connected.
- Battery level is a seven-step gauge, raw 1 = fullest and 7 = lowest. It is not an exact percentage. The charging flag is reported by the device; it is not proof of instantaneous charging current or overcharge.

## Native protocol audit

| Path | Receiver battery / charging | Transmitter battery / charging | Published charger write |
| --- | --- | --- | --- |
| USB (dji-mic-mo) | Status type 0x03, record +10, bits 5–7 / mask 0x10 | Status type 0x03, record +7, bits 2–4 / mask 0x02 | None found |
| Direct BLE (dji-mic-mo, Mini 2S) | Not covered by TX BLE implementation | Status type 0x02, offset 10, bits 2–4 / mask 0x02 | None found |
| Lavboard | Independently parses RX status | Independently parses TX status | None found |

The USB and BLE rule tables contain read-only entries for `batteryLevel` and `charging`. Their validation functions require five or more rule elements for a write, including an actual command and value encoding. The four USB fields and two BLE fields have three or four elements. In this fork, `Sources/Protocol.swift` parses those status bits; its `SettingChange` does not include a charger switch.

Offline verification: ran the upstream Python validation functions extracted via AST (no USB/BLE imports or device writes), reconstructing the tuple arity and model discriminator from the upstream rule definitions for Mini 2S. All six battery/charging write checks returned false; three known writable controls (USB stereo, USB TX recording, BLE TX recording) returned true. Nine checks passed. This proves the published implementations do not expose these writes; it does **not** prove that the device firmware has no undocumented charger command.

The open-source browser tool referred to in the original README is dji-mic-mo, not a DJI-published web configuration utility. Its USB web implementation has the same read-only rule entries. DJI's official Mini 2S guide documents independent cable charging and Mimo configuration; no charge ceiling or pause/resume setting was found in the guide. The original Mini/Mini 2 protocol documentation is useful corroboration but targets PID 0x4011, not the tested 0x4015.

## Implementation paths

**Native**: preferred for both devices. Requires evidence of a charger-inhibit/resume command for the exact model and firmware. A valid command needs a confirmed target, payload and response, then real device verification with the charge cable left attached and USB audio still functional. A general ACK is not sufficient. Do not use unknown parameter IDs, firmware changes, audio-mode changes, auto-off or low-power recording as substitutes for charger control.

**TX external charging switch**: feasible with a dedicated independently controllable USB power outlet or certified smart plug powering only the TX's existing adapter. The RX keeps its USB audio and continues reporting TX telemetry while TX is powered and linked. A local switch API (e.g. Shelly Gen2+ Switch.Set and Switch.GetStatus) offers an explicit idempotent on/off operation with state readback. Actual hardware is not yet identified or tested. No external relay should be operated until it is explicitly configured for the intended charger.

Expected behavior for an optional external-power backend:
- Auto: charge at or below the configured low step, stop at or above the high step (UI convention 1 lowest, 7 highest). Require distinct ordered thresholds, fresh matching telemetry, and a confirmed relay state; avoid chattering and repeated writes.
- Stop charging now: switch only the selected TX's charging supply off. A powered, undocked TX then runs normally on battery; this is not accelerated discharge.
- Continue charging: restore power to this TX only, with an explicit return-to-auto action.
- No writes for stale or disconnected telemetry. Report pending, unavailable, and verification failures honestly; a relay being on does not guarantee the battery is charging. A powered-off TX may stop reporting, so fully automatic recharge while disconnected is not established.
- Maintain existing notification-only behavior for unconfigured devices.

**RX external USB power switching**: not equivalent to native charger inhibit. The RX uses the same USB connection for audio and vendor telemetry. Switching off a hub port can disconnect both interfaces and may not even cut VBUS on some hubs. Do not automatically switch the receiver's port off in the existing setup. Keeping audio working while stopping RX charging remains unresolved; alternative audio hardware and a separately verified telemetry path would be a different setup.

## Status

Independent low/high battery reminders are implemented. Native control of either charger remains unverified, so no native Stop/Continue buttons or guessed write commands are added. The next hardware-dependent step for TX is identifying and testing an existing controllable charging outlet; the next native research step would be identifying an independently evidenced charger-control request in official app communication or firmware. This investigation ran in a remote workspace, not on the Mac with connected microphones.

## Sources

- [DJI official Mini 2S beginner guide](https://support.dji.com/help/content?customId=01700043679&spaceId=17)
- [dji-mic-mo USB Python rules](https://github.com/usokawa/dji-mic-mo/blob/main/dji-mic-mo.py) (audited blob `deb9980bd5fb534030621a78dc56d4f7832fe74f`)
- [dji-mic-mo BLE Python rules](https://github.com/usokawa/dji-mic-mo/blob/main/dji-mic-mo-ble.py) (audited blob `7ebb0d5e0798b1f05027bf6af42827cf18ce4e8d`)
- [dji-mic-mo USB browser rules](https://github.com/usokawa/dji-mic-mo/blob/main/dji-mic-mo.html) (audited blob `1f88b152053cd6b561e57111788e93459365b9b0`)
- [Lavboard Mini 2S protocol](https://github.com/kroqdotdev/lavboard/tree/main/Packages/DJIMicMini2S)
- [DJI-Mic-Control protocol](https://github.com/ShadowBitBasher/DJI-Mic-Control/blob/main/PROTOCOL.md)
- [uhubctl hub power limitations](https://github.com/mvp/uhubctl#how-do-i-check-if-my-usb-hub-is-supported-by-uhubctl)
- [Shelly Switch API](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Switch/)

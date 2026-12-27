# Native charging control: Mimo SDK and hardware audit

2026-12-27. Scope: native software control for Mini 2S TX and RX only. No external switches. Existing audio and battery alerts must remain intact.

## New hardware evidence

A [52audio teardown](https://www.52audio.net/archives/1796373088603.html) identifies the Southchip SC89620S charge IC in both the TX and RX, plus Actions ATS3231-series audio SoCs. Southchip's [SC89620 family product page](https://www.southchip.com/en/product/SC89620) describes I2C programmability, NVDC power-path management, charge termination and automatic recharge. The system and battery charging loads can be managed separately at the IC level. This is evidence that native charger inhibition is physically plausible, not proof that DJI wired the applicable control interface to its SoC or exposed it over DUML. No hardware modification or register writes were performed.

## Official Mimo Android app audit

Obtained the official Android v2.13.4 download from the [DJI download center](https://www.dji.com/downloads/djiapp/dji-mimo). The page linked the store release build 10007261; the package is 800,266,847 bytes. Downloaded the ZIP central directory and six selected entries via HTTP byte ranges. All six entries passed ZIP CRC-32 and expected size verification. Inspected five ARM64 native libraries and classes.dex without installing or running Mimo or bypassing protections.

Primary library: `lib/arm64-v8a/libdjisdk_jni.so` (45,338,896 bytes), SHA-256 `7c9f90e01822c43e8043cb2096d351e3f0cf5561601278babbd0bf8e96347ab9`.

Other entries:
- libdjibase.so: 22,922,920 bytes
- libDJIUpgradeCore.so: 8,605,888 bytes
- libapp.so: 10,290,096 bytes
- libdjidsdk.so: 1,220,904 bytes
- classes.dex: 306,440,036 bytes

### Model-specific SDK symbols

The actual SDK contains DM203RxAudioAbs, DM203TXAudioAbs, DM203RxBleAbs and DM203TXBLEAbs, including CreateCharacteristics methods. Battery information is represented by status-push functions, including KeyRXBatteryIsChargingPush, KeyRXBatteryIsBeingChargedPush, KeyTXBatteryIsBeingChargedPush, KeyTXBatteryIsBeingChargedV3Push, KeyRXChargeRemainingPush and KeyTXChargeRemainingV3Push. The primary SDK library contains neither an obvious microphone-specific charger setter nor a charger ceiling symbol in the inspected strings.

The DEX contains mic battery status classes, alongside generic setCharging and battery-protection strings. These are not evidence of a mic charger setter: generic Android battery controllers and DJI flight-controller battery protection also appear in this app. A setter name alone does not identify a DUML request or model association.

### New protocol lead: capability query

The SDK's C++ template symbol for the wireless mic capability GET has unsigned-byte arguments (1, 91, 18), i.e. command set **0x5B**, command id **0x12**. The corresponding wireless mic param SET symbol has (1, 91, 1), agreeing with the already implemented 0x5B/0x01 setter. ParseAllCapabilities and parsers for gain assist, record-file type, channel mode, denoise, EQ, LED, monitoring channel and environment mode exist.

This gives a new query to investigate. It is **not yet implemented or sent**: the request payload, any target addressing, supported firmware and capability record definitions still need independent verification. It is not a charger setter and may only advertise audio parameters. Do not infer parameter IDs from status offsets or send empty, arbitrary or enumerated payloads.

### Firmware availability

The [official Mini 2S downloads page](https://www.dji.com/downloads/products/mic-mini-2s) lists manuals, compatibility files and release notes. No downloadable TX/RX firmware binary for the relevant V30 firmware was found there or in the app ZIP entry list. DJI's [firmware-update guide](https://support.dji.com/help/content?customId=01700006836&lang=en&paperDocType=ARTICLE&re=US&spaceId=17) directs Mini 2S users to Mimo. The official app package is not the firmware. The exact firmware binaries have not yet been inspected.

## Reproducibility

Run the new offline utility with a locally downloaded official APK:

```sh
python3 tools/audit-mimo.py /path/to/DJI-Mimo.apk
```

It also accepts a directory with the extracted entries and emits a JSON report of SHA-256, entry sizes, targeted evidence markers and audio command symbols. No third-party packages, network calls or hardware access. Verified against all six real APK entries; ZIP-input mode was also verified against the same SDK library in a local test archive. The APK and extracted proprietary binaries are not committed.

## Next native investigation

1. Obtain protocol evidence for the capability GET payload from an authorized Mimo session/capture or inspect an official update package for exact firmware V30.
2. Identify any native charger-inhibit/resume handler with explicit model and device addressing. Do not use charger-related commands for unrelated DJI products.
3. Only after verification, add independent TX/RX charger control to the app and confirm behavior on a real device with cables attached, audio unchanged, stock battery safety protections intact, and a reversible resume path.

Current status: hardware supports a plausible mechanism; host-to-firmware control remains unverified. No app behavior, UI, charging policy or firmware changed.

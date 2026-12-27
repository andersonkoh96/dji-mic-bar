#!/usr/bin/env python3
"""Offline evidence scan for native DJI Mic charging research.

Read an official DJI Mimo APK (or a directory of extracted entries).
Never opens a USB/BLE connection, executes app code, or writes to a device.
A missing string is not proof of an absent firmware feature.
"""
import argparse
import hashlib
import json
import re
import sys
import zipfile
from pathlib import Path

FILES = (
    "lib/arm64-v8a/libdjisdk_jni.so",
    "lib/arm64-v8a/libdjibase.so",
    "lib/arm64-v8a/libDJIUpgradeCore.so",
    "lib/arm64-v8a/libapp.so",
    "lib/arm64-v8a/libdjidsdk.so",
    "classes.dex",
)
MARKERS = (
    "DM203RxAudioAbs", "DM203TXAudioAbs", "DM203RxBleAbs", "DM203TXBLEAbs",
    "KeyRXBatteryIsBeingChargedPush", "KeyRXBatteryIsChargingPush",
    "KeyTXBatteryIsBeingChargedPush", "KeyTXBatteryIsBeingChargedV3Push",
    "KeyRXChargeRemainingPush", "KeyTXChargeRemainingV3Push",
    "ParseAllCapabilities", "ParseGainAssistCapabilities", "ParseRecFileTypeCapabilities",
    "DJIWlMicRXBatteryPowerInfo", "DJIWlMicTXBatteryIsChargingInfo",
    "DJIWlMicRXBatteryIsCharginglInfo", "setCharging",
    "chargingControl", "chargeEnable", "chargeDisable", "chargeLimit",
    "chargingLimit", "chargingProtection", "chargeInhibit", "stopCharging",
    "resumeCharging", "pauseCharging", "batteryProtect",
)
# Itanium C++ template encoding: Lh<num>E is an unsigned-char literal.
# This extracts only the documented-by-symbol numeric IDs, not payload bytes.
COMMAND = re.compile(
    rb"dji_cmd_base_reqILh(\d+)ELh(\d+)ELh(\d+)E\d+"
    rb"(dji_audio_product_[A-Za-z0-9_]+?_req)\d+dji_audio_product_"
)


def scan(stream):
    digest = hashlib.sha256()
    size = 0
    hits = set()
    commands = set()
    tail = b""
    needles = [(s, s.lower().encode()) for s in MARKERS]
    while True:
        chunk = stream.read(4 * 1024 * 1024)
        if not chunk:
            break
        digest.update(chunk)
        size += len(chunk)
        block = tail + chunk
        lower = block.lower()
        hits.update(s for s, needle in needles if s not in hits and needle in lower)
        for m in COMMAND.finditer(block):
            command_type, command_set, command_id = map(int, m.groups()[:3])
            if max(command_type, command_set, command_id) <= 255:
                commands.add((command_type, command_set, command_id, m[4].decode()))
        tail = block[-4096:]
    return {
        "sha256": digest.hexdigest(),
        "bytes": size,
        "markers": sorted(hits),
        "audio_command_symbols": [
            {"type": f"0x{t:02x}", "set": f"0x{s:02x}", "id": f"0x{i:02x}", "symbol": n}
            for t, s, i, n in sorted(commands)
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="Mimo APK or directory of extracted files")
    args = parser.parse_args()
    report = {}
    if args.input.is_dir():
        for name in FILES:
            path = args.input / name
            if not path.is_file():
                path = args.input / Path(name).name
            if path.is_file():
                with path.open("rb") as stream:
                    report[name] = scan(stream)
    else:
        with zipfile.ZipFile(args.input) as apk:
            for name in FILES:
                if name in apk.namelist():
                    with apk.open(name) as stream:
                        report[name] = scan(stream)
    if not report:
        parser.error("no expected SDK/app entries found")
    print(json.dumps({
        "warning": "Static marker evidence only; neither absence nor a matching name proves a writable charger command. Payload and model support must be verified independently.",
        "files": report,
    }, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())

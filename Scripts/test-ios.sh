#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Scripts/check-typography.py
xcodebuild -version
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" not in runtime:
        continue
    version = tuple(map(int, runtime.split(".iOS-")[1].split("-")))
    for device in devices:
        if version >= (18,) and device["name"].startswith("iPhone"):
            phones.append((version, device["name"], device["udid"]))
if not phones:
    sys.exit("Install an iOS 18 or newer iPhone simulator in Xcode.")
version, name, udid = max(phones)
print(name, "iOS", ".".join(map(str, version)), file=sys.stderr)
print(udid)
')
xcodebuild test -project Puro.xcodeproj -scheme Puro -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO "$@"

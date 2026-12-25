#!/bin/bash
# Pictures from a simulated iPhone. They show drawing only: no real camera, tracking or hands.
set -euo pipefail
cd "$(dirname "$0")/.."
id="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ds=json.load(sys.stdin)["devices"]; p=[d for k,v in ds.items() if "iOS" in k for d in v if "iPhone" in d["name"]]; print(next((d for d in p if "17 Pro Max" in d["name"]),next((d for d in p if "Pro Max" in d["name"]),p[0]))["udid"])')"
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO \
    ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES SYMROOT="$PWD/build/sim" OBJROOT="$PWD/build/simobj" -quiet build
xcrun simctl boot "$id" || true
xcrun simctl bootstatus "$id" -b
xcrun simctl install "$id" build/sim/Debug-iphonesimulator/CozzyAR.app
data="$(xcrun simctl get_app_container "$id" app.cozzyar.personal data)"
mkdir -p "$data/Documents"; cp Tests/room.jpg "$data/Documents/"
shot() {
    name=$1; wait=$2; shift 2
    for n in 1 2 3; do xcrun simctl launch --terminate-running-process "$id" app.cozzyar.personal "$@" && break; sleep 8; done
    sleep "$wait"
    xcrun simctl io "$id" screenshot "build/$name.png"
}
shot grid 14 --grid
shot offsets 8 --offsets
python3 -m pip install --quiet --break-system-packages pillow
python3 ../Tests/check_eyes.py build | tee build/eyes.txt
shot home 12
shot apps 9 --demo
cp "$data/Library/Application Support/last-test.txt" build/report.txt || true
shot web 14 --demo --web
shot youtube 24 --demo --youtube
shot windows 16 --demo --windows
shot keys 14 --demo --keys
shot games 12 --demo --games
shot cinema 14 --demo --cinema

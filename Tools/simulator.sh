#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
udid="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ds=json.load(sys.stdin)["devices"]; phones=[d for k,v in ds.items() if "iOS" in k for d in v if "iPhone" in d["name"]]; print(next((d for d in phones if "Pro Max" in d["name"]),phones[0])["udid"])')"
xcrun simctl boot "$udid" || true
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES SYMROOT="$PWD/build/sim" OBJROOT="$PWD/build/simobj" -quiet build
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" build/sim/Debug-iphonesimulator/CozzyAR.app
xcrun simctl launch "$udid" app.cozzyar.personal
sleep 12
xcrun simctl io "$udid" screenshot build/home.png
xcrun simctl launch --terminate-running-process "$udid" app.cozzyar.personal --preview
sleep 15
xcrun simctl io "$udid" screenshot build/headset.png
container="$(xcrun simctl get_app_container "$udid" app.cozzyar.personal data)"
cat "$container"/Documents/render-state || true
cp "$container"/Documents/raw.png build/raw.png
grep -q rendered "$container"/Documents/render-state
grep -q verified "$container"/Documents/render-state
cp Tests/stereo.* "$container"/Documents/
for mode in apps movie grid offsets keys solids play photo ink theater skeleton night webtest; do
    xcrun simctl launch --terminate-running-process "$udid" app.cozzyar.personal --preview "--$mode"
    if [[ "$mode" == webtest ]]; then sleep 14; else sleep 9; fi
    xcrun simctl io "$udid" screenshot "build/$mode.png"
    if [[ "$mode" == webtest ]]; then cat "$container"/Documents/web-check; echo; grep -q "PASS interactive web" "$container"/Documents/web-check; fi
    if [[ "$mode" == apps ]]; then cat "$container"/Documents/workspace-result; fi
done
xcrun simctl launch --terminate-running-process "$udid" app.cozzyar.personal --hands-panel
sleep 9
xcrun simctl io "$udid" screenshot build/hands.png
xcrun simctl launch --terminate-running-process "$udid" app.cozzyar.personal --paired
sleep 12
xcrun simctl io "$udid" screenshot build/paired.png
xcrun simctl launch --terminate-running-process "$udid" app.cozzyar.personal --preview --site-probe
sleep 16
for site in m.youtube.com www.crunchyroll.com; do
    echo "Site probe (ready, text, links, YouTube root)"
    cat "$container/Documents/$site" || echo "Unavailable"
    echo
done

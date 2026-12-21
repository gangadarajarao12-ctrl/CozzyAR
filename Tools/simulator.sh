#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
udid="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ds=json.load(sys.stdin)["devices"]; phones=[d for k,v in ds.items() if "iOS" in k for d in v if "iPhone" in d["name"]]; print(next((d for d in phones if "Pro Max" in d["name"]),phones[0])["udid"])')"
xcrun simctl boot "$udid" || true
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES SYMROOT="$PWD/build/sim" OBJROOT="$PWD/build/simobj" -quiet build
xcrun otool -L build/sim/Debug-iphonesimulator/CozzyAR.app/CozzyAR > build/sim-dependencies.txt
if grep -Fq '/usr/lib/swift/libswiftWebKit.dylib' build/sim-dependencies.txt; then
    echo "Unexpected simulator WebKit overlay dependency"
    exit 1
fi
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" build/sim/Debug-iphonesimulator/CozzyAR.app
diagnose() {
    xcrun simctl spawn "$udid" log show --last 50s --style compact --predicate 'process == "CozzyAR" OR eventMessage CONTAINS "app.cozzyar.personal"' 2>/dev/null | tail -25 | cut -c1-320 || true
    find "$HOME/Library/Logs/DiagnosticReports" -name 'CozzyAR*.ips' -exec grep -m3 -E '"(termination|exception|asi)" *:' {} \; 2>/dev/null | cut -c1-420 || true
}
trap 'diagnose' ERR
launch() {
    echo "Starting Cozzy AR $*"
    for attempt in 1 2 3; do
        if xcrun simctl launch --terminate-running-process "$udid" app.cozzyar.personal "$@"; then return 0; fi
        echo "Launch attempt $attempt failed"
        diagnose
        sleep 8
    done
    return 1
}
sleep 5
launch
sleep 12
xcrun simctl io "$udid" screenshot build/home.png
launch --preview
sleep 15
xcrun simctl io "$udid" screenshot build/headset.png
container="$(xcrun simctl get_app_container "$udid" app.cozzyar.personal data)"
cat "$container"/Documents/render-state || true
cp "$container"/Documents/raw.png build/raw.png
grep -q rendered "$container"/Documents/render-state
grep -q verified "$container"/Documents/render-state
cp Tests/stereo.* "$container"/Documents/
for mode in apps movie grid offsets keys solids play photo ink theater skeleton night webtest; do
    launch --preview "--$mode"
    if [[ "$mode" == webtest ]]; then sleep 14; else sleep 9; fi
    xcrun simctl io "$udid" screenshot "build/$mode.png"
    if [[ "$mode" == webtest ]]; then
        for wait in {1..12}; do
            if grep -q "Local media" "$container/Documents/web-check" 2>/dev/null; then break; fi
            sleep 1
        done
        cat "$container"/Documents/web-check
        echo
        grep -q "PASS interactive web.*scroll true.*Playing / Paused" "$container"/Documents/web-check
        xcrun simctl io "$udid" screenshot build/webtest.png
    fi
    if [[ "$mode" == apps ]]; then cat "$container"/Documents/workspace-result; fi
done
launch --hands-panel
sleep 9
xcrun simctl io "$udid" screenshot build/hands.png
launch --paired
sleep 12
xcrun simctl io "$udid" screenshot build/paired.png
launch --preview --site-probe
sleep 16
for site in m.youtube.com www.crunchyroll.com; do
    echo "Site probe (ready, text, links, YouTube root)"
    cat "$container/Documents/$site" || echo "Unavailable"
    echo
done

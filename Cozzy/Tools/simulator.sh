#!/bin/bash
# Pictures from a simulated iPhone. They show drawing only: no real camera, tracking or hands.
set -euo pipefail
cd "$(dirname "$0")/.."
timed() {
    local secs="$1"; shift
    python3 -c 'import subprocess,sys
try: sys.exit(subprocess.run(sys.argv[2:],timeout=int(sys.argv[1])).returncode)
except subprocess.TimeoutExpired: print("TIMEOUT after",sys.argv[1],"s:",sys.argv[2:],file=sys.stderr); sys.exit(124)' "$secs" "$@"
}
reset_sim() {
    echo "[$(date -u +%H:%M:%S)] Resetting CoreSimulatorService..." >&2
    killall -9 Simulator com.apple.CoreSimulator.CoreSimulatorService 2>/dev/null || true
    sleep 2
}
echo "[$(date -u +%H:%M:%S)] Resolving simulator device..."
id=""
for n in 1 2; do
    if id="$(python3 -c 'import json,subprocess; out=subprocess.check_output(["xcrun","simctl","list","devices","available","-j"],timeout=45); ds=json.loads(out)["devices"]; p=[d for k,v in ds.items() if "iOS" in k for d in v if "iPhone" in d["name"]]; print(next((d for d in p if "17 Pro Max" in d["name"]),next((d for d in p if "Pro Max" in d["name"]),p[0]))["udid"])')"; then
        break
    fi
    reset_sim
done
[ -n "$id" ] || { echo "ERROR: failed to resolve simulator UDID" >&2; exit 1; }
echo "[$(date -u +%H:%M:%S)] Building CozzyAR for iphonesimulator..."
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO \
    ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES SYMROOT="$PWD/build/sim" OBJROOT="$PWD/build/simobj" -quiet build
echo "[$(date -u +%H:%M:%S)] Booting simulator $id..."
rc=0; timed 60 xcrun simctl boot "$id" || rc=$?
if [ "$rc" -eq 124 ]; then
    reset_sim
    timed 60 xcrun simctl boot "$id" || true
fi
echo "[$(date -u +%H:%M:%S)] Waiting for bootstatus..."
if ! timed 240 xcrun simctl bootstatus "$id" -b; then
    reset_sim
    timed 60 xcrun simctl boot "$id" || true
    timed 180 xcrun simctl bootstatus "$id" -b
fi
echo "[$(date -u +%H:%M:%S)] Installing CozzyAR.app..."
timed 90 xcrun simctl install "$id" build/sim/Debug-iphonesimulator/CozzyAR.app
data="$(xcrun simctl get_app_container "$id" app.cozzyar.personal data)"
mkdir -p "$data/Documents"; cp Tests/room.jpg "$data/Documents/"
dump_diag() {
    for dir in "$HOME/Library/Logs/DiagnosticReports" "/Library/Logs/DiagnosticReports"; do
        [ -d "$dir" ] && find "$dir" -maxdepth 2 -name '*CozzyAR*' -mmin -30 -exec head -n 120 {} +
    done > build/sim-crash.txt 2>/dev/null || true
    [ -s build/sim-crash.txt ] || rm -f build/sim-crash.txt
}
trap dump_diag EXIT
shot() {
    name=$1; wait=$2; shift 2
    out="" launched=0
    for n in 1 2 3; do
        if out="$(xcrun simctl launch --terminate-running-process "$id" app.cozzyar.personal "$@" 2>&1)"; then
            echo "$out"
            launched=1
            break
        fi
        echo "Launch retry $n ($name): $out" >&2
        sleep 8
    done
    [ "$launched" -eq 1 ] || return 1
    pid="$(printf '%s\n' "$out" | awk '/app\.cozzyar\.personal:/ {print $NF; exit}')"
    sleep "$wait"
    if [ -n "$pid" ] && ! ps -p "$pid" >/dev/null 2>&1; then
        echo "ERROR: app.cozzyar.personal ($name, pid $pid) exited before screenshot" >&2
        dump_diag
        return 1
    fi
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

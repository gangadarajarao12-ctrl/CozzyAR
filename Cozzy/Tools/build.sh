#!/bin/bash
# Tests the logic, fetches pinned Google MediaPipe 3D artifacts, then packages an unsigned iPhone app.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/Payload build/vendor/frameworks

fetch_pinned() {
    local url="$1" out="$2" expected="$3"
    if [ ! -f "$out" ]; then
        echo "Downloading $(basename "$out")..."
        curl -sSL --retry 3 --retry-delay 2 -o "$out" "$url"
    fi
    local actual
    actual="$(shasum -a 256 "$out" | awk '{print $1}')"
    if [ "$actual" != "$expected" ]; then
        echo "SHA-256 mismatch for $out: got $actual, expected $expected" >&2
        exit 1
    fi
}

fetch_pinned \
    "https://dl.google.com/cpdc/20261005-190020/MediaPipeTasksCommon-1.1.0.xcframework.zip" \
    "build/vendor/MediaPipeTasksCommon.zip" \
    "d2194b929b91f0c866b2f8d65003e08c474f6c85e8ca7293511e9ff4a780aa68"
fetch_pinned \
    "https://dl.google.com/cpdc/20261005-190020/MediaPipeTaskGraphs-1.1.0.xcframework.zip" \
    "build/vendor/MediaPipeTaskGraphs.zip" \
    "6e59def0a86dcf8b357d6dc4220c8f45a3704449e7c7734677f2db50671c7def"
fetch_pinned \
    "https://dl.google.com/cpdc/20261005-190020/MediaPipeTasksVision-1.1.0.xcframework.zip" \
    "build/vendor/MediaPipeTasksVision.zip" \
    "d66d9929a28febdd52aba49b3336e1550e4526ab0b772c49321db05af5c7614e"
fetch_pinned \
    "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task" \
    "build/vendor/hand_landmarker.task" \
    "fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1"

rm -rf build/vendor/unzipped build/vendor/frameworks/* build/vendor/libs/*
mkdir -p build/vendor/unzipped build/vendor/frameworks build/vendor/libs
for name in MediaPipeTasksCommon MediaPipeTasksVision; do
    unzip -q "build/vendor/${name}.zip" -d "build/vendor/unzipped"
    cp -R "build/vendor/unzipped/${name}.xcframework/ios-arm64/${name}.framework" "build/vendor/frameworks/"
    bin="build/vendor/frameworks/${name}.framework/${name}"
    kind="$(file "$bin")"
    echo "Framework $name: $kind"
    if echo "$kind" | grep -q "dynamically linked"; then
        echo "ERROR: $name is dynamically linked and would require embedding!" >&2
        exit 1
    fi
done
unzip -q "build/vendor/MediaPipeTaskGraphs.zip" -d "build/vendor/unzipped"
cp "build/vendor/unzipped/MediaPipeTaskGraphs_library.xcframework/ios-arm64/MediaPipeTaskGraphs_library.a" "build/vendor/libs/libMediaPipeTaskGraphs_library.a"
echo "Archive MediaPipeTaskGraphs: $(file build/vendor/libs/libMediaPipeTaskGraphs_library.a)"
rm -rf build/vendor/unzipped

python3 Tools/project.py "${1:-100}" --mediapipe
node Tests/web.mjs
swiftc -swift-version 5 App/Optics.swift App/Core.swift App/Gestures.swift Tests/main.swift -o build/logic
build/logic
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -configuration Release -sdk iphoneos \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO SYMROOT="$PWD/build/products" OBJROOT="$PWD/build/obj" -quiet build
ditto build/products/Release-iphoneos/CozzyAR.app build/Payload/CozzyAR.app
test -x build/Payload/CozzyAR.app/CozzyAR
test -f build/Payload/CozzyAR.app/default.metallib
test -f build/Payload/CozzyAR.app/hand_landmarker.task
/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' build/Payload/CozzyAR.app/Info.plist | grep -qx app.cozzyar.personal
(cd build && ditto -c -k --keepParent Payload CozzyAR.ipa && unzip -tq CozzyAR.ipa && shasum -a 256 CozzyAR.ipa > SHA256.txt)
ls -lh build/CozzyAR.ipa

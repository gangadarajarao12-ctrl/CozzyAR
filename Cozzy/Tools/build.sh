#!/bin/bash
# Tests the logic and web helper, then packages an unsigned iPhone app.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/Payload

python3 Tools/project.py "${1:-100}"
node Tests/web.mjs
swiftc -swift-version 5 App/Optics.swift App/Core.swift App/Gamepad.swift App/World.swift Tests/main.swift -o build/logic
build/logic
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -configuration Release -sdk iphoneos \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO SYMROOT="$PWD/build/products" OBJROOT="$PWD/build/obj" -quiet build
ditto build/products/Release-iphoneos/CozzyAR.app build/Payload/CozzyAR.app
test -x build/Payload/CozzyAR.app/CozzyAR
test -f build/Payload/CozzyAR.app/default.metallib
/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' build/Payload/CozzyAR.app/Info.plist | grep -qx app.cozzyar.personal
(cd build && ditto -c -k --keepParent Payload CozzyAR.ipa && unzip -tq CozzyAR.ipa && shasum -a 256 CozzyAR.ipa > SHA256.txt)
ls -lh build/CozzyAR.ipa

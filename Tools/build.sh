#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -profile-generate -profile-coverage-mapping App/OrbitLogic.swift App/Spatial.swift App/Motion.swift Tests/main.swift -o build/test-logic
LLVM_PROFILE_FILE="$PWD/build/logic.profraw" build/test-logic
xcrun llvm-profdata merge -sparse build/logic.profraw -o build/logic.profdata
xcrun llvm-cov report build/test-logic -instr-profile=build/logic.profdata -ignore-filename-regex='Tests/main.swift'
if xcrun -sdk iphoneos metal --version >/dev/null 2>&1; then
    cp App/Scene.metal.txt build/Scene.metal
    xcrun -sdk iphoneos metal -c build/Scene.metal -o build/Scene.air
    echo "PASS Metal shader compilation"
fi
xcodebuild -project CozzyAR.xcodeproj -target CozzyAR -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO SYMROOT="$PWD/build/products" OBJROOT="$PWD/build/obj" -quiet build
mkdir -p build/Payload
ditto build/products/Release-iphoneos/CozzyAR.app build/Payload/CozzyAR.app
test -x build/Payload/CozzyAR.app/CozzyAR
test -f build/Payload/CozzyAR.app/Scene.metal.txt
test -f build/Payload/CozzyAR.app/Orbit.png
xcrun otool -L build/Payload/CozzyAR.app/CozzyAR > build/dependencies.txt
if grep -Fq '/usr/lib/swift/libswiftWebKit.dylib' build/dependencies.txt; then
    echo "Unexpected WebKit overlay dependency. Check the deployment runtime."
    exit 1
fi
echo "PASS no Swift WebKit overlay dependency"
cd build
/usr/bin/ditto -c -k --keepParent Payload CozzyAR.ipa
unzip -t CozzyAR.ipa
shasum -a 256 CozzyAR.ipa > SHA256.txt

#!/usr/bin/env bash
# Microsoft's historical download.onnxruntime.ai pod host is currently broken.
# Build the pinned Swift wrapper against Microsoft's same-version official
# NuGet iOS XCFramework instead. No unofficial binary or TLS bypass.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SWIFT_REV=e26051d312031b0c1238f6114ab4ce899c31a148
ORT_VERSION=1.24.2
ORT_SHA=782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3
ORT_SHA512='drZ8ja/CPE8grQljcFfCAh9KhzcBgmzsnidKBKIBetEUM4eSdaCR+aHVmXqa6n+7dYm0nQNgKLGTthaPmdn0YA=='
IOS_SHA=a161fe8628ed3bf8d97915bd34063fe115f58a1b9b0f4f0baec78c62487ac3ee
CACHE="$ROOT/build/dependencies"
DEST="$ROOT/ThirdParty/SupertonicPackage"
mkdir -p "$CACHE"
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT
check_sha() {
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c - >/dev/null
}
NUPKG="$CACHE/microsoft.ml.onnxruntime.$ORT_VERSION.nupkg"
if [ ! -f "$NUPKG" ] || ! check_sha "$ORT_SHA" "$NUPKG"; then
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --connect-timeout 20 --max-time 300 --retry 3 \
        "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$ORT_VERSION/microsoft.ml.onnxruntime.$ORT_VERSION.nupkg" \
        -o "$TEMP/ort.nupkg"
    check_sha "$ORT_SHA" "$TEMP/ort.nupkg"
    mv "$TEMP/ort.nupkg" "$NUPKG"
fi
check_sha "$ORT_SHA" "$NUPKG"
# Same SHA512 published in the immutable NuGet registration/catalog record.
ACTUAL_SHA512=$(openssl dgst -sha512 -binary "$NUPKG" | openssl base64 -A)
[ "$ACTUAL_SHA512" = "$ORT_SHA512" ]
unzip -p "$NUPKG" .signature.p7s > "$TEMP/nuget-signature.p7s"
test -s "$TEMP/nuget-signature.p7s"
unzip -p "$NUPKG" runtimes/ios/native/onnxruntime.xcframework.zip > "$TEMP/ios.zip"
check_sha "$IOS_SHA" "$TEMP/ios.zip"

git clone --quiet --depth 1 --branch 0.6.1 https://github.com/onethreeeseven/supertonic.swift.git "$TEMP/wrapper"
[ "$(git -C "$TEMP/wrapper" rev-parse HEAD)" = "$SWIFT_REV" ]
mkdir -p "$TEMP/package/Sources" "$TEMP/package/Vendor"
cp -R "$TEMP/wrapper/Sources/CSupertonic" "$TEMP/package/Sources/"
cp -R "$TEMP/wrapper/Sources/Supertonic" "$TEMP/package/Sources/"
# The iOS build uses the official static framework, not Linux runtime binaries.
rm -rf "$TEMP/package/Sources/Supertonic/Runtime"
cp "$TEMP/wrapper/LICENSE" "$TEMP/package/"
unzip -q "$TEMP/ios.zip" -d "$TEMP/package/Vendor"

FRAMEWORK="$TEMP/package/Vendor/onnxruntime.xcframework"
for SLICE in ios-arm64 ios-arm64_x86_64-simulator; do
    BUNDLE="$FRAMEWORK/$SLICE/onnxruntime.framework"
    test -s "$BUNDLE/onnxruntime"
    # Verify the actual headers used by the Swift wrapper's C bridge match the
    # official NuGet SDK byte-for-byte, not merely the version number.
    cmp "$TEMP/package/Sources/CSupertonic/onnxruntime_c_api.h" "$BUNDLE/Headers/onnxruntime_c_api.h"
    cmp "$TEMP/package/Sources/CSupertonic/onnxruntime_ep_c_api.h" "$BUNDLE/Headers/onnxruntime_ep_c_api.h"
    # NuGet's framework includes C headers but no Swift/Clang module map. The
    # C wrapper uses its vendored identical headers. Add only the module map;
    # the verified static archive is left byte-identical.
    mkdir -p "$BUNDLE/Modules"
    if [ ! -f "$BUNDLE/Modules/module.modulemap" ]; then
        cat > "$BUNDLE/Modules/module.modulemap" <<'MODULEMAP'
framework module onnxruntime {
    header "onnxruntime_c_api.h"
    export *
}
MODULEMAP
    fi
done
python3 - "$FRAMEWORK" <<'PY'
import pathlib, plistlib, sys
root = pathlib.Path(sys.argv[1])
info = plistlib.loads((root / "Info.plist").read_bytes())
slices = {x["LibraryIdentifier"]: x for x in info["AvailableLibraries"]}
assert slices["ios-arm64"]["SupportedArchitectures"] == ["arm64"]
assert slices["ios-arm64"]["SupportedPlatform"] == "ios"
assert set(slices["ios-arm64_x86_64-simulator"]["SupportedArchitectures"]) == {"arm64", "x86_64"}
assert slices["ios-arm64_x86_64-simulator"]["SupportedPlatformVariant"] == "simulator"
for name in ("ios-arm64", "ios-arm64_x86_64-simulator"):
    bundle = root / name / "onnxruntime.framework"
    assert plistlib.loads((bundle / "Info.plist").read_bytes())["CFBundleShortVersionString"] == "1.24.2"
print("Verified Microsoft ONNX Runtime 1.24.2 device/simulator slices")
PY

# This generated manifest mirrors the pinned upstream iOS target graph, changing
# only the native binary source from the unavailable pod URL to the checked
# same-version Microsoft XCFramework. No app source code is patched.
cat > "$TEMP/package/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Supertonic",
    platforms: [.iOS(.v16)],
    products: [.library(name: "Supertonic", targets: ["Supertonic"])],
    targets: [
        .binaryTarget(name: "onnxruntime", path: "Vendor/onnxruntime.xcframework"),
        .target(
            name: "CSupertonic",
            dependencies: ["onnxruntime"],
            linkerSettings: [.linkedLibrary("c++"), .linkedFramework("CoreML")]
        ),
        .target(name: "Supertonic", dependencies: ["CSupertonic"])
    ]
)
PACKAGE
rm -rf "$DEST"
mv "$TEMP/package" "$DEST"
echo "Prepared verified local Supertonic package (no model weights bundled)"

#!/bin/bash
# Test CommandKit beyond the macOS `swift test`, one leg at a time.
#
#   Scripts/test-examples.sh coverage   macOS tests with a per-file line and region coverage report
#   Scripts/test-examples.sh iOS        the tests on an iOS simulator
#   Scripts/test-examples.sh tvOS       the tests on a tvOS simulator
#   Scripts/test-examples.sh watchOS    the tests on a watchOS simulator
#
# The shared swissarmyhammer Swift CI runs this script once for each leg named
# in its `examples` input, so CI and a person at a desk run the same command.
#
# Simulators run the OS version the package declares as its minimum. Each leg
# uses its own simulator, named "CommandKit <platform>", made on first use and
# left alone by everything else.
set -euo pipefail
cd "$(dirname "$0")/.."

leg="${1:?usage: $0 coverage|iOS|tvOS|watchOS}"

coverage() {
    swift test --enable-code-coverage
    local codecov binaries
    codecov="$(dirname "$(swift test --show-codecov-path)")"
    binaries=("$(swift build --show-bin-path)"/*.xctest/Contents/MacOS/*)
    xcrun llvm-cov report "${binaries[0]}" -instr-profile "$codecov/default.profdata" -ignore-filename-regex='(\.build|Tests)/'
}

# The version of a platform that the package declares as its minimum.
minimum_version() {
    swift package dump-package | python3 -I -c '
import json, sys
platform = sys.argv[1].lower()
print(next(p["version"] for p in json.load(sys.stdin)["platforms"] if p["platformName"] == platform))
' "$1"
}

# The identifiers of the installed simulator runtime of a platform at a version,
# and of a device type it runs, or nothing when that runtime is not installed.
runtime_and_device_type() {
    xcrun simctl list runtimes --json | python3 -I -c '
import json, sys
platform, version = sys.argv[1:]
family = {"iOS": "iPhone", "tvOS": "Apple TV", "watchOS": "Apple Watch"}[platform]
for runtime in json.load(sys.stdin)["runtimes"]:
    if runtime["platform"] == platform and runtime["version"] == version and runtime["isAvailable"]:
        device = next(d for d in runtime["supportedDeviceTypes"] if d["productFamily"] == family)
        print(runtime["identifier"], device["identifier"])
        break
' "$1" "$2"
}

# Sets udid to the simulator for a platform, at the package's minimum version,
# made if missing. A missing runtime is downloaded, so a fresh runner and a fresh
# desk both just work. It runs in this shell, not in a $(...), so that set -e
# stops the script at its first failure.
simulator() {
    local platform="$1" name="CommandKit $1" version found runtime device_type
    version="$(minimum_version "$platform")"
    found="$(runtime_and_device_type "$platform" "$version")"
    if [ -z "$found" ]; then
        echo "installing the $platform $version simulator runtime" >&2
        xcodebuild -downloadPlatform "$platform" -buildVersion "$version"
        found="$(runtime_and_device_type "$platform" "$version")"
    fi
    if [ -z "$found" ]; then
        echo "no $platform $version simulator runtime, even after xcodebuild -downloadPlatform $platform" >&2
        exit 1
    fi
    read -r runtime device_type <<<"$found"
    udid="$(xcrun simctl list devices --json | python3 -I -c '
import json, sys
name, runtime = sys.argv[1:]
print(next((d["udid"] for d in json.load(sys.stdin)["devices"].get(runtime, []) if d["name"] == name), ""))
' "$name" "$runtime")"
    if [ -z "$udid" ]; then
        udid="$(xcrun simctl create "$name" "$device_type" "$runtime")"
    fi
}

case "$leg" in
coverage)
    coverage
    ;;
iOS | tvOS | watchOS)
    simulator "$leg"
    # xcodebuild refuses to write over an earlier result bundle
    rm -rf ".build/examples/$leg/$leg.xcresult"
    xcodebuild test \
        -scheme CommandKit \
        -destination "id=$udid" \
        -derivedDataPath ".build/examples/$leg" \
        -resultBundlePath ".build/examples/$leg/$leg.xcresult" \
        -quiet
    ;;
*)
    echo "unknown leg: $leg (expected coverage, iOS, tvOS or watchOS)" >&2
    exit 64
    ;;
esac

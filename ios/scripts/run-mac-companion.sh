#!/bin/bash
set -euo pipefail

project_dir="$(cd "${1:?Pass the Xcode project directory.}" && pwd -P)"
developer_dir="${DEVELOPER_DIR:-${XCODE_DEVELOPER_DIR_PATH:-}}"
if [[ ! -x "$developer_dir/usr/bin/xcodebuild" ]]; then
    developer_dir="$(/usr/bin/xcode-select -p)"
fi
if [[ ! -x "$developer_dir/usr/bin/xcodebuild" ]]; then
    developer_dir="/Applications/Xcode.app/Contents/Developer"
fi

# Give the nested build its own database and leave the iPhone SDK settings behind.
checkout_id="$(printf '%s' "$project_dir" | /usr/bin/cksum | /usr/bin/cut -d ' ' -f 1)"
derived_data="$HOME/Library/Developer/Xcode/DerivedData/SparedayMac-RunBoth-$checkout_id"
products="$derived_data/Build/Products/Debug"

echo "Building Spareday Mac…"
if ! /usr/bin/env -i HOME="$HOME" USER="${USER:-$(/usr/bin/id -un)}" TMPDIR="${TMPDIR:-/tmp}" \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR="$developer_dir" \
    "$developer_dir/usr/bin/xcodebuild" -project "$project_dir/Spareday.xcodeproj" \
    -scheme SparedayMac -configuration Debug -destination 'platform=macOS,arch='"$(/usr/bin/uname -m)" \
    -derivedDataPath "$derived_data" CONFIGURATION_BUILD_DIR="$products" -quiet build; then
    echo "error: Spareday Mac could not build. Check the Run log for the Mac build or signing error." >&2
    exit 1
fi

app="$products/Spareday Mac.app"
if [[ ! -d "$app" ]]; then
    echo "error: Spareday Mac was not found at $app." >&2
    exit 1
fi

# A normal open would activate the previous process and keep running its old code.
# Ask only this app's bundle identifier to quit, then launch the newly built app.
/usr/bin/osascript -l JavaScript - "$app" <<'JXA'
ObjC.import('AppKit');

function run(args) {
    const bundle = $.NSBundle.bundleWithPath(args[0]);
    const identifier = ObjC.unwrap(bundle.bundleIdentifier);
    if (!identifier) throw new Error('The built app has no bundle identifier.');

    const running = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(identifier);
    for (let i = 0; i < running.count; i++) {
        running.objectAtIndex(i).terminate;
    }
    for (let attempt = 0; attempt < 50; attempt++) {
        if (Number($.NSRunningApplication.runningApplicationsWithBundleIdentifier(identifier).count) === 0) return;
        $.NSThread.sleepForTimeInterval(0.1);
    }
    throw new Error('Spareday Mac is still running. Close it and run the scheme again.');
}
JXA

/usr/bin/open "$app"

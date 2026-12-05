#!/usr/bin/env bash
# Day-to-day commands for working on VirtualCog Bridge on the Mac: tests, lint, builds, and running the app on the
# iPhone plugged into this Mac. The VS Code tasks in .vscode/tasks.json call this script; it works the same from a
# terminal.
#
# Usage: scripts/dev.sh <command> [argument]
#
#   run              build, install and launch on the iPhone (the default VS Code build task, Cmd+Shift+B)
#   build            signed Debug build for the iPhone
#   install          install the last iPhone build
#   launch           launch the app on the iPhone, ending a copy that is already running
#   logs             copy the app's ride-*.log files from the iPhone into device-logs/ (git-ignored)
#   devices          list the devices this Mac knows
#   test [filter]    Core tests with warnings as errors; the filter is passed to `swift test --filter`
#   test-linux       Core tests in Docker on the Swift version CI uses, which is older than Xcode's
#   lint             SwiftLint --strict, as CI runs it
#   check            unsigned build for any iPhone with warnings as errors, as CI runs it
#   guards           the CI guard scripts: no imports in Core, no entitlements, Info.plist keys
#   verify           test, test-linux (when Docker is running), lint, guards and check: what CI runs on a pull request
#   generate         xcodegen generate (also run by every build, cached)
#   clean            remove DerivedData/
#
# The iPhone is the one paired iPhone, preferring one on a cable. With several, set VIRTUALCOG_DEVICE to its name,
# UDID or CoreDevice identifier (see `devices`). Signed builds need Local.xcconfig (copy Local.xcconfig.example).
# Needs Xcode 16 or later (devicectl) and jq (built into macOS 15 and later).
set -euo pipefail

cd "$(dirname "$0")/.."

readonly scheme=VirtualCog
readonly project=VirtualCog.xcodeproj
readonly derived_data=DerivedData
readonly device_app="$derived_data/Build/Products/Debug-iphoneos/VirtualCog.app"
readonly logs_dir=device-logs

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
fail() {
    echo "error: $*" >&2
    exit 1
}

# Finds a tool on PATH or in the usual install folders. VS Code tasks don't always get the login shell's PATH.
tool() {
    local name="$1" dir
    if command -v "$name" >/dev/null 2>&1; then
        command -v "$name"
        return
    fi
    for dir in "$HOME/.local/bin" /opt/homebrew/bin /usr/local/bin; do
        if [[ -x "$dir/$name" ]]; then
            echo "$dir/$name"
            return
        fi
    done
    return 1
}

# Pipes xcodebuild through xcbeautify when it's installed; otherwise only warnings and errors are printed.
xcodebuild_run() {
    local beautify
    if beautify="$(tool xcbeautify)"; then
        xcodebuild "$@" | "$beautify" --disable-logging
    else
        xcodebuild -quiet "$@"
    fi
}

generate() {
    local xcodegen
    xcodegen="$(tool xcodegen)" || fail "XcodeGen not found; install it with: brew install xcodegen"
    # XcodeGen finds its setting presets next to the real binary, so a symlinked install must be resolved first.
    xcodegen="$(realpath "$xcodegen")"
    # --use-cache skips the work when project.yml and the file list haven't changed.
    "$xcodegen" generate --use-cache --quiet
}

# Prints "<CoreDevice identifier><TAB><UDID><TAB><name>" for the iPhone to use.
find_iphone() {
    local json rows chosen
    json="$(mktemp)"
    xcrun devicectl list devices --quiet --json-output "$json" >/dev/null 2>&1 ||
        { rm -f "$json"; fail "devicectl couldn't list devices (needs Xcode 16 or later)"; }
    rows="$(jq -r '
        .result.devices[]
        | select(.hardwareProperties.platform == "iOS"
                 and .hardwareProperties.reality == "physical"
                 and .connectionProperties.pairingState == "paired")
        | [.identifier, .hardwareProperties.udid, .deviceProperties.name, .connectionProperties.transportType]
        | @tsv' "$json")"
    rm -f "$json"
    [[ -n "$rows" ]] || fail "no paired iPhone; plug it in, unlock it and tap Trust"

    if [[ -n "${VIRTUALCOG_DEVICE:-}" ]]; then
        chosen="$(awk -F'\t' -v want="$VIRTUALCOG_DEVICE" '$1 == want || $2 == want || $3 == want' <<< "$rows" | head -1)"
        [[ -n "$chosen" ]] || fail "VIRTUALCOG_DEVICE=$VIRTUALCOG_DEVICE matches no paired iPhone; see: scripts/dev.sh devices"
    else
        chosen="$(awk -F'\t' '$4 == "wired"' <<< "$rows" | head -1)"
        [[ -n "$chosen" ]] || chosen="$(head -1 <<< "$rows")"
        if [[ "$(wc -l <<< "$rows")" -gt 1 ]]; then
            echo "note: several paired iPhones; using $(cut -f3 <<< "$chosen"). Set VIRTUALCOG_DEVICE to choose." >&2
        fi
    fi
    cut -f1-3 <<< "$chosen"
}

# Sets iphone_id, iphone_udid and iphone_name once per run, or stops with find_iphone's error. A failure inside
# `$(…)` only ends the subshell, so its status is checked here before the result is read.
choose_iphone() {
    [[ -z "${iphone_id:-}" ]] || return 0
    local found
    found="$(find_iphone)" || exit 1
    IFS=$'\t' read -r iphone_id iphone_udid iphone_name <<< "$found"
}

# The bundle ID of the last iPhone build, or, before the first build, from the build settings.
bundle_id() {
    if [[ -f "$device_app/Info.plist" ]]; then
        /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$device_app/Info.plist"
    else
        generate
        xcodebuild -project "$project" -scheme "$scheme" -configuration Debug -showBuildSettings 2>/dev/null |
            awk -F' = ' '/ PRODUCT_BUNDLE_IDENTIFIER = / { print $2; exit }'
    fi
}

cmd_build() {
    [[ -f Local.xcconfig ]] || fail "Local.xcconfig is missing; copy Local.xcconfig.example and fill in your team ID"
    choose_iphone
    generate
    say "Building for $iphone_name"
    xcodebuild_run -project "$project" -scheme "$scheme" -configuration Debug \
        -destination "platform=iOS,id=$iphone_udid" -derivedDataPath "$derived_data" \
        -allowProvisioningUpdates build
    say "Build succeeded"
}

cmd_install() {
    [[ -d "$device_app" ]] || fail "no iPhone build yet; run: scripts/dev.sh build"
    choose_iphone
    say "Installing on $iphone_name"
    xcrun devicectl device install app --device "$iphone_id" "$device_app" >/dev/null
    say "Installed"
}

cmd_launch() {
    local bundle
    choose_iphone
    bundle="$(bundle_id)"
    say "Launching $bundle on $iphone_name"
    if ! xcrun devicectl device process launch --device "$iphone_id" --terminate-existing "$bundle" >/dev/null; then
        fail "launch failed; if the iPhone is locked, unlock it and run: scripts/dev.sh launch"
    fi
    say "Launched"
}

cmd_logs() {
    local bundle
    choose_iphone
    bundle="$(bundle_id)"
    mkdir -p "$logs_dir"
    say "Copying logs from $iphone_name into $logs_dir/"
    xcrun devicectl device copy from --device "$iphone_id" --domain-type appDataContainer --domain-identifier "$bundle" \
        --source Documents --destination "$logs_dir" >/dev/null ||
        fail "copy failed; unlock the iPhone and try again"
    # The newest last, so it's at the bottom of the terminal.
    ls -1 "$logs_dir"/ride-*.log 2>/dev/null | sort | tail -5
    echo "These logs hold the rider's weight and nearby Bluetooth device names: don't commit them (SPEC §4.9)."
}

cmd_test() {
    say "Core tests"
    if [[ -n "${1:-}" ]]; then
        swift test --package-path Core -Xswiftc -warnings-as-errors --filter "$1"
    else
        swift test --package-path Core -Xswiftc -warnings-as-errors
    fi
}

# CI's Core job runs in the container named in .github/workflows/ci.yml, so read the image from there.
cmd_test_linux() {
    local image
    image="$(awk '/container: swift:/ { print $2; exit }' .github/workflows/ci.yml)"
    [[ -n "$image" ]] || fail "no swift container image in .github/workflows/ci.yml"
    docker info >/dev/null 2>&1 || fail "Docker isn't running; start Docker Desktop or Colima"
    say "Core tests on Linux ($image)"
    # Read-only source and a scratch path inside the container, so the Mac's Core/.build is left alone.
    docker run --rm --volume "$PWD:/work:ro" --workdir /work "$image" \
        swift test --package-path Core --scratch-path /tmp/core-build -Xswiftc -warnings-as-errors
}

cmd_lint() {
    local swiftlint
    swiftlint="$(tool swiftlint)" || fail "SwiftLint not found; install it with: brew install swiftlint"
    say "SwiftLint --strict"
    "$swiftlint" lint --strict --quiet
    say "No violations"
}

# The CI guard scripts. Info.plist is written by xcodegen, so it's generated first.
cmd_guards() {
    generate
    say "Guards"
    bash scripts/check-core-imports.sh
    bash scripts/check-no-entitlements.sh
    bash scripts/check-info-plist.sh App/Info.plist
    say "Guards passed"
}

cmd_check() {
    generate
    say "Unsigned build, warnings as errors"
    xcodebuild_run -project "$project" -scheme "$scheme" -destination 'generic/platform=iOS' \
        -derivedDataPath "$derived_data" CODE_SIGNING_ALLOWED=NO \
        SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES build
    say "Build succeeded"
}

usage() {
    sed -n '/^# Usage:/,/^# Needs/p' "$0" | sed 's/^# \{0,1\}//'
}

command="${1:-}"
[[ $# -gt 0 ]] && shift
case "$command" in
    # One after another, not with &&: inside a function on the left of && Bash turns `set -e` off, so a failed
    # build would still print "Build succeeded" and install the previous app.
    run)
        cmd_build
        cmd_install
        cmd_launch
        ;;
    build) cmd_build ;;
    install) cmd_install ;;
    launch) cmd_launch ;;
    logs) cmd_logs ;;
    devices) xcrun devicectl list devices ;;
    test) cmd_test "${1:-}" ;;
    lint) cmd_lint ;;
    check) cmd_check ;;
    guards) cmd_guards ;;
    test-linux) cmd_test_linux ;;
    verify)
        cmd_test
        if docker info >/dev/null 2>&1; then cmd_test_linux; else echo "note: Docker isn't running; skipped test-linux" >&2; fi
        cmd_lint
        cmd_guards
        cmd_check
        ;;
    generate)
        generate
        say "Project generated"
        ;;
    clean) rm -rf "$derived_data" && say "Removed $derived_data/" ;;
    -h | --help | help) usage ;;
    *)
        usage >&2
        exit 2
        ;;
esac

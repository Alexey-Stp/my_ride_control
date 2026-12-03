#!/usr/bin/env bash
# Checks the app's Info.plist against SPEC §2.1. Fails if:
#   - a key listed in scripts/required-plist-keys.txt is missing, has an empty value, or doesn't have
#     the value the list gives it (`Key=value`);
#   - a key (or array value) listed in scripts/forbidden-plist-keys.txt is present.
# App/Info.plist is written by `xcodegen generate` from project.yml, so CI runs this after generating.
# Usage: scripts/check-info-plist.sh App/Info.plist   (macOS only: uses plutil)
set -euo pipefail

plist="${1:?usage: check-info-plist.sh <path/to/Info.plist>}"
scripts_dir="$(cd "$(dirname "$0")" && pwd)"
required_file="$scripts_dir/required-plist-keys.txt"
forbidden_file="$scripts_dir/forbidden-plist-keys.txt"

if [[ ! -f "$plist" ]]; then
    echo "error: $plist not found" >&2
    exit 1
fi

# Prints the entries of a key list file ($1), one per line: comments and blank lines removed, whitespace trimmed.
entries() {
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(echo "${line%%#*}" | tr -d '[:space:]')"
        [[ -n "$line" ]] && echo "$line"
    done < "$1"
}

status=0

while IFS= read -r entry; do
    key="${entry%%=*}"
    # plutil prints its error message to stdout on a missing key, so rely on the exit code.
    if ! xml="$(plutil -extract "$key" xml1 -o - "$plist" 2>/dev/null)"; then
        echo "error: $plist is missing required key $key (SPEC §2.1)" >&2
        status=1
        continue
    fi
    # A dictionary or an array only has to be there: UILaunchScreen is an empty dictionary, which `raw`
    # prints as nothing. In plutil's XML the value's own element is the only one starting in column 0.
    if grep -qE '^<(dict|array)' <<< "$xml"; then
        continue
    fi
    # `raw` gives strings and numbers as they are, and Booleans as `true`/`false`.
    if ! value="$(plutil -extract "$key" raw -o - "$plist" 2>/dev/null)"; then
        echo "error: $plist has a value plutil can't print for required key $key (SPEC §2.1)" >&2
        status=1
        continue
    fi
    if [[ "$entry" == *=* ]]; then
        if [[ "$value" != "${entry#*=}" ]]; then
            echo "error: $plist must set $key to ${entry#*=}, not $value (SPEC §2.1)" >&2
            status=1
        fi
    elif [[ -z "$(echo "$value" | tr -d '[:space:]')" ]]; then
        echo "error: $plist has an empty value for required key $key (SPEC §2.1)" >&2
        status=1
    fi
done < <(entries "$required_file")

while IFS= read -r entry; do
    key="${entry%%=*}"
    if [[ "$entry" == *=* ]]; then
        value="${entry#*=}"
        if xml="$(plutil -extract "$key" xml1 -o - "$plist" 2>/dev/null)" \
            && grep -qF "<string>$value</string>" <<< "$xml"; then
            echo "error: $plist must not contain $value in $key (SPEC §2.1)" >&2
            status=1
        fi
    elif plutil -extract "$key" xml1 -o - "$plist" >/dev/null 2>&1; then
        echo "error: $plist must not contain $key (SPEC §2.1)" >&2
        status=1
    fi
done < <(entries "$forbidden_file")

if [[ $status -eq 0 ]]; then
    echo "Info.plist OK: $plist"
fi
exit $status

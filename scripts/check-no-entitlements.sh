#!/usr/bin/env bash
# Fails if the app asks for an entitlement (SPEC §2.1). The owner signs with a free Apple ID (a Personal Team),
# which works only while the app needs no capabilities or entitlements. Checks:
#   - any *.entitlements file;
#   - an `entitlements:` mapping or CODE_SIGN_ENTITLEMENTS in project.yml;
#   - CODE_SIGN_ENTITLEMENTS in any *.xcconfig.
# Usage: scripts/check-no-entitlements.sh [root]   (root defaults to the repository; used by the CI self-tests)
set -euo pipefail

root="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
cd "$root"

if [[ ! -f project.yml ]]; then
    echo "error: $root/project.yml not found" >&2
    exit 1
fi

status=0

# Skips build output and, when run on the real repository, the self-test fixtures in scripts/fixtures
# (that path only; a `fixtures` folder anywhere else is checked).
prune=( \( -name .git -o -name .build -o -name DerivedData -o -path ./scripts/fixtures \) -prune -o )

files="$(find . "${prune[@]}" -name '*.entitlements' -type f -print | sed 's#^\./##' | sort)"
if [[ -n "$files" ]]; then
    echo "error: entitlements files found; a free Apple ID can't sign them:" >&2
    echo "$files" >&2
    status=1
fi

if hits="$(grep -nE '^[[:space:]]*(entitlements|CODE_SIGN_ENTITLEMENTS)[[:space:]]*:' project.yml)"; then
    echo "error: project.yml configures entitlements:" >&2
    echo "$hits" | sed 's#^#project.yml:#' >&2
    status=1
fi

xcconfigs=()
while IFS= read -r xcconfig; do
    xcconfigs+=("$xcconfig")
done < <(find . "${prune[@]}" -name '*.xcconfig' -type f -print | sed 's#^\./##' | sort)
if [[ ${#xcconfigs[@]} -gt 0 ]] \
    && hits="$(grep -HnE '^[[:space:]]*CODE_SIGN_ENTITLEMENTS' "${xcconfigs[@]}")"; then
    echo "error: an xcconfig sets CODE_SIGN_ENTITLEMENTS:" >&2
    echo "$hits" >&2
    status=1
fi

if [[ $status -eq 0 ]]; then
    echo "Entitlements OK (none)"
fi
exit $status

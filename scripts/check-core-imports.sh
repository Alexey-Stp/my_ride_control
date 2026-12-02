#!/usr/bin/env bash
# Fails if BridgeCore reaches past the Swift standard library (SPEC §2, §2.2):
#   - any import in Core/Sources/;
#   - an import other than Testing or BridgeCore in Core/Tests/;
#   - a package dependency in Core/Package.swift.
# The Linux test job can't catch `import Foundation` by itself, because swift-corelibs-foundation is there.
# Usage: scripts/check-core-imports.sh [root]   (root defaults to the repository; used by the CI self-tests)
set -euo pipefail

root="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
cd "$root"
core="Core"

# A missing folder makes grep fail, which would read as "no hits": refuse instead of passing silently.
if [[ ! -d "$core/Sources" || ! -f "$core/Package.swift" ]]; then
    echo "error: $root/$core/Sources or $root/$core/Package.swift not found" >&2
    exit 1
fi

# Matches `import X`, `@testable import X`, `@preconcurrency import X`, `import struct X.Y`, `import X.Sub`.
import='[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?'
end='([[:space:].]|$)'

status=0

if hits="$(grep -rnE --include='*.swift' "^${import}[A-Za-z_]" "$core/Sources")"; then
    echo "error: Core/Sources must use the Swift standard library only, with no imports:" >&2
    echo "$hits" >&2
    status=1
fi

if [[ -d "$core/Tests" ]] && hits="$(grep -rnE --include='*.swift' "^${import}[A-Za-z_]" "$core/Tests" \
    | grep -vE "^[^:]+:[0-9]+:${import}(Testing|BridgeCore)${end}")"; then
    echo "error: Core/Tests may import only Testing and BridgeCore:" >&2
    echo "$hits" >&2
    status=1
fi

if hits="$(grep -nE '\.package[[:space:]]*\(' "$core/Package.swift")"; then
    echo "error: Core/Package.swift must not declare package dependencies:" >&2
    echo "$hits" | sed "s#^#$core/Package.swift:#" >&2
    status=1
fi

if [[ $status -eq 0 ]]; then
    echo "Core import boundary OK"
fi
exit $status

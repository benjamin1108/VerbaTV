#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
find apple -type f \( -name '*.swift' -o -name '*.java' -o -name '*.sh' -o -name '*.py' -o -name 'project.pbxproj' \) -exec awk '
  FNR == 1001 { print FILENAME " exceeds 1000 lines"; bad=1 }
  END { exit bad }
' {} +
xcrun swiftc -swift-version 5 apple/Core/*/*.swift apple/UI/Browse/SearchFilters.swift \
  apple/TV/Player/TVRelated.swift apple/UI/Studio/CaptionSurface.swift \
  apple/UI/Studio/ModelInfo.swift apple/TV/PhoneSetup/{PairingSession,LocalIdentity}.swift apple/Tests/*.swift -o "$out/checks"
"$out/checks"

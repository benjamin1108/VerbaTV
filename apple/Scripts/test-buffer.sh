#!/bin/bash
# Run one real-time AVPlayer scenario into a fresh, private result folder.
# Usage: bash apple/Scripts/test-buffer.sh normal|wave|roaming|retry|abr|shared|real|mit WORKDIR [seconds]
set -euo pipefail
umask 077
mode=${1:?scenario required}
mkdir -p "${2:?work directory required}"
work=$(cd "$2" && pwd)
seconds=${3:-1801}
[[ "$seconds" =~ ^[0-9]+$ && "$seconds" -gt 0 && "$seconds" -le 1801 ]] || exit 2
cd "$(dirname "$0")/../.."
case "$mode" in
  real|mit) ;;
  normal|wave|roaming|retry|abr|shared)
    python3 apple/Benchmarks/fixture.py "$work/source"
    if [[ $mode == abr || $mode == shared ]]; then
      python3 apple/Benchmarks/fixture.py --low "$work/low"
    fi
    ;;
  *) echo "Unknown scenario" >&2; exit 2 ;;
esac
result=$(mktemp -d "$work/$mode.XXXXXX")
echo "Results saved in $result"
shasum -a 256 apple/Core/Player/*.swift apple/Benchmarks/*.swift >"$result/sources.sha256"
xcrun swiftc -D STREAM_LAB -swift-version 5 -j 2 apple/Core/*/*.swift \
  apple/UI/Browse/SearchFilters.swift apple/UI/Studio/ModelInfo.swift \
  apple/TV/PhoneSetup/{PairingSession,LocalIdentity}.swift apple/Benchmarks/Lab.swift -o "$result/run"
shasum -a 256 -c "$result/sources.sha256" >/dev/null
status=0
"$result/run" "$mode" "$work/source" "$seconds" >"$result/events.log" 2>"$result/system.log" || status=$?
python3 apple/Benchmarks/analyze.py "$result/events.log" --csv "$result/batches.csv" \
  >"$result/summary.json" || status=1
cat "$result/summary.json"
exit "$status"

#!/bin/bash
# Only in a disposable copy. The fixture never enters the production manifest or source set.
set -eu
root="$(cd "$(dirname "$0")/../../.." && pwd)"
target="$(mktemp -d)"
echo "Test tree $target"
rsync -a --exclude .git --exclude .gradle --exclude build "$root/" "$target/"
cd "$target"
python3 - <<'PY'
from pathlib import Path
p = Path("smarttubetv/src/main/AndroidManifest.xml")
s = p.read_text()
assert s.count("</application>") == 1
p.write_text(s.replace("</application>", """
    <activity android:name="dev.luma.probe.ControlledPlayback"
              android:exported="true" android:launchMode="singleTop"/>
    </application>"""))
PY
cp smarttubetv/verba-tests/buffer/ControlledPlayback.java common/src/main/java/
./gradlew --max-workers=3 :smarttubetv:assembleStfdroidRelease

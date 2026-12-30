"""Check that both release loops and the actual checksum-to-manifest code include each APK."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap

src = (Path(__file__).resolve().parents[3] / ".github/workflows/release-apk.yml").read_text()
abis = ("arm64-v8a", "armeabi-v7a", "universal")
rows = [row for row in src.splitlines() if "for abi in " in row and "; do" in row]
assert len(rows) == 2 and all(all(abi in row for abi in abis) for row in rows), rows
program = textwrap.dedent(src.split("<<'PYCODE'\n", 1)[1].split("\n          PYCODE", 1)[0])
with tempfile.TemporaryDirectory() as scratch:
    directory = Path(scratch)
    assets = {}
    sums = []
    for n, abi in enumerate(abis):
        data = bytes([n]) * (123 + n)
        name = f"Verba-TV-{abi}.apk"
        (directory / name).write_bytes(data)
        digest = hashlib.sha256(data).hexdigest()
        sums.append(f"{digest}  {name}")
        assets[abi] = dict(sha256=digest, bytes=len(data))
    (directory / "SHA256SUMS.txt").write_text("\n".join(sums))
    subprocess.run([sys.executable, "-I", "-c", program], check=True, cwd=directory,
                   env={"TAG":"v0.3.8", "VERSION_CODE":"2509"})
    manifest = json.loads((directory / "update.json").read_text())
    assert manifest == dict(packageName="dev.luma.verba.smarttv", versionName="0.3.8",
                            versionCode=2509, artifacts=assets)
print("Three signed artifacts and release manifest checks passed.")

# Exercise the actual pre-publication guard, including accidentally swapped files.
guard = textwrap.dedent(src[src.index('case "$apk" in'):].split('esac', 1)[0] + 'esac')
for abi, native, ok in (
    ("arm64-v8a", "'arm64-v8a'", True),
    ("armeabi-v7a", "'armeabi-v7a'", True),
    ("universal", "'arm64-v8a' 'armeabi-v7a' 'x86'", True),
    ("arm64-v8a", "'armeabi-v7a'", False),
    ("armeabi-v7a", "'arm64-v8a'", False),
    ("armeabi-v7a", "'arm64-v8a' 'armeabi-v7a'", False),
    ("universal", "'armeabi-v7a'", False),
    ("unknown", "'arm64-v8a'", False),
):
    result = subprocess.run(["bash", "-eu", "-c", guard],
                            env={"apk": f"Verba-TV-{abi}.apk", "native": native},
                            capture_output=True)
    assert (result.returncode == 0) == ok, (abi, native, result.stderr)
print("Publishing rejects mismatched ABI, missing universal architecture and unrecognized assets.")

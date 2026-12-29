#!/bin/bash
# Called once by the maintainer after installing a development-signed build.
# Usage: bash apple/Scripts/provision-tv.sh DEVICE_ID PATH_TO_PROJECT_JSON
set -euo pipefail
umask 077
device=$1
source_file=$2
app=dev.luma.verba.appletv
python3 - "$source_file" <<'PY'
import json, pathlib, sys
try:
    path = pathlib.Path(sys.argv[1])
    assert path.is_file() and path.stat().st_size < 16384
    data = json.loads(path.read_text())['installed']
    assert data['project_id'] == 'verba-tv'
    assert data['client_id'].endswith('.apps.googleusercontent.com') and data['client_secret']
    assert data['token_uri'] == 'https://oauth2.googleapis.com/token'
except Exception:
    sys.exit('Expected a Verba TV device client configuration.')
PY
xcrun devicectl device copy to --device "$device" --domain-type appDataContainer \
  --domain-identifier "$app" --source "$source_file" --destination Library/Caches/verba-oauth-inbox.json \
  --timeout 30 --quiet
xcrun devicectl device process launch --device "$device" --timeout 30 --terminate-existing "$app"

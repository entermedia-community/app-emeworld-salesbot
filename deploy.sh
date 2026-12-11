#!/bin/bash
# Builds the web app and copies it into the server, where it is served at /site/salesbot/.
# For a local server: SITEROOT=http://localhost:8080 ./deploy.sh
set -euo pipefail
cd "$(dirname "$0")"

TARGET=../eme-server-communities/webapp/site/salesbot
DEFINES=()
if [[ -n "${SITEROOT:-}" ]]; then
  DEFINES+=("--dart-define=SITEROOT=$SITEROOT")
fi

flutter build web --release --base-href /site/salesbot/ ${DEFINES[@]+"${DEFINES[@]}"}

mkdir -p "$TARGET"
rsync -a --delete --exclude .last_build_id build/web/ "$TARGET/"
echo "Copied to $TARGET"

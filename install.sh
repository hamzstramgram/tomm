#!/bin/zsh
# Build, install into /Applications and launch (menu bar app)
set -e
cd "$(dirname "$0")"
./build-app.sh
pkill -x Tomm 2>/dev/null || true
rm -rf /Applications/Tomm.app
cp -R Tomm.app /Applications/Tomm.app
open /Applications/Tomm.app
echo "Installed: /Applications/Tomm.app"

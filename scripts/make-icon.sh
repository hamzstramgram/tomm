#!/bin/zsh
# Regenerates assets/Tomm.icns from scripts/make-icon.swift
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d); SET=$T/Tomm.iconset; mkdir -p $SET
swift scripts/make-icon.swift $T/base.png
for s in 16 32 128 256 512; do
  sips -z $s $s $T/base.png --out $SET/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) $T/base.png --out $SET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $SET -o assets/Tomm.icns
rm -rf $T
echo "assets/Tomm.icns"

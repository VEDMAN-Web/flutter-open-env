#!/usr/bin/env bash
# Installs Flutter in Claude's workspace. Safe to run again.
set -euo pipefail
sdk="$HOME/flutter-sdk"
if [ ! -x "$sdk/flutter/bin/flutter" ]; then
  base=https://storage.googleapis.com/flutter_infra_release/releases
  read -r archive sha < <(curl -fsSL "$base/releases_linux.json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
r = next(r for r in d["releases"] if r["hash"] == d["current_release"]["stable"])
print(r["archive"], r["sha256"])')
  mkdir -p "$sdk"
  curl -fsSL -o "$sdk/flutter.tar.xz" "$base/$archive"
  echo "$sha  $sdk/flutter.tar.xz" | sha256sum -c -
  tar -xf "$sdk/flutter.tar.xz" -C "$sdk"
  rm "$sdk/flutter.tar.xz"
  git config --global --add safe.directory "$sdk/flutter"
fi
export PATH="$sdk/flutter/bin:$PATH"
flutter --disable-analytics >/dev/null
flutter --version
echo "Run this in every new shell: export PATH=\"$sdk/flutter/bin:\$PATH\""

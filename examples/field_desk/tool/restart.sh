#!/usr/bin/env bash
# cspell:words uuidgen
set -euo pipefail
cd "$(dirname "$0")/.."
flutter build macos --release --target=integration_test/restart.dart
app="build/macos/Build/Products/Release/Field Desk.app/Contents/MacOS/Field Desk"
export FIELD_DESK_RESTART_DB="restart-$(uuidgen)"
FIELD_DESK_RESTART_STAGE="write" "$app"
FIELD_DESK_RESTART_STAGE="read" "$app"
flutter build macos --release

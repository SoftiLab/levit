#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
export FLUTTER_ROOT="${FLUTTER_ROOT:-$PWD/.fvm/flutter_sdk}"
export PATH="$FLUTTER_ROOT/bin:$PATH"
dart run melos run build:devtools
cd examples/field_desk
flutter pub get
if ! (cd tool && node -e "require('playwright')") >/dev/null 2>&1; then
  npm ci --prefix tool --ignore-scripts --no-audit --no-fund
fi
node tool/inspect.cjs

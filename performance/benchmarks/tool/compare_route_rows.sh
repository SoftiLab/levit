#!/usr/bin/env bash
# Uses cached published packages and an identical widget test in both runs.
set -eu
src="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for version in 0.0.11 0.1.0; do
  mkdir -p "$work/$version/test"
  cp "$src/test/route_row_updates_test.dart" "$work/$version/test/"
  cd "$work/$version"
  cat >pubspec.yaml <<YAML
name: route_rows
environment:
  sdk: ^3.9.0
dependencies:
  flutter:
    sdk: flutter
  material_ui: ">=0.0.1 <2.0.0"
  levit_flutter: $version
  levit_flutter_core: $version
  levit_dart: $version
  levit_dart_core: $version
  levit_scope: $version
  levit_reactive: $version
dev_dependencies:
  flutter_test:
    sdk: flutter
YAML
  flutter pub get --offline
done
for version in 0.0.11 0.1.0 0.1.0 0.0.11 0.0.11 0.1.0; do
  cd "$work/$version"
  echo "Levit $version"
  flutter test --no-pub -r expanded test/route_row_updates_test.dart
done

import 'dart:io';

/// Verifies that the Flutter DevTools extension manifest version stays aligned
/// with `packages/tools/levit_devtools/pubspec.yaml`.
void main() {
  final pubspecFile = File('packages/tools/levit_devtools/pubspec.yaml');
  final configFile = File(
    'packages/tools/levit_devtools/extension/devtools/config.yaml',
  );

  final pubspecVersion = _readVersion(pubspecFile);
  final configVersion = _readVersion(configFile);

  if (pubspecVersion != configVersion) {
    stderr.writeln(
      'DevTools version mismatch: '
      '${pubspecFile.path} has "$pubspecVersion", '
      'but ${configFile.path} has "$configVersion".',
    );
    exit(1);
  }

  stdout.writeln(
    'DevTools extension version matches levit_devtools ($pubspecVersion).',
  );
}

String _readVersion(File file) {
  if (!file.existsSync()) {
    stderr.writeln('Missing version manifest: ${file.path}');
    exit(1);
  }
  final match = RegExp(
    r'^version:\s*([^\s#]+)\s*$',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  if (match == null) {
    stderr.writeln('Missing "version:" entry in ${file.path}');
    exit(1);
  }
  return match.group(1)!.replaceAll(RegExp("^['\"]|['\"]\$"), '');
}

import 'dart:io';

const _code = 'MUST_CALL_SUPER_LEVIT_LIFECYCLE';
const _violation = '''
import 'package:levit_flutter/levit_flutter.dart';

class LifecycleProbe extends LevitController {
  @override
  void onInit() {}
}
''';

/// Run from the analysis root with the relative paths of all Flutter packages.
Future<void> main(List<String> packages) async {
  if (packages.isEmpty) {
    stderr.writeln('Usage: dart check_flutter_lints.dart <package> ...');
    exitCode = 64;
    return;
  }
  await checkFlutterLints(Directory.current, packages);
}

Future<ProcessResult> _analyze(Directory root, String target) => Process.run(
  Platform.resolvedExecutable,
  ['analyze', '--fatal-infos', '--format=machine', target],
  workingDirectory: root.path,
);

bool _reports(ProcessResult result, File probe) {
  for (final line in result.stdout.toString().split('\n')) {
    final fields = line.split('|');
    if (fields.length < 8 || fields[2] != _code) continue;
    final path = fields[3].replaceAll(r'\\', r'\');
    if (File(path).existsSync() &&
        FileSystemEntity.identicalSync(path, probe.path)) {
      return true;
    }
  }
  return false;
}

String _output(ProcessResult result) =>
    'exit ${result.exitCode}\n${result.stdout}\n${result.stderr}';

/// Requires a Levit diagnostic per member in one directory run, then reruns
/// analysis without probes. File-only retries never turn a failure into a pass.
Future<void> checkFlutterLints(
  Directory root,
  List<String> packages, {
  Future<ProcessResult> Function(Directory, String) analyze = _analyze,
}) async {
  if (packages.isEmpty) throw ArgumentError('No Flutter packages specified.');
  final probes = <File>[];
  try {
    for (final package in packages) {
      final lib = Directory('${root.path}/$package/lib');
      if (!lib.existsSync()) throw ArgumentError('Missing ${lib.path}');
      final temporary = await lib.createTemp('levit_probe_');
      final probe = File('${temporary.path}/probe.dart');
      probes.add(probe);
      await probe.writeAsString(_violation);
    }

    final result = await analyze(root, '.');
    final missing = probes.where((probe) => !_reports(result, probe)).toList();
    final retries = StringBuffer();
    for (final probe in missing) {
      final retry = await analyze(root, probe.path);
      retries.writeln(
        'Directory analysis missed $_code for ${probe.path}. '
        'Explicit file reported it: ${_reports(retry, probe)}. '
        '${_output(retry)}',
      );
    }
    // Fatal infos return 1, warnings (including Dart's MUST_CALL_SUPER) 2.
    if (missing.isNotEmpty || (result.exitCode != 1 && result.exitCode != 2)) {
      throw StateError(
        'Flutter lint probe failed: ${_output(result)}\n$retries',
      );
    }
  } finally {
    for (final probe in probes) {
      await probe.parent.delete(recursive: true);
    }
  }
  final clean = await analyze(root, '.');
  if (clean.exitCode != 0) {
    throw StateError('Analysis after probe removal failed: ${_output(clean)}');
  }
  stdout.writeln(
    'Verified $_code in ${packages.join(', ')} and clean analysis.',
  );
}

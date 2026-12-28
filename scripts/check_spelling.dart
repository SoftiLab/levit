import 'dart:io';

import 'package:yaml/yaml.dart';

const _action = 'streetsidesoftware/cspell-action';

YamlMap _yaml(String path) =>
    loadYaml(File(path).readAsStringSync()) as YamlMap;

Future<void> main() async {
  final workflow = _yaml('.github/workflows/_spelling.yml');
  final steps = workflow['jobs']['spelling']['steps'] as YamlList;
  final step = steps.singleWhere((s) => '${s['uses']}'.startsWith('$_action@'));
  final revision = (step['uses'] as String).split('@').last;
  if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(revision)) {
    throw FormatException('Pin $_action to a full commit hash', revision);
  }

  // The action bundles its dictionaries. An npm CLI install can resolve newer
  // dictionaries even when the CSpell version is pinned.
  final action = _checkout(revision);
  final manifest = _yaml('${action.path}/action.yaml');
  final inputs = step['with'] as YamlMap;
  final temp = Directory.systemTemp.createTempSync('levit-spelling-');
  try {
    final work = Directory('${temp.path}/workspace')..createSync();
    copySpellingSources(Directory.current, work);
    final process = await Process.start(
      'node',
      ['${action.path}/${manifest['runs']['main']}'],
      workingDirectory: work.path,
      environment: {
        for (final entry in (manifest['inputs'] as YamlMap).entries)
          'INPUT_${entry.key.toUpperCase()}':
              '${inputs[entry.key] ?? entry.value['default'] ?? ''}',
        'GITHUB_WORKSPACE': work.path,
        'GITHUB_EVENT_NAME': 'workflow_dispatch',
        'GITHUB_EVENT_PATH': '',
        'GITHUB_OUTPUT': (File('${temp.path}/output')..createSync()).path,
      },
      mode: ProcessStartMode.inheritStdio,
    );
    exitCode = await process.exitCode;
  } finally {
    temp.deleteSync(recursive: true);
  }
}

Directory _checkout(String revision) {
  final cache = Directory('.dart_tool/cspell-action').absolute
    ..createSync(recursive: true);
  final pinned = Directory('${cache.path}/$revision');
  if (pinned.existsSync()) return pinned;
  final temp = cache.createTempSync();
  try {
    _git(temp, ['init', '--quiet']);
    _git(temp, [
      'fetch',
      '--quiet',
      '--depth=1',
      'https://github.com/$_action.git',
      revision,
    ]);
    _git(temp, ['checkout', '--quiet', '--detach', revision]);
    return temp.renameSync(pinned.path);
  } finally {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  }
}

// Match a clean checkout while including pending edits and new source files.
void copySpellingSources(Directory root, Directory work) {
  final paths = _git(root, ['ls-files', '-co', '--exclude-standard', '-z']);
  for (final path in paths.split('\x00').where((path) => path.isNotEmpty)) {
    final source = File('${root.path}/$path');
    if (FileSystemEntity.typeSync(source.path, followLinks: false) !=
        FileSystemEntityType.file) {
      continue;
    }
    final target = File('${work.path}/$path');
    target.parent.createSync(recursive: true);
    source.copySync(target.path);
  }
}

String _git(Directory root, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: root.path);
  if (result.exitCode != 0) {
    throw ProcessException('git', args, result.stderr, result.exitCode);
  }
  return result.stdout as String;
}

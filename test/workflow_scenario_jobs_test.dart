import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

YamlMap workflow(String name) =>
    loadYaml(File('.github/workflows/$name.yml').readAsStringSync()) as YamlMap;

void main() {
  Set<String> calls(YamlMap jobs) => {
    for (final entry in jobs.entries)
      if (entry.value['uses'] != null) entry.key as String,
  };

  test('dev schedules only the four quick checks', () {
    final jobs = workflow('dev_push')['jobs'] as YamlMap;
    expect(
      jobs.keys,
      unorderedEquals(['format', 'test-names', 'analyze', 'spelling']),
    );
    expect(calls(jobs), unorderedEquals(jobs.keys));
    expect(jobs.values.every((job) => job['if'] == null), isTrue);
  });

  test('local and hosted spelling check the entire checkout on every push', () {
    final steps =
        workflow('_spelling')['jobs']['spelling']['steps'] as YamlList;
    final action = steps.singleWhere(
      (step) =>
          '${step['uses']}'.startsWith('streetsidesoftware/cspell-action@'),
    );
    expect(action['uses'], matches(r'@[0-9a-f]{40}$'));
    final inputs = action['with'];
    expect(inputs['config'], 'cspell.jsonc');
    expect(inputs['files'], '.');
    expect(inputs['incremental_files_only'], isFalse);
    expect(inputs['check_dot_files'], isTrue);
    expect(inputs['strict'], isTrue);

    final scripts = loadYaml(File('melos.yaml').readAsStringSync())['scripts'];
    expect(scripts['spelling']['run'], 'dart run scripts/check_spelling.dart');
    expect(scripts['ci:dev']['run'], contains('melos run spelling'));
    expect(scripts['ci']['run'], contains('melos run ci:dev'));
  });

  test(
    'both main gates depend on every check scheduled by their entry point',
    () {
      final pr = workflow('main_pr')['jobs'] as YamlMap;
      final push = workflow('main_push')['jobs'] as YamlMap;
      final checks = calls(pr);
      expect(
        checks,
        unorderedEquals([
          'format',
          'test-names',
          'analyze',
          'package-minimums',
          'lint-plugin',
          'docs',
          'test-dart',
          'test-flutter',
          'test-browser',
          'coverage',
          'pana',
          'spelling',
          'publish-dry-run',
        ]),
      );
      expect(calls(push), equals(checks));
      for (final jobs in [pr, push]) {
        expect(jobs['gate']['needs'], unorderedEquals(checks));
        for (final id in checks) {
          final path = jobs[id]['uses'] as String;
          expect(jobs[id]['if'], isNull, reason: id);
          final reusable = loadYaml(File(path).readAsStringSync()) as YamlMap;
          expect(reusable['on'].keys, ['workflow_call'], reason: path);
          final tasks = (reusable['jobs'] as YamlMap).values;
          expect(
            tasks.every((task) => task['if'] == null),
            isTrue,
            reason: path,
          );
        }
      }
      expect(push['tag']['needs'], 'gate');
    },
  );

  test('Codecov keeps the package flag when the line threshold fails', () {
    final steps =
        workflow('_coverage')['jobs']['coverage']['steps'] as YamlList;
    final collect = steps.singleWhere((step) => step['id'] == 'collect');
    final upload = steps.singleWhere(
      (step) => (step['uses'] as String? ?? '').startsWith('codecov/'),
    );
    expect(
      upload['if'],
      r"${{ !cancelled() && steps.collect.outputs.report != '' }}",
    );
    expect(upload['with']['flags'], r'${{ matrix.package.name }}');
    expect(upload['with']['files'], r'${{ steps.collect.outputs.report }}');
    expect(upload['with']['disable_search'], isTrue);

    final dir = Directory.systemTemp.createTempSync('levit-codecov-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const path = 'packages/kits/levit_dart';
    const report = '$path/coverage/lcov.info';
    final file = File('${dir.path}/$report')..createSync(recursive: true);
    final output = File('${dir.path}/output');
    for (final (status, data, eligible) in [
      (0, 'SF:$path/lib/tasks.dart\nDA:1,1\n', true),
      (1, 'SF:$path/lib/tasks.dart\nDA:1,0\n', true),
      (0, '', false),
      (1, 'SF:lib/tasks.dart\nDA:1,1\n', false),
      (1, 'SF:$path/lib/tasks.dart\n', false),
    ]) {
      file.writeAsStringSync(data);
      output.writeAsStringSync('');
      final result = Process.runSync(
        'bash',
        ['-ec', 'dart() { return $status; }\n${collect['run']}'],
        workingDirectory: dir.path,
        environment: {
          'PACKAGE_NAME': 'levit_dart',
          'PACKAGE_PATH': path,
          'GITHUB_OUTPUT': output.path,
        },
      );
      expect(result.exitCode, status);
      expect(
        output.readAsStringSync().trim(),
        eligible ? 'report=$report' : '',
      );
    }
  });

  test('manual validation and tag publishing have separate run graphs', () {
    final pr = workflow('main_pr');
    final release = workflow('release');
    expect((pr['on'] as YamlMap).containsKey('workflow_dispatch'), isTrue);
    expect(
      pr['jobs']['publish-dry-run']['uses'],
      endsWith('/_publish_dry_run.yml'),
    );
    expect(pr['permissions'], {'contents': 'read'});
    expect(release['on'].keys, ['push']);
    expect(release['on']['push'].keys, ['tags']);
    expect(release['jobs'].keys, unorderedEquals(['verify-ci', 'publish']));
    expect(release['jobs']['publish']['needs'], 'verify-ci');
    expect(release['jobs']['publish']['uses'], endsWith('/_publish.yml'));
  });
}

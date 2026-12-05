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

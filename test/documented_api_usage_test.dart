import 'dart:io';

import 'package:test/test.dart';

void main() {
  for (final package in ['core/levit_reactive', 'kits/levit_dart']) {
    test('$package quick start compiles against its public package', () async {
      final dir = Directory('packages/$package');
      final readme = File('${dir.path}/README.md').readAsStringSync();
      final example = readme.split('```dart\n')[1].split('```').first;
      final temp = Directory.systemTemp.createTempSync('levit_quick_start_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final file = File('${temp.path}/example.dart');
      file.writeAsStringSync(
        package == 'kits/levit_dart' ? '$example\nvoid main() {}' : example,
      );
      final run = await Process.run(Platform.resolvedExecutable, [
        '--packages=${dir.absolute.path}/.dart_tool/package_config.json',
        file.path,
      ]);
      expect(run.exitCode, 0, reason: run.stderr.toString());
    });
  }

  test('DartDoc examples import the entry point supplying each helper', () {
    const entryPoints = {
      'core/levit_dart_core/lib/testing.dart': 'levit_dart_core/testing.dart',
      'kits/levit/lib/testing.dart': 'levit/testing.dart',
      'kits/levit_dart/lib/testing.dart': 'levit_dart/testing.dart',
      'kits/levit_flutter/lib/testing.dart': 'levit_flutter/testing.dart',
      'kits/levit_dart/lib/src/utilities/async_map.dart':
          'levit_dart/utilities.dart',
      'kits/levit_dart/lib/src/utilities/levit_task_engine.dart':
          'levit_dart/tasks.dart',
    };
    for (final entry in entryPoints.entries) {
      final source = File('packages/${entry.key}').readAsStringSync();
      final examples = source.split('/// ```dart').skip(1);
      expect(examples, isNotEmpty, reason: entry.key);
      for (final block in examples) {
        expect(
          block.split('/// ```').first,
          contains("import 'package:${entry.value}';"),
          reason: entry.key,
        );
      }
    }
  });

  test('current guides use disposable test scopes and reactive values', () {
    for (final path in [
      'docs/using/AI_WORKFLOW.md',
      'docs/using/ONBOARDING.md',
      'docs/contributing/QUICK_REFERENCE.md',
      'docs/contributing/ARCHITECTURE_AND_PATTERNS.md',
      'skills/levit/references/testing_and_lints.md',
      'skills/levit/references/reactive_state.md',
      'packages/core/levit_reactive/README.md',
      'packages/core/levit_dart_core/README.md',
      'packages/core/levit_flutter_core/README.md',
    ]) {
      final guide = File(path).readAsStringSync();
      expect(
        guide,
        isNot(
          contains(
            RegExp(r'\b(?:harness|testScope|rx|doubled|lifecycle)\.close\b'),
          ),
        ),
        reason: path,
      );
    }
  });

  test('task guides describe a single mixin with lazy projections', () {
    for (final path in [
      'packages/kits/levit_dart/README.md',
      'docs/contributing/ARCHITECTURE_AND_PATTERNS.md',
      'docs/using/ADVANCED.md',
    ]) {
      final guide = File(path).readAsStringSync();
      expect(guide, contains('LevitTasksMixin'), reason: path);
      expect(guide, contains('isBusy'), reason: path);
      expect(
        guide,
        isNot(
          contains(
            RegExp(
              'LevitReactiveTasksMixin|Both mixins|or `LevitTasksMixin` when',
            ),
          ),
        ),
        reason: path,
      );
    }
  });
}

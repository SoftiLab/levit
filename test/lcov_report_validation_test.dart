import 'dart:io';

import 'package:test/test.dart';

import '../scripts/check_coverage.dart' as coverage;

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('levit_lcov_test_');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  test('only verified export-only packages are marked N/A', () {
    final stats = {
      'kit': coverage.PackageStats('kit'),
      'runtime': coverage.PackageStats('runtime'),
    };
    final report = coverage.formatReport(
      stats,
      coverage.PackageStats('GLOBAL'),
      {'kit'},
    );
    expect(report, contains('| kit | 0 | 0 | N/A |'));
    expect(report, isNot(contains('### kit')));
    expect(report, contains('| runtime | 0 | 0 | 0.00% |'));
    expect(report, contains('### runtime'));
  });

  test('counts every instrumented library line, including callbacks', () {
    final source = File('${directory.path}/lib/middleware.dart');
    source.parent.createSync(recursive: true);
    source.writeAsStringSync('''
void remove(Object middleware) {
  tokens.removeWhere(
    (_, registered) => identical(registered, middleware),
  );
}
''');
    final lcov = File('${directory.path}/lcov.info')
      ..writeAsStringSync('''
SF:${source.path}
DA:1,1
DA:2,1
DA:3,0
DA:4,1
DA:5,1
end_of_record
''');

    final stats = coverage.parseLcov(lcov, 'fixture');
    expect(stats.totalLines, 5);
    expect(stats.coveredLines, 4);
    expect(stats.coveragePercent, 80);
    expect(stats.uncoveredFiles, {
      source.path: [3],
    });
  });

  test('merges repeated records and includes generated library files', () {
    final lcov = File('${directory.path}/lcov.info')
      ..writeAsStringSync('''
SF:lib/runtime.dart
DA:1,0
DA:2,1
end_of_record
SF:lib/runtime.dart
DA:1,1
DA:2,0
end_of_record
SF:lib/model.g.dart
DA:3,0
end_of_record
SF:lib/model.freezed.dart
DA:4,1
end_of_record
SF:test/runtime_test.dart
DA:5,0
end_of_record
''');

    final stats = coverage.parseLcov(lcov, 'fixture');
    expect(stats.totalLines, 4);
    expect(stats.coveredLines, 3);
    expect(stats.uncoveredFiles, {
      'lib/model.g.dart': [3],
    });
  });

  test('a missing LCOV report raises a file-system error', () {
    expect(
      () =>
          coverage.parseLcov(File('${directory.path}/missing.info'), 'fixture'),
      throwsA(isA<FileSystemException>()),
    );
  });

  for (final directive in ['line', 'start', 'end', 'file']) {
    test('rejects ignore-$directive exclusions in library sources', () {
      final source = File('${directory.path}/lib/nested/source.dart');
      source.parent.createSync(recursive: true);
      source.writeAsStringSync('// coverage:ignore-$directive\n');
      expect(coverage.findCoverageIgnoreFiles(directory), [source.path]);
    });
  }

  test('skips publish_to: none packages unless explicitly selected', () {
    final publicPkg = Directory('${directory.path}/packages/public_pkg')
      ..createSync(recursive: true);
    File(
      '${publicPkg.path}/pubspec.yaml',
    ).writeAsStringSync('name: public_pkg\n');

    final privatePkg = Directory('${directory.path}/packages/private_pkg')
      ..createSync(recursive: true);
    File(
      '${privatePkg.path}/pubspec.yaml',
    ).writeAsStringSync('name: private_pkg\npublish_to: none\n');

    final defaultPackages = coverage.discoverPackages(directory, [
      'packages',
    ], null);
    expect(defaultPackages.map((d) => d.path), [publicPkg.path]);

    final selectedPrivate = coverage.discoverPackages(
      directory,
      ['packages'],
      {'private_pkg'},
    );
    expect(selectedPrivate.map((d) => d.path), [privatePkg.path]);

    final allPackages = coverage.discoverPackages(
      directory,
      ['packages'],
      null,
      includePrivate: true,
    );
    expect(
      allPackages.map((d) => d.path),
      unorderedEquals([publicPkg.path, privatePkg.path]),
    );
  });

  test('reports zero percent when an LCOV file has no instrumented lines', () {
    final lcov = File('${directory.path}/empty.info')..writeAsStringSync('');
    final stats = coverage.parseLcov(lcov, 'empty_pkg');
    expect(stats.totalLines, 0);
    expect(stats.coveragePercent, 0.0);
  });

  test('anchors library matching to packagePrefix when provided', () {
    final lcov = File('${directory.path}/anchored.info')
      ..writeAsStringSync('''
SF:packages/core/sample/lib/core.dart
DA:1,1
end_of_record
SF:/var/lib/runner/work/packages/core/sample/test/core_test.dart
DA:1,0
end_of_record
''');
    final stats = coverage.parseLcov(
      lcov,
      'sample',
      packagePrefix: 'packages/core/sample',
    );
    expect(stats.totalLines, 1);
    expect(stats.coveredLines, 1);
    expect(stats.coveragePercent, 100.0);
  });

  test('passes threshold check when every selected package is barrel-only', () {
    final barrel = coverage.PackageStats('levit');
    final global = coverage.PackageStats('Global')..merge(barrel);

    expect(
      coverage.isThresholdMet(
        stats: {'levit': barrel},
        globalStats: global,
        barrelOnlyPackages: {'levit'},
        failUnder: 100.0,
      ),
      isTrue,
    );
  });

  test(
    'fails threshold check for a non-barrel package with zero instrumented lines',
    () {
      final emptyNonBarrel = coverage.PackageStats('levit_core');
      final global = coverage.PackageStats('Global')..merge(emptyNonBarrel);

      expect(
        coverage.isThresholdMet(
          stats: {'levit_core': emptyNonBarrel},
          globalStats: global,
          barrelOnlyPackages: const {},
          failUnder: 100.0,
        ),
        isFalse,
      );
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final rootDir = Directory.current;
  final generateReportFile = args.contains('--generate-report');
  final quiet = args.contains('--quiet');
  final includePrivate = args.contains('--include-private');
  final onlyPackages = _parseArg(
    args,
    '--only',
  )?.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
  final timeoutSeconds = int.tryParse(_parseArg(args, '--timeout') ?? '');
  final jobsArg = int.tryParse(_parseArg(args, '--jobs') ?? '');
  final testConcurrencyArg = int.tryParse(
    _parseArg(args, '--test-concurrency') ?? '',
  );
  final failUnder = double.tryParse(_parseArg(args, '--fail-under') ?? '');
  final targetPaths = args.where((arg) => !arg.startsWith('--')).toList();
  if (targetPaths.isEmpty) targetPaths.add('packages');

  void log(String message) {
    if (!quiet) print(message);
  }

  final packages = discoverPackages(
    rootDir,
    targetPaths,
    onlyPackages,
    includePrivate: includePrivate,
  );
  if (packages.isEmpty) {
    print('No packages found in target paths.');
    exit(1);
  }

  log(
    'Found ${packages.length} package(s): '
    '${packages.map(_basename).join(', ')}\n',
  );

  final timeout = timeoutSeconds == null
      ? null
      : Duration(seconds: timeoutSeconds);
  final jobs =
      (jobsArg ??
              (packages.length <= 1
                  ? 1
                  : (Platform.numberOfProcessors ~/ 2).clamp(1, 4)))
          .clamp(1, packages.length);
  final dartConcurrency = testConcurrencyArg ?? (jobs == 1 ? 4 : 2);
  final flutterConcurrency = testConcurrencyArg ?? 2;
  // Flutter CLI acquires a global cache startup lock; serialize Flutter package
  // invocations while pure-Dart packages run concurrently alongside them.
  Future<void> flutterLock = Future<void>.value();
  Future<T> withFlutterLock<T>(Future<T> Function() action) {
    final previous = flutterLock;
    final completer = Completer<void>();
    flutterLock = completer.future;
    return previous.then((_) => action()).whenComplete(completer.complete);
  }

  final stats = <String, PackageStats>{};
  final barrelOnlyPackages = <String>{};
  final globalStats = PackageStats('GLOBAL');
  var hasFailures = false;

  Future<void> processPackage(Directory package) async {
    final name = _basename(package);
    log('[$name] Running tests and collecting LCOV...');

    final ignoredFiles = findCoverageIgnoreFiles(package);
    if (ignoredFiles.isNotEmpty) {
      print('[$name] Remove coverage ignore directives from:');
      for (final path in ignoredFiles) {
        print('  $path');
      }
      hasFailures = true;
      return;
    }

    final testDir = Directory('${package.path}/test');
    if (!testDir.existsSync() ||
        !testDir
            .listSync(recursive: true)
            .any((f) => f is File && f.path.endsWith('_test.dart'))) {
      log('[$name] No test files found. Skipping.');
      return;
    }

    final coverageDir = Directory('${package.path}/coverage');
    if (coverageDir.existsSync()) await coverageDir.delete(recursive: true);

    final useDartTest =
        !_isFlutterPackage(package) || _usesDartMirrors(testDir);
    Future<String?> runTests() => _runPackageTests(
      package,
      useDartTest: useDartTest,
      concurrency: useDartTest ? dartConcurrency : flutterConcurrency,
      timeout: timeout,
    );
    final result = useDartTest
        ? await runTests()
        : await withFlutterLock(runTests);
    if (result != null) {
      print('[$name] $result');
      hasFailures = true;
      return;
    }

    final lcovFile = File('${package.path}/coverage/lcov.info');
    if (!lcovFile.existsSync()) {
      print('[$name] No coverage/lcov.info file generated.');
      hasFailures = true;
      return;
    }

    final relativePkg = _normalizeLcovPaths(
      lcovFile,
      package.path,
      rootDir.path,
    );
    final packageStats = parseLcov(lcovFile, name, packagePrefix: relativePkg);
    stats[name] = packageStats;
    if (packageStats.totalLines == 0 && _isBarrelOnlyPackage(package)) {
      barrelOnlyPackages.add(name);
    }
    log(
      barrelOnlyPackages.contains(name)
          ? '[$name] Done (barrel-only, 0 executable lines).'
          : '[$name] Done (${packageStats.coveragePercent.toStringAsFixed(1)}%).',
    );
  }

  var nextIndex = 0;
  Future<void> worker() async {
    while (nextIndex < packages.length) {
      final package = packages[nextIndex++];
      await processPackage(package);
    }
  }

  await Future.wait(List.generate(jobs, (_) => worker()));
  for (final name in stats.keys.toList()..sort()) {
    globalStats.merge(stats[name]!);
  }

  final report = formatReport(stats, globalStats, barrelOnlyPackages);
  log('\n${report.trimRight()}');
  if (generateReportFile) {
    final out = File('coverage/packages_test_coverage.md');
    out.parent.createSync(recursive: true);
    await out.writeAsString(report);
    log('\nReport written to ${out.path}');
  }

  final allBarrelOnly =
      stats.isNotEmpty && stats.keys.every(barrelOnlyPackages.contains);

  if (failUnder != null) {
    final failing = failingPackages(
      stats: stats,
      barrelOnlyPackages: barrelOnlyPackages,
      failUnder: failUnder,
    );
    if (!isThresholdMet(
      stats: stats,
      globalStats: globalStats,
      barrelOnlyPackages: barrelOnlyPackages,
      failUnder: failUnder,
    )) {
      print(
        'Coverage threshold failed: expected >= ${failUnder.toStringAsFixed(2)}% '
        '(global: ${globalStats.coveragePercent.toStringAsFixed(2)}%).',
      );
      for (final pkg in failing) {
        print('  ${pkg.name}: ${pkg.coveragePercent.toStringAsFixed(2)}%');
      }
      hasFailures = true;
    }
  }

  if (quiet && !hasFailures) {
    print(
      allBarrelOnly
          ? 'Coverage: N/A (barrel-only, 0 executable lines) '
                'across ${stats.length} package(s).'
          : 'Coverage: ${globalStats.coveragePercent.toStringAsFixed(2)}% '
                'across ${stats.length} package(s).',
    );
  }

  if (hasFailures) exit(1);
}

List<PackageStats> failingPackages({
  required Map<String, PackageStats> stats,
  required Set<String> barrelOnlyPackages,
  required double failUnder,
}) {
  return stats.values
      .where(
        (s) =>
            !barrelOnlyPackages.contains(s.name) &&
            s.coveragePercent < failUnder,
      )
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));
}

bool isThresholdMet({
  required Map<String, PackageStats> stats,
  required PackageStats globalStats,
  required Set<String> barrelOnlyPackages,
  required double failUnder,
}) {
  final failing = failingPackages(
    stats: stats,
    barrelOnlyPackages: barrelOnlyPackages,
    failUnder: failUnder,
  );
  if (failing.isNotEmpty) return false;
  final allBarrelOnly =
      stats.isNotEmpty && stats.keys.every(barrelOnlyPackages.contains);
  if (allBarrelOnly) return true;
  return globalStats.coveragePercent >= failUnder;
}

class PackageStats {
  final String name;
  int totalLines = 0;
  int coveredLines = 0;
  final Map<String, List<int>> uncoveredFiles = {};

  PackageStats(this.name);

  double get coveragePercent =>
      totalLines == 0 ? 0.0 : (coveredLines / totalLines * 100);

  void merge(PackageStats other) {
    totalLines += other.totalLines;
    coveredLines += other.coveredLines;
  }
}

PackageStats parseLcov(File file, String packageName, {String? packagePrefix}) {
  final stats = PackageStats(packageName);
  final fileHits = <String, Map<int, int>>{};
  String? currentFile;
  final normalizedPrefix = packagePrefix?.replaceAll('\\', '/');

  for (final line in file.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      final path = line.substring(3);
      final normalizedPath = path.replaceAll('\\', '/');
      final isLibraryFile =
          normalizedPrefix != null && normalizedPrefix.isNotEmpty
          ? normalizedPath.startsWith('$normalizedPrefix/lib/') ||
                normalizedPath.startsWith('lib/')
          : normalizedPath.startsWith('lib/') ||
                normalizedPath.contains('/lib/');
      currentFile = isLibraryFile ? path : null;
    } else if (currentFile != null && line.startsWith('DA:')) {
      final parts = line.substring(3).split(',');
      if (parts.length >= 2) {
        final lineMap = fileHits.putIfAbsent(currentFile, () => {});
        final lineNum = int.parse(parts[0]);
        lineMap[lineNum] = (lineMap[lineNum] ?? 0) + int.parse(parts[1]);
      }
    }
  }

  for (final entry in fileHits.entries) {
    for (final lineEntry in entry.value.entries) {
      stats.totalLines++;
      if (lineEntry.value > 0) {
        stats.coveredLines++;
      } else {
        stats.uncoveredFiles
            .putIfAbsent(entry.key, () => [])
            .add(lineEntry.key);
      }
    }
  }
  return stats;
}

List<String> findCoverageIgnoreFiles(Directory package) {
  final lib = Directory('${package.path}/lib');
  if (!lib.existsSync()) return [];
  final directive = RegExp(r'//\s*coverage:ignore-(?:file|start|end|line)\b');
  return lib
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => directive.hasMatch(f.readAsStringSync()))
      .map((f) => f.path)
      .toList();
}

Future<String?> _runPackageTests(
  Directory package, {
  required bool useDartTest,
  required int concurrency,
  required Duration? timeout,
}) async {
  final command = useDartTest
      ? ['dart', 'test', '--coverage=coverage', '--concurrency=$concurrency']
      : ['flutter', 'test', '--coverage', '--concurrency=$concurrency'];
  final result = await _runProcess(
    command,
    workingDirectory: package.path,
    timeout: timeout,
  );
  if (result.timedOut) return 'Timed out.';
  if (result.exitCode != 0) {
    return 'Tests failed.\n${result.stdout}\n${result.stderr}'.trim();
  }

  if (!useDartTest) return null;
  if (_basename(package) == 'levit_monitor') {
    // The default kernel test compiler does not inherit VM defines. Keep
    // both runs so the report includes the opt-in and default privacy paths.
    final inference = await _runProcess(
      [
        'dart',
        'run',
        '-DLEVIT_INFER_NAMES=true',
        'test:test',
        '--compiler=source',
        '--coverage=coverage/inference',
        'test/core/field_inference_test.dart',
      ],
      workingDirectory: package.path,
      timeout: timeout,
    );
    if (inference.timedOut) return 'Field inference tests timed out.';
    if (inference.exitCode != 0) {
      return 'Field inference tests failed.\n${inference.stdout}\n${inference.stderr}'
          .trim();
    }
  }
  final formatted = await _runProcess(
    [
      'dart',
      'run',
      'coverage:format_coverage',
      '--lcov',
      '--in=coverage',
      '--out=coverage/lcov.info',
      '--packages=.dart_tool/package_config.json',
      '--report-on=lib',
    ],
    workingDirectory: package.path,
    timeout: timeout,
  );
  if (formatted.timedOut) return 'LCOV formatting timed out.';
  if (formatted.exitCode != 0) {
    return 'LCOV formatting failed.\n${formatted.stdout}\n${formatted.stderr}'
        .trim();
  }
  return null;
}

Future<({int exitCode, String stdout, String stderr, bool timedOut})>
_runProcess(
  List<String> command, {
  required String workingDirectory,
  Duration? timeout,
}) async {
  final process = await Process.start(
    command.first,
    command.sublist(1),
    workingDirectory: workingDirectory,
  );
  final outFuture = process.stdout.transform(utf8.decoder).join();
  final errFuture = process.stderr.transform(utf8.decoder).join();
  var timedOut = false;
  int code;
  try {
    code = timeout == null
        ? await process.exitCode
        : await process.exitCode.timeout(timeout);
  } on TimeoutException {
    timedOut = true;
    process.kill(ProcessSignal.sigterm);
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
    code = -1;
  }
  final stdout = timedOut
      ? await outFuture.timeout(const Duration(seconds: 2), onTimeout: () => '')
      : await outFuture;
  final stderr = timedOut
      ? await errFuture.timeout(const Duration(seconds: 2), onTimeout: () => '')
      : await errFuture;
  return (exitCode: code, stdout: stdout, stderr: stderr, timedOut: timedOut);
}

bool isUnpublishedPackage(File pubspec) => RegExp(
  r'^publish_to:\s*none\b',
  multiLine: true,
).hasMatch(pubspec.readAsStringSync());

List<Directory> discoverPackages(
  Directory rootDir,
  List<String> targetPaths,
  Set<String>? onlyPackages, {
  bool includePrivate = false,
}) {
  bool isSkipped(String path) {
    final parts = path.split(Platform.pathSeparator);
    return parts.contains('.dart_tool') ||
        parts.contains('example') ||
        parts.contains('examples');
  }

  final found = <String, Directory>{};
  for (final target in targetPaths) {
    final dir = Directory('${rootDir.path}/$target');
    if (!dir.existsSync()) continue;
    final candidates = [
      dir,
      ...dir.listSync(recursive: true).whereType<Directory>(),
    ];
    for (final candidate in candidates) {
      if (isSkipped(candidate.path)) continue;
      final pubspec = File('${candidate.path}/pubspec.yaml');
      if (!pubspec.existsSync()) continue;
      final name = _basename(candidate);
      final explicitlySelected =
          onlyPackages != null &&
          (onlyPackages.contains(name) ||
              onlyPackages.contains(candidate.path));
      if (onlyPackages != null && !explicitlySelected) {
        continue;
      }
      if (!includePrivate &&
          !explicitlySelected &&
          isUnpublishedPackage(pubspec)) {
        continue;
      }
      found[candidate.path] = candidate;
    }
  }
  return found.values.toList()..sort((a, b) => a.path.compareTo(b.path));
}

/// Formats the measured lines, marking verified export-only packages as N/A.
String formatReport(
  Map<String, PackageStats> stats,
  PackageStats globalStats,
  Set<String> barrelOnlyPackages,
) {
  String percent(PackageStats s, bool barrelOnly) =>
      barrelOnly ? 'N/A' : '${s.coveragePercent.toStringAsFixed(2)}%';
  final names = stats.keys.toList()..sort();
  final md = StringBuffer()
    ..writeln('# Levit Coverage Report')
    ..writeln()
    ..writeln(
      '> Generated on: ${DateTime.now().toIso8601String().split('T')[0]}',
    )
    ..writeln()
    ..writeln('| Package | Covered | Total | Coverage |')
    ..writeln('| :--- | ---: | ---: | ---: |');
  for (final name in names) {
    final s = stats[name]!;
    md.writeln(
      '| $name | ${s.coveredLines} | ${s.totalLines} | '
      '${percent(s, barrelOnlyPackages.contains(name))} |',
    );
  }
  md.writeln(
    '| **GLOBAL** | **${globalStats.coveredLines}** | '
    '**${globalStats.totalLines}** | '
    '**${percent(globalStats, names.isNotEmpty && names.every(barrelOnlyPackages.contains))}** |',
  );

  final uncovered = names.where(
    (n) => !barrelOnlyPackages.contains(n) && stats[n]!.coveragePercent < 100,
  );
  if (uncovered.isNotEmpty) {
    md
      ..writeln()
      ..writeln('## Uncovered Lines');
    for (final name in uncovered) {
      md.writeln('\n### $name');
      stats[name]!.uncoveredFiles.forEach((file, lines) {
        md.writeln('- `$file`: ${_formatRanges(lines)}');
      });
    }
  }

  return md.toString();
}

String _formatRanges(List<int> lines) {
  if (lines.isEmpty) return '';
  final sorted = [...lines]..sort();
  final ranges = <String>[];
  var start = sorted.first;
  var end = sorted.first;
  for (final line in sorted.skip(1)) {
    if (line == end + 1) {
      end = line;
    } else {
      ranges.add(start == end ? '$start' : '$start-$end');
      start = end = line;
    }
  }
  ranges.add(start == end ? '$start' : '$start-$end');
  return ranges.join(', ');
}

String _normalizeLcovPaths(File lcovFile, String packagePath, String rootPath) {
  final content = lcovFile.readAsStringSync();
  final normalizedPkg = packagePath.replaceAll('\\', '/');
  final normalizedRoot = rootPath.replaceAll('\\', '/');
  var relativePkg = normalizedPkg.replaceFirst(normalizedRoot, '');
  if (relativePkg.startsWith('/')) {
    relativePkg = relativePkg.substring(1);
  }
  final updated = content
      .replaceAll('SF:lib/', 'SF:$relativePkg/lib/')
      .replaceAll('SF:$normalizedPkg/lib/', 'SF:$relativePkg/lib/');
  if (updated != content) lcovFile.writeAsStringSync(updated);
  return relativePkg;
}

bool _usesDartMirrors(Directory testDir) => testDir
    .listSync(recursive: true, followLinks: false)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .any((f) {
      final text = f.readAsStringSync();
      return text.contains("import 'dart:mirrors'") ||
          text.contains('import "dart:mirrors"');
    });

bool _isBarrelOnlyPackage(Directory packageDir) {
  final libDir = Directory('${packageDir.path}/lib');
  if (!libDir.existsSync()) return false;
  final dartFiles = libDir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
  if (dartFiles.isEmpty) return false;
  for (final file in dartFiles) {
    final withoutBlockComments = file.readAsStringSync().replaceAll(
      RegExp(r'/\*[\s\S]*?\*/'),
      '',
    );
    final withoutLineComments = withoutBlockComments.replaceAll(
      RegExp(r'//.*$', multiLine: true),
      '',
    );
    for (final rawStatement in withoutLineComments.split(';')) {
      final statement = rawStatement.trim();
      if (statement.isEmpty) continue;
      if (!RegExp(r'^(library\b|export\b)').hasMatch(statement)) {
        return false;
      }
    }
  }
  return true;
}

bool _isFlutterPackage(Directory packageDir) {
  final pubspec = File('${packageDir.path}/pubspec.yaml');
  if (!pubspec.existsSync()) return true;
  final text = pubspec.readAsStringSync();
  return RegExp(r'^\s*sdk:\s*flutter\s*$', multiLine: true).hasMatch(text) ||
      RegExp(r'^\s*flutter:\s*$', multiLine: true).hasMatch(text);
}

String? _parseArg(List<String> args, String key) {
  final prefix = '$key=';
  for (final arg in args) {
    if (arg.startsWith(prefix)) {
      final value = arg.substring(prefix.length).trim();
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

String _basename(Directory dir) => dir.path.split(Platform.pathSeparator).last;

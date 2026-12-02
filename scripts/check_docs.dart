import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

Future<void> main(List<String> args) async {
  final rootDir = Directory.current;
  final targets = args.where((a) => !a.startsWith('--')).toList();
  final packages = targets.isEmpty
      ? _discoverDocPackages(rootDir)
      : targets.map((t) => Directory(p.join(rootDir.path, t))).toList();

  if (packages.isEmpty) {
    stderr.writeln('No packages with dartdoc_options.yaml found.');
    exit(1);
  }

  final tempRoot = Directory.systemTemp.createTempSync('levit_dartdoc_');
  var failed = false;
  try {
    for (final dir in packages) {
      final label = p.relative(dir.path, from: rootDir.path);
      if (!dir.existsSync()) {
        stderr.writeln('Package directory not found: $label');
        failed = true;
        continue;
      }

      final pkgName = p.basename(dir.path);
      final outDir = Directory(p.join(tempRoot.path, pkgName));
      stdout.writeln('[$label] Validating dartdoc...');
      final result = await Process.run(Platform.resolvedExecutable, [
        'doc',
        '--validate-links',
        '--output=${outDir.path}',
      ], workingDirectory: dir.path);

      final combined = '${result.stdout}\n${result.stderr}';
      final hasWarnings =
          result.exitCode != 0 ||
          RegExp(r'^\s*warning:', multiLine: true).hasMatch(combined);
      if (hasWarnings) {
        stderr.writeln('[$label] dart doc validation failed.');
        if (result.stdout.toString().trim().isNotEmpty) {
          stderr.writeln(result.stdout.toString().trimRight());
        }
        if (result.stderr.toString().trim().isNotEmpty) {
          stderr.writeln(result.stderr.toString().trimRight());
        }
        failed = true;
        continue;
      }

      final categoryErrors = _validateDartdocCategories(dir, outDir, label);
      if (categoryErrors.isNotEmpty) {
        stderr.writeln('[$label] dartdoc category validation failed:');
        for (final error in categoryErrors) {
          stderr.writeln('  - $error');
        }
        failed = true;
        continue;
      }

      stdout.writeln('[$label] dart doc passed.');
    }

    if (targets.isEmpty) {
      final markdownErrors = _validateMarkdownLinks(rootDir);
      if (markdownErrors.isNotEmpty) {
        stderr.writeln('Markdown link validation failed:');
        for (final error in markdownErrors) {
          stderr.writeln('  - $error');
        }
        failed = true;
      } else {
        stdout.writeln('Markdown link validation passed.');
      }
    }
  } finally {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  }

  if (failed) exit(1);
  stdout.writeln(
    'DartDoc validation passed for ${packages.length} package(s).',
  );
}

List<String> _validateDartdocCategories(
  Directory packageDir,
  Directory outDir,
  String label,
) {
  final optionsFile = File(p.join(packageDir.path, 'dartdoc_options.yaml'));
  if (!optionsFile.existsSync()) return const [];
  final parsed = loadYaml(optionsFile.readAsStringSync());
  if (parsed is! YamlMap) return const [];
  final dartdoc = parsed['dartdoc'];
  if (dartdoc is! YamlMap) return const [];
  final categories = dartdoc['categories'];
  if (categories is! YamlMap || categories.isEmpty) return const [];

  final allowedCategories = <String>{
    for (final entry in categories.entries) entry.key.toString().trim(),
  };

  final errors = <String>[];
  final categoryBadgePattern = RegExp(
    r'<span class="category [^"]*" title="This is part of the ([^"]+) topic\.">',
  );

  final indexFile = File(p.join(outDir.path, 'index.json'));
  if (!indexFile.existsSync()) return errors;
  final items = jsonDecode(indexFile.readAsStringSync()) as List<dynamic>;
  for (final raw in items) {
    if (raw is! Map<String, dynamic>) continue;
    final enclosedBy = raw['enclosedBy'];
    final kind = raw['kind'];
    final href = raw['href'] as String?;
    final qualifiedName = raw['qualifiedName'] as String? ?? '${raw['name']}';
    final desc = (raw['desc'] as String? ?? '').trim();
    final isSyntheticEnumValues =
        raw['name'] == 'values' &&
        enclosedBy is Map<String, dynamic> &&
        enclosedBy['kind'] == 5;
    final isDefaultConstructor =
        kind == 2 && (raw['name'] as String? ?? '').endsWith('.new');
    if (desc.isEmpty && !isSyntheticEnumValues && !isDefaultConstructor) {
      errors.add(
        'Public API symbol "$qualifiedName" ($href) is missing DartDoc.',
      );
    }
    if (enclosedBy is! Map<String, dynamic> ||
        enclosedBy['kind'] != 9 ||
        kind == 9) {
      continue;
    }
    if (href == null || href.isEmpty) continue;
    final htmlFile = File(p.join(outDir.path, href));
    if (!htmlFile.existsSync()) continue;
    final html = htmlFile.readAsStringSync();
    final matches = categoryBadgePattern.allMatches(html).toList();
    if (matches.isEmpty) {
      errors.add(
        'Exported symbol "$qualifiedName" ($href) has no {@category ...} tag.',
      );
      continue;
    }
    for (final m in matches) {
      final categoryName = m.group(1)!.trim();
      if (!allowedCategories.contains(categoryName)) {
        errors.add(
          'Exported symbol "$qualifiedName" ($href) uses undeclared category '
          '"$categoryName" in $label (declare it in dartdoc_options.yaml or update {@category}).',
        );
      }
    }
  }

  return errors;
}

List<String> _validateMarkdownLinks(Directory rootDir) {
  final files =
      <File>[
        for (final name in ['README.md', 'CONTRIBUTING.md', 'AGENTS.md'])
          File(p.join(rootDir.path, name)),
        ..._listMarkdown(Directory(p.join(rootDir.path, 'contributing'))),
        ..._listMarkdown(Directory(p.join(rootDir.path, 'docs'))),
        ..._listMarkdown(Directory(p.join(rootDir.path, 'skills'))),
        File(p.join(rootDir.path, 'performance', 'benchmarks', 'README.md')),
        File(p.join(rootDir.path, 'performance', 'stress_tests', 'README.md')),
        ..._listMarkdown(
          Directory(p.join(rootDir.path, 'performance', 'reports')),
        ),
        for (final pkg in _discoverDocPackages(rootDir))
          File(p.join(pkg.path, 'README.md')),
      ].where((f) => f.existsSync()).toList()..sort(
        (a, b) => a.path.compareTo(b.path),
      );

  final headingCache = <String, Set<String>>{};
  Set<String> headingsFor(File file) => headingCache.putIfAbsent(
    p.normalize(file.path),
    () => _extractMarkdownHeadingSlugs(file.readAsStringSync()),
  );

  final errors = <String>[];
  final linkPattern = RegExp(r'!?\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)');

  for (final file in files) {
    final relFile = p.relative(file.path, from: rootDir.path);
    final lines = file.readAsLinesSync();
    var inFence = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trimLeft().startsWith('```')) {
        inFence = !inFence;
        continue;
      }
      if (inFence) continue;
      final stripped = line.replaceAll(RegExp('`[^`]*`'), '');
      for (final match in linkPattern.allMatches(stripped)) {
        final rawTarget = match.group(1)!;
        if (rawTarget.startsWith('http://') ||
            rawTarget.startsWith('https://') ||
            rawTarget.startsWith('mailto:') ||
            rawTarget.startsWith('tel:')) {
          continue;
        }
        final hashIndex = rawTarget.indexOf('#');
        final pathPart = hashIndex == -1
            ? rawTarget
            : rawTarget.substring(0, hashIndex);
        final anchorPart = hashIndex == -1
            ? ''
            : Uri.decodeComponent(rawTarget.substring(hashIndex + 1));

        final targetPath = pathPart.isEmpty
            ? file.path
            : p.normalize(
                p.join(file.parent.path, Uri.decodeComponent(pathPart)),
              );
        final targetType = FileSystemEntity.typeSync(targetPath);
        if (targetType == FileSystemEntityType.notFound) {
          errors.add('$relFile:${i + 1}: Broken relative link "$rawTarget"');
          continue;
        }
        if (anchorPart.isNotEmpty && targetType == FileSystemEntityType.file) {
          final targetFile = File(targetPath);
          if (p.extension(targetFile.path).toLowerCase() == '.md') {
            final slugs = headingsFor(targetFile);
            if (!slugs.contains(anchorPart.toLowerCase())) {
              errors.add(
                '$relFile:${i + 1}: Broken heading anchor "#$anchorPart" in "$rawTarget"',
              );
            }
          }
        }
      }
    }
  }
  return errors;
}

List<File> _listMarkdown(Directory dir) {
  if (!dir.existsSync()) return const [];
  return dir
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => p.extension(f.path).toLowerCase() == '.md')
      .toList();
}

Set<String> _extractMarkdownHeadingSlugs(String content) {
  final slugs = <String>{};
  final counts = <String, int>{};
  var inFence = false;
  for (final line in content.split('\n')) {
    if (line.trimLeft().startsWith('```')) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue;
    final m = RegExp(r'^#{1,6}\s+(.+?)\s*#*\s*$').firstMatch(line);
    if (m == null) continue;
    var text = m.group(1)!;
    text = text.replaceAll(RegExp(r'\[([^\]]+)\]\([^)]+\)'), r'$1');
    text = text.replaceAll('`', '');
    final base = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s-]'), '')
        .trim()
        .replaceAll(' ', '-');
    if (base.isEmpty) continue;
    final count = counts[base] ?? 0;
    counts[base] = count + 1;
    slugs.add(count == 0 ? base : '$base-$count');
  }
  return slugs;
}

List<Directory> _discoverDocPackages(Directory rootDir) {
  final packagesRoot = Directory(p.join(rootDir.path, 'packages'));
  if (!packagesRoot.existsSync()) return const [];
  final dirs =
      packagesRoot
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((f) {
            final parts = p.split(f.path);
            return parts.last == 'dartdoc_options.yaml' &&
                !parts.contains('.dart_tool') &&
                !parts.contains('build') &&
                !parts.contains('example') &&
                !parts.contains('examples');
          })
          .map((f) => f.parent)
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return dirs;
}

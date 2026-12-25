import 'dart:convert';
import 'dart:io';

import 'package:melos/melos.dart';
import 'package:pubspec_parse/pubspec_parse.dart';

/// Validates public packages and handles tag discovery, tag pushes, and release preparation.
Future<void> main(List<String> args) async {
  if (args case ['dry-run']) {
    final packages = await _packages(Directory.current);
    if (packages.isEmpty) throw StateError('No public packages found.');
    for (final package in packages) {
      stdout.writeln('Validating ${_tag(package)}');
      await _pub(package, ['publish', '--dry-run']);
      if (package.name == 'levit_devtools') {
        final temp = await Directory.systemTemp.createTemp('levit-archive-');
        try {
          await _devtoolsArchive(package, '${temp.path}/package.tar.gz');
        } finally {
          await temp.delete(recursive: true);
        }
      }
    }
    stdout.writeln('Validated ${packages.length} public packages.');
    return;
  }
  if (args case ['devtools-archive', final path]) {
    final packages = await _packages(Directory.current);
    await _devtoolsArchive(
      packages.singleWhere((p) => p.name == 'levit_devtools'),
      File(path).absolute.path,
    );
    return;
  }
  if (args case ['push-tags']) {
    final tags = (jsonDecode(Platform.environment['RELEASE_TAGS']!) as List)
        .cast<String>();
    await pushTags(tags);
    return;
  }
  if (args.length == 1 && args.first == 'prepare') {
    args = ['prepare', Platform.environment['GITHUB_REF_NAME']!];
  }
  final lines = await releaseOutputs(Directory.current, args);
  lines.forEach(stdout.writeln);
  final output = Platform.environment['GITHUB_OUTPUT'];
  if (output == null) return;
  final outputs = args.first == 'pending-tags'
      ? ['tags=${jsonEncode(lines)}']
      : lines;
  File(
    output,
  ).writeAsStringSync('${outputs.join('\n')}\n', mode: FileMode.append);
}

Future<List<Package>> _packages(Directory root) async {
  final config = await MelosWorkspaceConfig.fromWorkspaceRoot(root);
  final workspace = await Melos(config: config).createWorkspace();
  return workspace.allPackages.values.where((p) => !p.isPrivate).toList()
    ..sort((a, b) => a.name.compareTo(b.name));
}

Future<void> _pub(Package package, List<String> args) async {
  final process = await Process.start(
    Platform.resolvedExecutable,
    ['pub', ...args],
    workingDirectory: package.path,
    mode: ProcessStartMode.inheritStdio,
  );
  if (await process.exitCode != 0) {
    throw StateError('pub failed for ${package.name}');
  }
}

Future<void> _devtoolsArchive(Package package, String path) async {
  await _pub(package, ['publish', '--to-archive=$path']);
  const entry = 'extension/devtools/build/main.dart.js';
  final result = await Process.run('tar', [
    '-xOzf',
    path,
    entry,
  ], stdoutEncoding: null);
  if (result.exitCode != 0 || (result.stdout as List<int>).isEmpty) {
    throw StateError('Missing or empty $entry in $path: ${result.stderr}');
  }
}

Future<String> _output(
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final result = await Process.run(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      executable,
      args,
      result.stderr as String,
      result.exitCode,
    );
  }
  return (result.stdout as String).trim();
}

// For annotated tags Git returns both the tag object and its peeled target.
Future<String?> _remoteTarget(
  String ref, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final lines = await _output(
    'git',
    ['ls-remote', 'origin', ref, '$ref^{}'],
    workingDirectory: workingDirectory,
    environment: environment,
  );
  if (lines.isEmpty) return null;
  final refs = {
    for (final line in lines.split('\n'))
      line.split('\t').last: line.split('\t').first,
  };
  return refs['$ref^{}'] ?? refs[ref];
}

/// Pushes unpublished package release tags and verifies existing tag runs.
Future<void> pushTags(
  List<String> tags, {
  Directory? root,
  Map<String, String>? environment,
  StringSink? out,
}) async {
  final workspaceRoot = root ?? Directory.current;
  final env = environment ?? Platform.environment;
  final output = out ?? stdout;
  final packages = {for (final p in await _packages(workspaceRoot)) _tag(p): p};
  final sha = await _output(
    'git',
    ['rev-parse', 'HEAD'],
    workingDirectory: workspaceRoot.path,
    environment: env,
  );
  if (sha != env['GITHUB_SHA']) {
    throw StateError('Checkout $sha differs from the main push SHA.');
  }
  final existing = <Package, String>{};
  final failures = <String>[];
  for (final tag in tags) {
    try {
      final package = packages[tag];
      if (package == null) {
        throw StateError('No manifest matches $tag');
      }
      final ref = 'refs/tags/$tag';
      var target = await _remoteTarget(
        ref,
        workingDirectory: workspaceRoot.path,
        environment: env,
      );
      if (target == null) {
        final token = env['RELEASE_TAG_TOKEN'];
        if (token == null || token.isEmpty) {
          throw StateError(
            'Set RELEASE_TAG_TOKEN in the release-tags environment.',
          );
        }
        final push = await Process.run(
          'git',
          [
            '-c',
            'credential.https://github.com.helper=',
            '-c',
            'credential.https://github.com.helper=!gh auth git-credential',
            'push',
            '--porcelain',
            'origin',
            '$sha:$ref',
          ],
          workingDirectory: workspaceRoot.path,
          environment: {...env, 'GH_TOKEN': token},
        );
        if (push.exitCode == 0 &&
            !const LineSplitter()
                .convert(push.stdout as String)
                .any((line) => line.startsWith('=\t'))) {
          output.writeln('Pushed $tag at $sha.');
          continue;
        }
        target = await _remoteTarget(
          ref,
          workingDirectory: workspaceRoot.path,
          environment: env,
        );
        if (target == null) {
          throw StateError('Could not push $ref: ${push.stderr}');
        }
      }
      existing[package] = target;
    } catch (error) {
      failures.add('$tag: $error');
    }
  }
  // Start all independent releases before waiting for existing runs.
  for (final entry in existing.entries) {
    try {
      await _checkExistingRelease(
        entry.key,
        sha,
        entry.value,
        workingDirectory: workspaceRoot.path,
        environment: env,
        out: output,
      );
    } catch (error) {
      failures.add(
        '${_tag(entry.key)}: expected $sha, existing ${entry.value}: $error',
      );
    }
  }
  if (failures.isNotEmpty) throw StateError(failures.join('\n'));
}

Future<void> _checkExistingRelease(
  Package package,
  String sha,
  String target, {
  String? workingDirectory,
  required Map<String, String> environment,
  required StringSink out,
}) async {
  final tag = _tag(package);
  final repository = environment['GITHUB_REPOSITORY']!;
  final endpoint =
      'repos/$repository/actions/workflows/release.yml/runs?event=push&head_sha=$target&per_page=100';
  final timer = Stopwatch()..start();
  String? url;
  Object? lastApiError;
  while (true) {
    if (await _isPublished(package)) {
      out.writeln('$tag at $target is published.');
      return;
    }
    try {
      final pages =
          jsonDecode(
                await _output(
                  'gh',
                  ['api', '--paginate', '--slurp', endpoint],
                  workingDirectory: workingDirectory,
                  environment: environment,
                ),
              )
              as List;
      lastApiError = null;
      final runs = pages.expand((page) => page['workflow_runs'] as List);
      final run = runs
          .where(
            (r) =>
                r['display_title'] == 'Publish $tag' &&
                r['head_sha'] == target &&
                r['head_repository']?['full_name'] == repository,
          )
          .firstOrNull;
      if (run != null) {
        url = run['html_url'] as String;
        if (run['status'] != 'completed') {
          out.writeln(
            '$tag at $target already has a ${run['status']} release: $url (main $sha)',
          );
          return;
        }
        if (run['conclusion'] != 'success') {
          throw StateError('Original release ${run['conclusion']}. Retry $url');
        }
      }
    } on ProcessException catch (error) {
      lastApiError = error;
    }
    if (timer.elapsed >= const Duration(minutes: 2)) {
      if (lastApiError != null) {
        throw StateError(
          'Failed to query release runs for $tag: $lastApiError',
        );
      }
      throw StateError(
        url == null
            ? 'No tag run appeared for $tag.'
            : 'Release $url finished but $tag is absent from pub.dev.',
      );
    }
    await Future<void>.delayed(const Duration(seconds: 10));
  }
}

/// Resolves the tagged checkout's release metadata before any tag is pushed.
Future<List<String>> releaseOutputs(
  Directory root,
  List<String> args, {
  Duration dependencyTimeout = const Duration(minutes: 25),
  Duration pollInterval = const Duration(seconds: 15),
}) async {
  final packages = await _packages(root);
  switch (args) {
    case ['pending-tags']:
      // Complete every lookup before emitting tags. A failed registry request
      // must not leave a partially tagged release.
      final pending = <String>[];
      for (final package in packages) {
        if (!await _isPublished(package)) pending.add(_tag(package));
      }
      return pending;
    case ['prepare', final tag]:
      final package = packages.singleWhere(
        (package) => _tag(package) == tag,
        orElse: () => throw StateError('No publishable manifest matches $tag.'),
      );
      final pending = !await _isPublished(package);
      if (pending) {
        await _waitForDependencies(package, dependencyTimeout, pollInterval);
      } else {
        stderr.writeln('$tag is already on pub.dev.');
      }
      return [
        'name=${package.name}',
        'directory=${package.pathRelativeToWorkspace}',
        'pending=$pending',
      ];
    default:
      throw ArgumentError('Expected pending-tags or prepare <package-tag>.');
  }
}

String _tag(Package package) => '${package.name}-v${package.version}';

Future<bool> _isPublished(Package package) async {
  final listing = await package.getPublishedPackage().timeout(
    const Duration(seconds: 30),
  );
  if (listing == null) {
    throw StateError('Publish the first version of ${package.name} manually.');
  }
  if (listing.name != package.name || listing.versions.isEmpty) {
    throw StateError('Invalid pub.dev version listing for ${package.name}.');
  }
  return listing.isVersionPublished(package.version);
}

Future<List<String>> _missingDependencies(Package package) async {
  final missing = <String>[];
  final dependencies = {
    ...package.pubspec.devDependencies,
    ...package.pubspec.dependencies,
  };
  for (final entry in dependencies.entries) {
    final sibling = package.allDependenciesInWorkspace[entry.key];
    final dependency = entry.value;
    if (sibling == null ||
        sibling.isPrivate ||
        dependency is! HostedDependency) {
      continue;
    }
    final published = await sibling.getPublishedPackage().timeout(
      const Duration(seconds: 30),
    );
    if (published != null &&
        published.versions.any((v) => dependency.version.allows(v.version))) {
      continue;
    }
    if (!dependency.version.allows(sibling.version)) {
      throw StateError(
        '${package.name} requires ${sibling.name} ${dependency.version}, '
        'which neither pub.dev nor the tagged workspace provides.',
      );
    }
    missing.add(_tag(sibling));
  }
  return missing;
}

Future<void> _waitForDependencies(
  Package package,
  Duration timeout,
  Duration interval,
) async {
  final elapsed = Stopwatch()..start();
  while (true) {
    final missing = await _missingDependencies(package);
    if (missing.isEmpty) return;
    if (elapsed.elapsed >= timeout) {
      throw StateError('Timed out waiting for pub.dev: ${missing.join(', ')}.');
    }
    stderr.writeln('Waiting for pub.dev: ${missing.join(', ')}');
    await Future<void>.delayed(interval);
  }
}

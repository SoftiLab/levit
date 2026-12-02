import 'dart:convert';
import 'dart:io';

import 'package:melos/melos.dart';
import 'package:pubspec_parse/pubspec_parse.dart';

/// Discovers release tags, pushes them, or prepares the package named by a tag.
Future<void> main(List<String> args) async {
  if (args.length == 1 && args.first == 'push-tags') {
    final tags = jsonDecode(Platform.environment['RELEASE_TAGS']!) as List;
    await _pushTags(tags.cast<String>());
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
      : [...lines, 'dart-version=${Platform.version.split(' ').first}'];
  File(
    output,
  ).writeAsStringSync('${outputs.join('\n')}\n', mode: FileMode.append);
}

Future<void> _pushTags(List<String> tags) async {
  var authenticated = false;
  for (final tag in tags) {
    final ref = 'refs/tags/$tag';
    final local = await Process.run('git', [
      'show-ref',
      '--verify',
      '--quiet',
      ref,
    ]);
    if (local.exitCode == 0) {
      stdout.writeln('Tag $tag already exists.');
      continue;
    }
    if (local.exitCode != 1) {
      throw StateError('Cannot read $ref: ${local.stderr}');
    }
    if (!authenticated) {
      if ((Platform.environment['GH_TOKEN'] ?? '').isEmpty) {
        throw StateError('Set the RELEASE_TAG_TOKEN repository secret.');
      }
      final auth = await Process.run('gh', [
        'auth',
        'setup-git',
        '--hostname',
        'github.com',
      ]);
      if (auth.exitCode != 0) {
        throw StateError('Git authentication failed: ${auth.stderr}');
      }
      authenticated = true;
    }
    final push = await Process.run('git', ['push', 'origin', 'HEAD:$ref']);
    if (push.exitCode != 0) {
      // A concurrent main run can claim the version between checkout and push.
      final remote = await Process.run('git', [
        'ls-remote',
        '--exit-code',
        '--refs',
        'origin',
        ref,
      ]);
      if (remote.exitCode != 0) {
        throw StateError(
          'Could not push $ref: ${push.stderr}\n${remote.stderr}',
        );
      }
    }
    stdout.writeln('Tag $tag is present on origin.');
  }
}

/// Resolves the tagged checkout's release metadata before any tag is pushed.
Future<List<String>> releaseOutputs(
  Directory root,
  List<String> args, {
  Duration dependencyTimeout = const Duration(minutes: 15),
  Duration pollInterval = const Duration(seconds: 15),
}) async {
  final config = await MelosWorkspaceConfig.fromWorkspaceRoot(root);
  final workspace = await Melos(config: config).createWorkspace();
  final packages = workspace.allPackages.values.where((p) => !p.isPrivate);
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

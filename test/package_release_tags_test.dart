import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../scripts/package_release.dart' as release;

void main() {
  late Directory workspace;
  late HttpServer registry;
  late Map<String, List<String>> versions;
  void Function(String)? onLookup;

  void manifest(
    String name,
    String version, {
    String fields = '',
    bool private = false,
  }) {
    final dir = Directory('${workspace.path}/packages/$name')
      ..createSync(recursive: true);
    File('${dir.path}/pubspec.yaml').writeAsStringSync(
      'name: $name\nversion: $version\n'
      'publish_to: ${private ? 'none' : 'http://127.0.0.1:${registry.port}'}\n'
      'environment:\n  sdk: ^3.10.0\n$fields',
    );
  }

  Future<List<String>> run(List<String> args) =>
      release.releaseOutputs(workspace, args, pollInterval: Duration.zero);

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('levit-release-test-');
    addTearDown(() => workspace.delete(recursive: true));
    registry = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => registry.close(force: true));
    onLookup = null;
    File(
      '${workspace.path}/melos.yaml',
    ).writeAsStringSync("name: workspace\npackages: ['packages/*']\n");
    manifest('base', '0.1.0');
    manifest('kit', '0.1.0', fields: 'dependencies:\n  base: ^0.1.0\n');
    manifest('demo', '1.0.0', private: true);
    versions = {
      'base': ['0.1.0'],
      'kit': ['0.1.0'],
    };
    registry.listen((request) async {
      request.response.persistentConnection = false;
      final name = request.uri.pathSegments.last;
      onLookup?.call(name);
      final available = versions[name];
      if (available == null) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        request.response.write(
          jsonEncode({
            'name': name,
            'versions': [
              for (final version in available) {'version': version},
            ],
          }),
        );
      }
      await request.response.close();
    });
  });

  test('only unpublished public package versions produce tags', () async {
    expect(await run(['pending-tags']), isEmpty);
    manifest('base', '0.1.1');
    expect(await run(['pending-tags']), ['base-v0.1.1']);
    manifest('kit', '0.1.1', fields: 'dependencies:\n  base: ^0.1.1\n');
    expect(await run(['pending-tags']), ['base-v0.1.1', 'kit-v0.1.1']);
    versions.remove('kit');
    await expectLater(run(['pending-tags']), throwsException);
  });

  test(
    'the tagged package must match its manifest and be unpublished',
    () async {
      await expectLater(run(['prepare', 'kit-v0.1.1']), throwsStateError);
      final existing = await run(['prepare', 'kit-v0.1.0']);
      expect(existing, contains('pending=false'));
      manifest('kit', '0.1.1');
      final next = await run(['prepare', 'kit-v0.1.1']);
      expect(next, ['name=kit', 'directory=packages/kit', 'pending=true']);
    },
  );

  test(
    'tag retries preserve the original commit and report its publish run',
    () async {
      final tools = await Directory.systemTemp.createTemp(
        'levit-tag-commands-',
      );
      addTearDown(() => tools.delete(recursive: true));
      final origin = '${tools.path}/origin.git';
      Future<String> git(List<String> args) async {
        final result = await Process.run(
          'git',
          args,
          workingDirectory: workspace.path,
        );
        expect(result.exitCode, 0, reason: result.stderr.toString());
        return (result.stdout as String).trim();
      }

      await git(['init', '--bare', origin]);
      await git(['init']);
      await git(['remote', 'add', 'origin', origin]);
      manifest('base', '0.1.1');
      Future<String> commit() async {
        await git(['add', 'packages', 'melos.yaml']);
        await git([
          '-c',
          'user.name=Test',
          '-c',
          'user.email=test@example.org',
          '-c',
          'commit.gpgSign=false',
          'commit',
          '-m',
          'Bump package',
        ]);
        return git(['rev-parse', 'HEAD']);
      }

      final original = await commit();
      final stub = File('${tools.path}/gh');
      await stub.writeAsString('#!/bin/sh\ncat "\$FAKE_RUNS"\n');
      await Process.run('chmod', ['+x', stub.path]);
      final runs = File('${tools.path}/runs.json');
      const tag = 'base-v0.1.1';
      const runUrl = 'https://example.org/actions/runs/1';
      Future<({int exitCode, String stdout, String stderr})> push(
        String sha,
        List<String> tags,
      ) async {
        final out = StringBuffer();
        try {
          await release.pushTags(
            tags,
            root: workspace,
            environment: {
              'GITHUB_SHA': sha,
              'GITHUB_REPOSITORY': 'org/repo',
              'RELEASE_TAG_TOKEN': 'local-fixture',
              'FAKE_RUNS': runs.path,
              'PATH': '${tools.path}:${Platform.environment['PATH']}',
            },
            out: out,
          );
          return (exitCode: 0, stdout: '$out', stderr: '');
        } catch (error) {
          return (exitCode: 1, stdout: '$out', stderr: '$error');
        }
      }

      final first = await push(original, [tag]);
      expect(first.exitCode, 0, reason: first.stderr.toString());
      Future<void> publishRun(String status, String? conclusion) =>
          runs.writeAsString(
            jsonEncode([
              {
                'workflow_runs': [
                  {
                    'display_title': 'Publish $tag',
                    'head_sha': original,
                    'head_repository': {'full_name': 'org/repo'},
                    'html_url': runUrl,
                    'status': status,
                    'conclusion': conclusion,
                  },
                ],
              },
            ]),
          );
      await publishRun('in_progress', null);
      final retry = await push(original, [tag]);
      expect(retry.exitCode, 0, reason: retry.stderr.toString());
      expect(retry.stdout, contains(runUrl));
      manifest('kit', '0.1.1');
      final next = await commit();
      await publishRun('completed', 'failure');
      final conflict = await push(next, [tag, 'kit-v0.1.1']);
      expect(conflict.exitCode, isNot(0));
      expect(
        conflict.stderr,
        allOf(contains(original), contains(next), contains(runUrl)),
      );
      expect(
        await git(['ls-remote', 'origin', 'refs/tags/$tag']),
        startsWith(original),
      );
      expect(
        await git(['ls-remote', 'origin', 'refs/tags/kit-v0.1.1']),
        startsWith(next),
      );
      versions['base']!.add('0.1.1');
      expect((await push(next, [tag])).exitCode, 0);
    },
    skip: Platform.isWindows ? 'Uses a POSIX gh fixture.' : false,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'publication waits for a missing sibling and names it on timeout',
    () async {
      manifest('base', '0.1.1');
      manifest('kit', '0.1.1', fields: 'dependencies:\n  base: ^0.1.1\n');
      const args = ['prepare', 'kit-v0.1.1'];
      await expectLater(
        release.releaseOutputs(
          workspace,
          args,
          dependencyTimeout: Duration.zero,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Timed out waiting for pub.dev: base-v0.1.1'),
          ),
        ),
      );
      var lookups = 0;
      onLookup = (name) {
        if (name == 'base' && ++lookups == 2) versions[name]!.add('0.1.1');
      };
      expect(await run(args), contains('pending=true'));
      expect(lookups, 2);
    },
  );
}

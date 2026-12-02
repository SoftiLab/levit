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

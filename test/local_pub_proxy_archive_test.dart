import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../scripts/local_pub_proxy.dart' as proxy;

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('levit_pub_proxy_test_');
  });

  tearDown(() => tempRoot.deleteSync(recursive: true));

  test(
    'collectPackageFiles excludes overrides and root build outputs while keeping devtools bundle',
    () {
      final pkgDir = Directory(p.join(tempRoot.path, 'pkg'))
        ..createSync(recursive: true);

      void write(String relPath, String contents) {
        final file = File(p.join(pkgDir.path, relPath));
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(contents);
      }

      write('pubspec.yaml', 'name: sample\nversion: 0.1.0\n');
      write('pubspec_overrides.yaml', 'dependency_overrides: {}\n');
      write('pubspec.lock', 'packages: {}\n');
      write(
        'analysis_options.yaml',
        'include: package:lints/recommended.yaml\n',
      );
      write('lib/sample.dart', 'int value() => 1;\n');
      write('build/temp.txt', 'ignored\n');
      write('.dart_tool/package_config.json', '{}');
      write('extension/devtools/build/main.dart.js', '// bundle\n');
      write('levit_devtools_extension/pubspec.yaml', 'name: ext\n');

      final files = proxy.collectPackageFiles(pkgDir);
      expect(
        files,
        unorderedEquals([
          'pubspec.yaml',
          'lib/sample.dart',
          'extension/devtools/build/main.dart.js',
        ]),
      );
    },
  );

  test(
    'loadWorkspaceArchives packages publishable workspace packages and strips overrides',
    () async {
      final publishable = Directory(
        p.join(tempRoot.path, 'packages/core/sample_pkg'),
      )..createSync(recursive: true);
      File(p.join(publishable.path, 'pubspec.yaml')).writeAsStringSync('''
name: sample_pkg
version: 0.1.0
resolution: workspace
dependency_overrides:
  other:
    path: ../other
environment:
  sdk: ^3.4.0
''');
      Directory(p.join(publishable.path, 'lib')).createSync(recursive: true);
      File(
        p.join(publishable.path, 'lib/sample_pkg.dart'),
      ).writeAsStringSync('int answer() => 42;\n');

      final privatePkg = Directory(
        p.join(tempRoot.path, 'packages/tools/private_pkg'),
      )..createSync(recursive: true);
      File(p.join(privatePkg.path, 'pubspec.yaml')).writeAsStringSync('''
name: private_pkg
version: 0.1.0
publish_to: none
''');

      final archives = await proxy.loadWorkspaceArchives(tempRoot);
      expect(archives.keys, ['sample_pkg']);

      final archive = archives['sample_pkg']!;
      expect(archive.version, '0.1.0');
      expect(archive.archiveBytes, isNotEmpty);
      expect(archive.archiveSha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(archive.pubspec.containsKey('dependency_overrides'), isFalse);
      expect(archive.pubspec.containsKey('resolution'), isFalse);
      expect(archive.pubspec['name'], 'sample_pkg');
    },
  );
}

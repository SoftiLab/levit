import 'dart:io';

import 'check_flutter_lints.dart';

/// Exercise root plugin configuration separately from the workspace analyzer.
Future<void> main() async {
  final root = Directory.current.path;
  String path(String package) =>
      "'${'$root/packages/$package'.replaceAll("'", "''")}'";
  const members = ['guardian', 'teacher', 'shared'];
  final workspace = await Directory.systemTemp.createTemp('levit-flutter-');
  try {
    await File('${workspace.path}/pubspec.yaml').writeAsString('''
name: lint_workspace
publish_to: none
environment:
  sdk: ^3.10.0
workspace: [${members.join(', ')}]
dev_dependencies:
  analyzer: 10.2.0
dependency_overrides:
  levit_flutter:
    path: ${path('kits/levit_flutter')}
  levit_dart:
    path: ${path('kits/levit_dart')}
  levit_flutter_core:
    path: ${path('core/levit_flutter_core')}
  levit_dart_core:
    path: ${path('core/levit_dart_core')}
  levit_scope:
    path: ${path('core/levit_scope')}
  levit_reactive:
    path: ${path('core/levit_reactive')}
''');
    await File('${workspace.path}/analysis_options.yaml').writeAsString('''
plugins:
  levit_lints:
    path: ${path('tools/levit_lints')}
    diagnostics:
      must_call_super_levit_lifecycle: true
''');
    for (final name in members) {
      final member = '${workspace.path}/$name';
      await Directory('$member/lib').create(recursive: true);
      await File('$member/pubspec.yaml').writeAsString('''
name: $name
publish_to: none
environment:
  sdk: ^3.10.0
resolution: workspace
dependencies:
  flutter:
    sdk: flutter
  levit_flutter: any
${name == 'shared' ? '' : '  shared: any'}
''');
      await File('$member/lib/$name.dart').writeAsString('''
import 'package:levit_flutter/levit_flutter.dart';

class Owner extends LevitController {
  @override
  void onInit() { super.onInit(); }
}
''');
    }
    final get = await Process.run(
      'flutter',
      ['pub', 'get'],
      workingDirectory: workspace.path,
      runInShell: Platform.isWindows,
    );
    if (get.exitCode != 0) throw StateError('${get.stdout}\n${get.stderr}');
    await checkFlutterLints(workspace, members);
  } finally {
    await workspace.delete(recursive: true);
  }
}

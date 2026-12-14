import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('the MCP test runs the investigation queries from the skill guide', () {
    final guide = File(
      'skills/levit/references/monitoring_and_mcp.md',
    ).readAsStringSync();
    final blocks = RegExp(r'```json\s+([\s\S]*?)```').allMatches(guide);
    final queries = [
      for (final block in blocks) ...jsonDecode(block[1]!) as List,
    ];
    final fixture = File(
      'packages/tools/levit_mcp/test/fixtures/investigation_queries.json',
    );
    expect(queries, isNotEmpty);
    expect(jsonDecode(fixture.readAsStringSync()), queries);
  });

  const fixture = 'test/fixtures/inspector_events.dart';
  for (final package in [
    'packages/core/levit_monitor',
    'packages/tools/levit_devtools',
    'packages/tools/levit_mcp',
  ]) {
    group(package, () {
      test('the local inspector events match the workspace fixture', () {
        expect(
          File('$package/$fixture').readAsBytesSync(),
          orderedEquals(File(fixture).readAsBytesSync()),
          reason:
              'Copy $fixture into $package/test/fixtures/ after editing it.',
        );
      });

      test('relative test imports resolve within the package', () {
        final root = Directory(package).absolute;
        final files = Directory('$package/test').listSync(recursive: true);
        for (final file in files.whereType<File>()) {
          if (!file.path.endsWith('.dart')) continue;
          final unit = parseString(content: file.readAsStringSync()).unit;
          for (final directive
              in unit.directives.whereType<ImportDirective>()) {
            for (final source in [
              directive.uri,
              for (final config in directive.configurations) config.uri,
            ]) {
              final uri = Uri.parse(source.stringValue!);
              if (uri.scheme == 'dart' || uri.scheme == 'package') continue;
              final target = file.absolute.uri.resolveUri(uri);
              final reason = '${file.path} imports $uri';
              expect(target.scheme, 'file', reason: reason);
              expect(
                p.isWithin(root.path, target.toFilePath()),
                isTrue,
                reason: reason,
              );
              expect(File.fromUri(target).existsSync(), isTrue, reason: reason);
            }
          }
        }
      });
    });
  }
}

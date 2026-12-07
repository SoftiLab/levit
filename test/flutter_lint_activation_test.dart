import 'dart:io';

import 'package:test/test.dart';

import '../scripts/check_flutter_lints.dart';

void main() {
  const members = ['app', 'shared'];
  late Directory root;
  List<File> probes() => root
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('probe.dart'))
      .toList();

  String diagnostic(
    File file, {
    String code = 'MUST_CALL_SUPER_LEVIT_LIFECYCLE',
  }) => 'INFO|STATIC_WARNING|$code|${file.path}|4|8|6|Missing super';

  setUp(() {
    root = Directory.systemTemp.createTempSync('lint-activation-');
    for (final member in members) {
      Directory('${root.path}/$member/lib').createSync(recursive: true);
    }
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('a file retry cannot mask missing directory diagnostics', () async {
    String? skipped;
    final retries = <String>[];
    await expectLater(
      checkFlutterLints(
        root,
        members,
        analyze: (_, target) async {
          if (target != '.') {
            retries.add(target);
            return ProcessResult(0, 2, diagnostic(File(target)), '');
          }
          final files = probes();
          skipped = files.last.path;
          return ProcessResult(
            0,
            2,
            [
              diagnostic(files.first),
              diagnostic(files.first),
              diagnostic(files.last, code: 'MUST_CALL_SUPER'),
            ].join('\n'),
            '',
          );
        },
      ),
      throwsStateError,
    );
    expect(retries, [skipped]);
    expect(probes(), isEmpty);
  });

  test('normal analysis must pass after every probe is removed', () async {
    var cleanRuns = 0;
    await expectLater(
      checkFlutterLints(
        root,
        members,
        analyze: (_, target) async {
          expect(target, '.');
          final files = probes();
          if (files.isEmpty) {
            cleanRuns++;
            return ProcessResult(0, 1, 'Unrelated lint', '');
          }
          return ProcessResult(0, 2, files.map(diagnostic).join('\n'), '');
        },
      ),
      throwsStateError,
    );
    expect(cleanRuns, 1);
  });
}

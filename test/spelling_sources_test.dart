import 'dart:io';

import 'package:test/test.dart';

import '../scripts/check_spelling.dart' as spelling;

void main() {
  test('spelling includes working edits and new files but skips build output '
      'and deleted files', () {
    final temp = Directory.systemTemp.createTempSync('levit-spelling-test-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final repo = Directory('${temp.path}/repo')..createSync();
    final work = Directory('${temp.path}/work')..createSync();
    void git(List<String> args) {
      final result = Process.runSync('git', args, workingDirectory: repo.path);
      expect(result.exitCode, 0, reason: result.stderr);
    }

    git(['init', '--quiet']);
    final tracked = File('${repo.path}/tracked.md')..writeAsStringSync('first');
    final removed = File('${repo.path}/removed.md')..createSync();
    git(['add', 'tracked.md', 'removed.md']);
    tracked.writeAsStringSync('edited');
    removed.deleteSync();
    File('${repo.path}/.gitignore').writeAsStringSync('build/\ntracked.md\n');
    File('${repo.path}/build/output.txt').createSync(recursive: true);
    File('${repo.path}/.github/new file.md').createSync(recursive: true);

    spelling.copySpellingSources(repo, work);

    expect(File('${work.path}/tracked.md').readAsStringSync(), 'edited');
    expect(File('${work.path}/removed.md').existsSync(), isFalse);
    expect(Directory('${work.path}/build').existsSync(), isFalse);
    expect(File('${work.path}/.github/new file.md').existsSync(), isTrue);
  });
}

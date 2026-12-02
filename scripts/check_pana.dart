import 'dart:convert';
import 'dart:io';

import 'local_pub_proxy.dart' show LocalPubProxy;

/// Scores a workspace package with Pana against the local package registry.
Future<void> main(List<String> args) async {
  final directory = args.single;
  final proxy = await LocalPubProxy.start(rootDir: Directory.current);
  try {
    final host = 'http://127.0.0.1:${proxy.port}';
    final process = await Process.start(
      Platform.resolvedExecutable,
      ['pub', 'global', 'run', 'pana', '--hosted-url=$host', '--json', '.'],
      workingDirectory: directory,
      environment: {'PUB_HOSTED_URL': host},
    );
    final reportText = process.stdout.transform(utf8.decoder).join();
    await stderr.addStream(process.stderr);
    final output = await reportText;
    final status = await process.exitCode;
    final temp = Platform.environment['RUNNER_TEMP'];
    if (temp != null) File('$temp/pana_output.json').writeAsStringSync(output);
    if (status != 0) {
      stderr.write(output);
      exitCode = status;
      return;
    }
    final report = jsonDecode(output) as Map<String, dynamic>;
    final scores = report['scores'] as Map<String, dynamic>;
    final granted = scores['grantedPoints'] as int;
    stdout.writeln('$directory: $granted / ${scores['maxPoints']}');
    if (granted < 160) {
      final sections = report['report']['sections'] as List;
      for (final section in sections) {
        if (section['grantedPoints'] < section['maxPoints']) {
          stderr.writeln(
            "[${section['grantedPoints']}/${section['maxPoints']}] "
            "${section['title']}\n${section['summary']}\n",
          );
        }
      }
      throw StateError('Pana score $granted is below 160.');
    }
  } finally {
    await proxy.close();
  }
}

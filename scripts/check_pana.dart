import 'dart:convert';
import 'dart:io';

import 'local_pub_proxy.dart' show LocalPubProxy;

/// Scores each requested package against one snapshot of the workspace registry.
Future<void> main(List<String> directories) async {
  if (directories.isEmpty) throw ArgumentError('Expected package directories.');
  final proxy = await LocalPubProxy.start(rootDir: Directory.current);
  try {
    final host = 'http://127.0.0.1:${proxy.port}';
    for (final directory in directories) {
      try {
        await _score(directory, host);
      } catch (error) {
        stderr.writeln('$directory: $error');
        exitCode = 1;
      }
    }
  } finally {
    await proxy.close();
  }
}

Future<void> _score(String directory, String host) async {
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
  if (temp != null) {
    final name = Directory(
      directory,
    ).absolute.uri.pathSegments.where((p) => p.isNotEmpty).last;
    File('$temp/pana_$name.json').writeAsStringSync(output);
  }
  if (status != 0) {
    stderr.write(output);
    throw ProcessException('pana', [directory], 'Pana failed', status);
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
}

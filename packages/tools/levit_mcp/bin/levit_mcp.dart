import 'dart:async';
import 'dart:io';

import 'package:dart_mcp/stdio.dart';
import 'package:levit_mcp/levit_mcp.dart';

Future<void> main(List<String> args) async {
  final LevitMcpConfig? config;
  try {
    config = LevitMcpConfig.parseArgs(args, environment: Platform.environment);
  } on FormatException catch (error) {
    stderr
      ..writeln('Error: ${error.message}')
      ..writeln()
      ..writeln(LevitMcpConfig.usage);
    exitCode = 64;
    return;
  }

  if (config == null) {
    stderr.writeln(LevitMcpConfig.usage);
    return;
  }

  // Listen before announcing the relay, so that an early signal still ends the
  // process in an orderly way.
  final stopRequested = Completer<void>();
  for (final signal in [
    ProcessSignal.sigint,
    if (!Platform.isWindows) ProcessSignal.sigterm,
  ]) {
    signal.watch().listen((_) {
      // A second signal does not wait for the shutdown.
      if (stopRequested.isCompleted) exit(1);
      stopRequested.complete();
    });
  }

  final LevitMcpServer server;
  try {
    server = await LevitMcpServer.start(
      config: config,
      channel: stdioChannel(input: stdin, output: stdout),
      logSink: stderr,
    );
  } on SocketException catch (error) {
    stderr
      ..writeln('Error: Cannot listen on 127.0.0.1:${config.port}.')
      ..writeln('${error.osError?.message ?? error.message}.')
      ..writeln(
        'If another levit_mcp is running, stop it or choose a different '
        '--port and connect your app to that port.',
      );
    await stderr.flush();
    exit(69);
  }

  await Future.any([server.done, stopRequested.future]);
  await server.close();
  // An open stdin or a producer that is slow to disconnect must not keep the
  // process alive.
  exit(0);
}

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:levit_monitor/levit_monitor.dart';
import 'package:test/test.dart';

/// The real `levit_mcp` executable, driven over its standard streams.
class _Server {
  _Server(this.process, this.errors, this._output);

  static Future<_Server> start(String entrypoint, {int port = 0}) async {
    final process = await Process.start(Platform.resolvedExecutable, [
      entrypoint,
      '--port',
      '$port',
      '--token',
      'process-token',
    ]);
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    Stream<String> lines(Stream<List<int>> bytes) =>
        bytes.transform(utf8.decoder).transform(const LineSplitter());
    return _Server(
      process,
      StreamIterator(lines(process.stderr)),
      StreamIterator(lines(process.stdout)),
    );
  }

  final Process process;
  final StreamIterator<String> errors;
  final StreamIterator<String> _output;

  Future<int> get port async {
    expect(await errors.moveNext(), isTrue);
    return int.parse(RegExp(r':(\d+)/ws').firstMatch(errors.current)![1]!);
  }

  Future<int> get exitCode =>
      process.exitCode.timeout(const Duration(seconds: 10));

  void send(Map<String, Object?> message) =>
      process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));

  Future<void> initialize() async {
    send({
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'process-test', 'version': '1'},
      },
    });
    expect(await _output.moveNext(), isTrue);
    send({'method': 'notifications/initialized'});
  }
}

Future<int> _statusOf(int port, String target) async {
  final socket = await Socket.connect('127.0.0.1', port);
  try {
    socket.write('GET $target HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n\r\n');
    final status = await utf8.decoder
        .bind(socket)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 5));
    return int.parse(status.split(' ')[1]);
  } finally {
    socket.destroy();
  }
}

void main() {
  late Directory compiledDir;
  late String entrypoint;

  setUpAll(() async {
    compiledDir = await Directory.systemTemp.createTemp('levit-mcp-bin-');
    entrypoint = '${compiledDir.path}/levit_mcp.dill';
    final compiled = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      'bin/levit_mcp.dart',
      '-o',
      entrypoint,
    ]);
    if (compiled.exitCode != 0) {
      throw StateError(
        'Failed to compile bin/levit_mcp.dart:\n${compiled.stdout}\n${compiled.stderr}',
      );
    }
  });

  tearDownAll(() async {
    await compiledDir.delete(recursive: true);
  });

  test(
    'invalid query encodings are refused without ending the process',
    () async {
      final server = await _Server.start(entrypoint);
      final port = await server.port;

      expect(await _statusOf(port, '/ws?token=%FF'), HttpStatus.badRequest);
      expect(
        await _statusOf(port, '/ws?token=process-token&appId=%FF'),
        HttpStatus.badRequest,
      );
      expect(await _statusOf(port, '/ws'), HttpStatus.unauthorized);

      await server.process.stdin.close();
      expect(await server.exitCode, 0);
    },
  );

  test(
    'closing the input before a client initializes ends the process',
    () async {
      final server = await _Server.start(entrypoint);
      await server.port;
      await server.process.stdin.close();
      expect(await server.exitCode, 0);
    },
  );

  test(
    'closing the input ends the process while an app is connected',
    () async {
      final server = await _Server.start(entrypoint);
      final port = await server.port;
      await server.initialize();
      final app = LevitWebSocketTransport.connect(
        'ws://127.0.0.1:$port/ws',
        token: 'process-token',
      );
      addTearDown(app.close);
      await app.onConnect.first.timeout(const Duration(seconds: 5));

      await server.process.stdin.close();
      expect(await server.exitCode, 0);
    },
  );

  for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    for (final initialized in [false, true]) {
      test('$signal ends the process and frees its port '
          '(initialized: $initialized)', () async {
        final server = await _Server.start(entrypoint);
        final port = await server.port;
        if (initialized) await server.initialize();

        server.process.kill(signal);
        expect(await server.exitCode, 0);
        final socket = await ServerSocket.bind('127.0.0.1', port);
        await socket.close();
      }, testOn: '!windows');
    }
  }

  test('a port that is in use is explained without a stack trace', () async {
    final occupied = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(occupied.close);
    final server = await _Server.start(entrypoint, port: occupied.port);

    expect(await server.exitCode, 69);
    final output = StringBuffer();
    while (await server.errors.moveNext()) {
      output.writeln(server.errors.current);
    }
    expect('$output', contains('127.0.0.1:${occupied.port}'));
    expect('$output', contains('--port'));
    expect('$output', isNot(contains('#0')));
  });
}

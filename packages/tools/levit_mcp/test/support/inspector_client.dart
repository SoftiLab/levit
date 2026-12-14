import 'dart:convert';

import 'package:dart_mcp/client.dart';
import 'package:levit_mcp/levit_mcp.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

Future<ServerConnection> connectInspector(LevitSessionStore store) async {
  final pipe = StreamChannelController<String>();
  final server = LevitMcpProtocolServer(pipe.local, store: store);
  final client = MCPClient(
    Implementation(name: 'test-client', version: '1.0.0'),
  );
  addTearDown(server.shutdown);
  addTearDown(client.shutdown);
  final connection = client.connectServer(pipe.foreign);
  await connection.initialize(
    InitializeRequest(
      protocolVersion: ProtocolVersion.latestSupported,
      capabilities: client.capabilities,
      clientInfo: client.implementation,
    ),
  );
  connection.notifyInitialized();
  await server.initialized;
  return connection;
}

Map<String, dynamic> decodeToolJson(CallToolResult result) {
  expect(result.isError, isNot(true));
  final text = (result.content.first as TextContent).text;
  final payload = Map<String, dynamic>.from(jsonDecode(text) as Map);
  expect(result.structuredContent, payload);
  return payload;
}

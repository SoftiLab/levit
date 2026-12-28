import 'dart:convert';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:nexus_studio_shared/shared.dart';
import 'package:nexus_studio_server/server_adapter.dart';

export 'server_adapter.dart';

/// Controller for the Nexus Studio server.
///
/// Manages websocket connections, synchronizes state between clients, and
/// maintains the authoritative [NexusEngine] state.
///
/// This controller demonstrates how Levit can be used in a backend environment,
/// sharing the same reactive logic and models as the Flutter client.
class ServerController extends LevitController {
  /// The shared game engine instance.
  final engine = Levit.find<NexusEngine>();

  /// Reactive tracking of connected clients.
  final clients = <WebSocketChannel>{}.lx;

  /// Computed property for logging/monitoring.
  late final clientCount = lxComputed(() => clients.length);

  /// Whether to auto-start the server on initialization.
  final bool autoStart;

  final ServerAdapter _adapter;

  /// Creates a server controller.
  ServerController({this.autoStart = true, ServerAdapter? adapter})
      : _adapter = adapter ?? ServerAdapter();

  @override
  void onInit() {
    super.onInit();
    if (autoStart) startServer();

    // Log when client count changes
    // This demonstrates reactive side-effects on the server
    own(
      clientCount.stream.listen((count) {
        print('📊 Connected Clients: $count');
      }),
    );

    // Demonstrate Isomorphic Reactivity:
    // The server reacts to changes in the shared engine model just like the client!
    own(
      engine.nodes.stream.listen((_) {
        print('📦 Server Node Count: ${engine.nodes.length}');
      }),
    );
  }

  /// Starts the WebSocket server.
  Future<void> startServer() async {
    seedData();

    final handler = webSocketHandler(handleConnection);

    final server = await _adapter.serve(handler, '0.0.0.0', 8080);
    print('--- Nexus Studio Server ---');
    print('Status: ONLINE');
    print('Address: ws://${server.address.host}:${server.port}');
    print('Pillars: Isomorphic, High Performance, Real-time');
  }

  /// Seeds initial data if the engine is empty.
  void seedData() {
    // Seed initial data if empty
    if (engine.nodes.isEmpty) {
      engine.addNode(
        NodeModel(
          id: '1',
          type: 'rect',
          pos: const Vec2(100, 100),
          sz: const Vec2(100, 100),
          col: 0xFF6366F1,
        ),
      );
      engine.addNode(
        NodeModel(
          id: '2',
          type: 'circle',
          pos: const Vec2(300, 200),
          sz: const Vec2(80, 80),
          col: 0xFFEC4899,
        ),
      );
    }
  }

  /// Handles a new WebSocket connection.
  void handleConnection(WebSocketChannel webSocket, String? protocol) {
    print('New collaborator joined');
    clients.add(webSocket);

    // Send snapshot
    final snapshot = {
      'type': 'snapshot',
      'nodes': engine.nodes.map((n) => n.toJson()).toList(),
    };
    webSocket.sink.add(jsonEncode(snapshot));

    // Listen for messages
    webSocket.stream.listen(
      (message) {
        processMessage(webSocket, message);
      },
      onDone: () {
        print('Collaborator left');
        clients.remove(webSocket);
      },
      onError: (e) {
        print('Error handling client: $e');
        clients.remove(webSocket);
      },
    );
  }

  /// Processes an incoming message from a client.
  ///
  /// *   [client]: The client sending the message.
  /// *   [message]: The JSON message string.
  void processMessage(WebSocketChannel client, dynamic message) {
    try {
      final data = jsonDecode(message as String);
      final String type = data['type'];
      final senderId = client.hashCode.toString();

      // We attach the sender ID so clients know who sent the update
      final packetMap = Map<String, dynamic>.from(data);
      packetMap['senderId'] = senderId;
      final packet = jsonEncode(packetMap);

      if (!applyNexusDocumentMessage(engine, Map<String, dynamic>.from(data)) &&
          type != 'presence_update') {
        return;
      }

      // 2. Broadcast to others
      // Using LxSet iteration
      for (final otherClient in clients) {
        if (otherClient != client) {
          otherClient.sink.add(packet);
        }
      }
    } catch (e) {
      print('Invalid message: $e');
    }
  }
}

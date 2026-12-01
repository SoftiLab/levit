import 'package:devtools_extensions/devtools_extensions.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

import 'src/client/devtools_client.dart';
import 'src/client/vm_service_client.dart';
import 'src/views/levit_devtools_screen.dart';

void main() {
  runApp(const DevToolsExtension(child: LevitDevToolsApp()));
}

/// Root widget hosted inside Flutter DevTools via [DevToolsExtension].
///
/// When [client] is omitted, mounts a dedicated [LScope] that owns and disposes
/// [VmServiceLevitClient] automatically. When [client] is provided by a test or
/// preview host, it is borrowed without taking ownership of its disposal.
class LevitDevToolsApp extends StatelessWidget {
  /// Optional client override for tests or standalone previews.
  final LevitDevToolsClient? client;

  const LevitDevToolsApp({super.key, this.client});

  @override
  Widget build(BuildContext context) {
    if (client != null) {
      return LevitDevToolsScreen(client: client);
    }
    return LScope.put<LevitDevToolsClient>(
      VmServiceLevitClient.new,
      name: 'levit_devtools_app',
      child: const LevitDevToolsScreen(),
    );
  }
}

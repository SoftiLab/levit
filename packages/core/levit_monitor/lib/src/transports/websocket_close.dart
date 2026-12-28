/// Internal description of WebSocket close codes the user can act on.
library;

/// Returns the error to report when a peer closed the socket with [code], or
/// `null` when reconnecting is all there is to do.
Object? webSocketRejection(int? code) => code == 1009
    ? StateError(
        'The Levit relay closed the connection because a message was too '
        'large (1009). Raise its limit, for example with '
        'levit_mcp --max-message-bytes.',
      )
    : null;

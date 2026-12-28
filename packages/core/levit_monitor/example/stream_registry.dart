import 'package:levit/levit.dart';

/// The controller owns one registry. Open children after initialization so
/// auto-linking does not also retain them until controller teardown.
class SelectionController extends LevitController {
  late final streams = own(StreamRegistry(() => ownerPath));
}

class StreamRegistry implements LevitDisposable {
  final String Function() _owner;
  final _children = <int, LxStream<int>>{};
  final _closing = <Future<void>>{};
  Future<void>? _disposed;

  StreamRegistry(this._owner);

  int get length => _children.length;

  LxStream<int> open(int key, Stream<int> Function() source) {
    if (_disposed != null) throw StateError('Registry closed');
    return _children.putIfAbsent(
        key,
        () => LxStream<int>.defer(
              source,
              name: 'selection',
              isSensitive: true,
              completionPolicy: LxStreamCompletionPolicy.retain,
            )..ownerId = _owner());
  }

  Future<void> evict(int key) async {
    final child = _children.remove(key);
    if (child == null) return;
    final done = child.dispose();
    _closing.add(done);
    try {
      await done;
    } finally {
      _closing.remove(done);
    }
  }

  @override
  Future<void> dispose() => _disposed ??= Future.microtask(() async {
        await Future.wait([
          ..._closing,
          for (final key in _children.keys.toList()) evict(key),
        ]);
      });
}

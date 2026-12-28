/// Internal, unstable insertion-ordered index for scope and task lifetimes.
///
/// A short lifetime often has just one binding or one running task. Store
/// that entry directly until a second key requires an ordered map. Keys must
/// have stable equality and hash codes. Finish iteration before mutating the
/// index, or take a snapshot before invoking application callbacks.
///
/// {@category SPI}
final class LsIndex<K extends Object, V extends Object> {
  K? _key;
  V? _value;
  Map<K, V>? _many;

  /// The current number of distinct keys.
  int get length => _many?.length ?? (_key == null ? 0 : 1);

  /// Whether no entries remain.
  bool get isEmpty => _key == null && _many == null;

  /// Whether at least one entry remains.
  bool get isNotEmpty => !isEmpty;

  /// Values in insertion order, valid until the next mutation.
  Iterable<V> get values =>
      _many?.values ?? [if (_value case final value?) value];

  /// Entries in insertion order, valid until the next mutation.
  Iterable<MapEntry<K, V>> get entries =>
      _many?.entries ?? [if (_key case final key?) MapEntry(key, _value!)];

  /// Copies the values before callbacks that may change this index.
  List<V> snapshot() =>
      _many?.values.toList(growable: false) ??
      [if (_value case final value?) value];

  /// Whether [key] currently has a value.
  bool containsKey(K key) => this[key] != null;

  /// Returns the current value or null for an absent key.
  V? operator [](Object? key) => _key == key ? _value : _many?[key];

  /// Inserts [key] or updates its value in place without changing order.
  void operator []=(K key, V value) {
    if (_many == null) {
      if (_key == null || _key == key) {
        _key ??= key;
        _value = value;
        return;
      }
      _many = {_key!: _value!};
      _key = null;
      _value = null;
    }
    _many![key] = value;
  }

  /// Removes [key] and returns its previous value, or null if absent.
  V? remove(Object? key) {
    final many = _many;
    if (many != null) {
      final previous = many.remove(key);
      // A burst of concurrent work should not penalize later serial work.
      if (many.isEmpty) _many = null;
      return previous;
    }
    if (_key != key) return null;
    final previous = _value;
    _key = null;
    _value = null;
    return previous;
  }

  /// Releases all entries. Safe to call repeatedly.
  void clear() {
    _key = null;
    _value = null;
    _many = null;
  }
}

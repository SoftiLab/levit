part of 'reactive_library.dart';

/// A reactive list that notifies observers on modification.
///
/// [LxList] implements [List] and intercepts all mutating operations
/// (`add`, `remove`, `sort`, etc.) to trigger reactive updates.
///
/// **Observation granularity:**
/// - Fine-grained reads: `[]`, `elementAt`, [entry], `first`, `last` (observes
///   both `length` and `length - 1`), `single`, `length`, `isEmpty`,
///   `isNotEmpty`, and `asMap()[i]`.
/// - Whole-list reads: `iterator`, `contains`, `forEach`, `map`, `where`,
///   `indexOf`, and other full-collection traversals.
///
/// After close, void mutations do nothing and [remove] returns false.
/// [removeAt] and [removeLast] throw [StateError].
///
/// **Ownership:** [LxList] borrows its elements—removing an element does not
/// close or dispose it. Passing `initial` to [LxList.new] wraps that list by
/// reference; use [LxList.from] or `.lx` to copy into a fresh backing list.
///
/// ```dart
/// final items = <String>[].lx;
///
/// // Adding an item triggers observers
/// items.add('active');
/// ```
///
/// {@category Reactive State}
class LxList<E> extends LxVar<List<E>>
    with _PreciseCollection<List<E>>, _CollectionWithEntries<List<E>, E>
    implements List<E> {
  /// Creates a reactive list.
  ///
  /// Wraps [initial] by reference if provided (mutations reflect in [initial]),
  /// otherwise creates an empty list. Use [LxList.from] to copy elements.
  LxList({List<E>? initial, String? name, bool isSensitive = false})
      : super(initial ?? <E>[], name: name, isSensitive: isSensitive);

  /// Creates an [LxList] containing all [elements].
  factory LxList.from(
    Iterable<E> elements, {
    String? name,
    bool isSensitive = false,
  }) {
    return LxList<E>(
      initial: List<E>.from(elements),
      name: name,
      isSensitive: isSensitive,
    );
  }

  @override
  bool get _standardAddresses => true;
  @override
  int get _count => _value.length;
  @override
  bool _existsAt(Object? index) => index is int && index >= 0 && index < _count;
  @override
  E? _valueAt(Object? index) =>
      index is int && index >= 0 && index < _count ? _value[index] : null;
  @override
  _Element _element(Object? index) =>
      index is int && index >= 0 && index < _count
          ? (exists: true, value: _value[index])
          : (exists: false, value: null);

  /// Observes a position, including a position beyond the current length.
  ///
  /// Throws a [RangeError] if [index] is negative.
  LxListEntry<E> entry(int index) {
    RangeError.checkNotNegative(index, 'index');
    return LxListEntry._(this, index);
  }

  @override
  int get length {
    _observe(_ReadKind.length);
    return _count;
  }

  @override
  set length(int newLength) {
    mutate((list) => list.length = newLength);
  }

  @override
  E operator [](int index) {
    _observe(_ReadKind.element, index);
    return _value[index];
  }

  @override
  void operator []=(int index, E element) {
    if (isDisposed) return;
    _value[index] = element;
    _changed(address: index, single: true);
  }

  // Explicit range writes also invalidate equal-valued positions. On failure
  // compare actual snapshots: a backing list may already have changed.
  V _rangeEdit<V>(
    int start,
    int Function(int before, int after) end,
    V Function(List<E>) edit,
  ) {
    if (isDisposed) throw StateError('Collection is closed.');
    final before = _count;
    final V result;
    try {
      result = edit(_value);
    } catch (_) {
      _changed();
      rethrow;
    }
    final stop = end(before, _count);
    // An edit affecting one position can use the indexed channel lookup even
    // when many unrelated rows are observed. Length and membership still run.
    if (stop == start + 1) {
      _changed(address: start, single: true);
    } else {
      _changed(listRange: (start, stop));
    }
    return result;
  }

  @override
  void add(E element) {
    if (isDisposed) return;
    final index = _count;
    _value.add(element);
    _changed(address: index, single: true);
  }

  @override
  void addAll(Iterable<E> iterable) {
    mutate((list) => list.addAll(iterable));
  }

  @override
  bool remove(Object? element) {
    if (isDisposed) return false;
    final count = _count;
    final index = !_hasChannels ? -1 : _value.indexWhere((v) => v == element);
    final removed = _value.remove(element);
    if (removed) {
      _changed(written: (key) => key is int && key >= index && key < count);
    }
    return removed;
  }

  @override
  E removeAt(int index) {
    return _rangeEdit(index, max, (list) => list.removeAt(index));
  }

  @override
  void removeWhere(bool Function(E element) test) {
    mutate((list) => list.removeWhere(test));
  }

  @override
  void retainWhere(bool Function(E element) test) {
    mutate((list) => list.retainWhere(test));
  }

  @override
  void clear() {
    if (isDisposed) return;
    mutate((list) => list.clear());
  }

  @override
  void insert(int index, E element) {
    if (isDisposed) return;
    _rangeEdit(index, max, (list) => list.insert(index, element));
  }

  @override
  void insertAll(int index, Iterable<E> iterable) {
    if (isDisposed) return;
    _rangeEdit(
      index,
      (a, b) => a == b ? index : b,
      (list) => list.insertAll(index, iterable),
    );
  }

  @override
  void sort([int Function(E a, E b)? compare]) {
    mutate((list) => list.sort(compare));
  }

  @override
  void shuffle([Random? random]) {
    mutate((list) => list.shuffle(random));
  }

  @override
  E removeLast() {
    if (isDisposed) throw StateError('Collection is closed.');
    final index = _count - 1;
    final result = _value.removeLast();
    _changed(address: index, single: true);
    return result;
  }

  @override
  void setAll(int index, Iterable<E> iterable) {
    if (isDisposed) return;
    if (iterable is List<E>) {
      final end = index + iterable.length;
      _rangeEdit(index, (_, __) => end, (list) => list.setAll(index, iterable));
      return;
    }
    var written = 0;
    _rangeEdit(
      index,
      (_, __) => index + written,
      (list) => list.setAll(
        index,
        iterable.map((item) {
          written++;
          return item;
        }),
      ),
    );
  }

  @override
  void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]) {
    if (isDisposed) return;
    _rangeEdit(
      start,
      (_, __) => end,
      (list) => list.setRange(start, end, iterable, skipCount),
    );
  }

  @override
  void removeRange(int start, int end) {
    if (isDisposed) return;
    _rangeEdit(
      start,
      (a, b) => a == b ? start : a,
      (list) => list.removeRange(start, end),
    );
  }

  @override
  void fillRange(int start, int end, [E? fill]) {
    if (isDisposed) return;
    _rangeEdit(
      start,
      (_, __) => end,
      (list) => list.fillRange(start, end, fill),
    );
  }

  @override
  void replaceRange(int start, int end, Iterable<E> newContents) {
    if (isDisposed) return;
    _rangeEdit(
      start,
      (a, b) => a == b ? end : max(a, b),
      (list) => list.replaceRange(start, end, newContents),
    );
  }

  @override
  E get first {
    _observe(_ReadKind.element, 0);
    return _value.first;
  }

  @override
  set first(E element) {
    if (isDisposed) return;
    _value.first = element;
    _changed(address: 0, single: true);
  }

  @override
  E get last {
    final n = length;
    if (n > 0) _observe(_ReadKind.element, n - 1);
    return _value.last;
  }

  @override
  set last(E element) {
    if (isDisposed) return;
    _value.last = element;
    _changed(address: _count - 1, single: true);
  }

  @override
  bool get isEmpty {
    _observe(_ReadKind.empty);
    return _value.isEmpty;
  }

  @override
  bool get isNotEmpty => !isEmpty;

  @override
  Iterator<E> get iterator => value.iterator;

  @override
  E get single {
    if (length == 1) return this[0];
    return _value.single;
  }

  @override
  Iterable<E> get reversed => _CollectionIterable(() => value.reversed);

  @override
  bool contains(Object? element) => value.contains(element);

  @override
  E elementAt(int index) => this[index];

  @override
  bool every(bool Function(E element) test) => value.every(test);

  @override
  bool any(bool Function(E element) test) => value.any(test);

  @override
  E firstWhere(bool Function(E element) test, {E Function()? orElse}) =>
      value.firstWhere(test, orElse: orElse);

  @override
  E lastWhere(bool Function(E element) test, {E Function()? orElse}) =>
      value.lastWhere(test, orElse: orElse);

  @override
  E singleWhere(bool Function(E element) test, {E Function()? orElse}) =>
      value.singleWhere(test, orElse: orElse);

  @override
  int indexOf(E element, [int start = 0]) => value.indexOf(element, start);

  @override
  int lastIndexOf(E element, [int? start]) => value.lastIndexOf(element, start);

  @override
  int indexWhere(bool Function(E element) test, [int start = 0]) =>
      value.indexWhere(test, start);

  @override
  int lastIndexWhere(bool Function(E element) test, [int? start]) =>
      value.lastIndexWhere(test, start);

  @override
  E reduce(E Function(E value, E element) combine) => value.reduce(combine);

  @override
  T fold<T>(T initialValue, T Function(T previousValue, E element) combine) =>
      value.fold(initialValue, combine);

  @override
  Iterable<E> where(bool Function(E element) test) =>
      _CollectionIterable(() => value.where(test));

  @override
  Iterable<T> whereType<T>() => _CollectionIterable(() => value.whereType<T>());

  @override
  Iterable<T> map<T>(T Function(E e) f) =>
      _CollectionIterable(() => value.map(f));

  @override
  Iterable<T> expand<T>(Iterable<T> Function(E element) f) =>
      _CollectionIterable(() => value.expand(f));

  @override
  void forEach(void Function(E element) f) => value.forEach(f);

  @override
  String join([String separator = '']) => value.join(separator);

  @override
  Iterable<E> skip(int count) => _CollectionIterable(() => value.skip(count));

  @override
  Iterable<E> skipWhile(bool Function(E value) test) =>
      _CollectionIterable(() => value.skipWhile(test));

  @override
  Iterable<E> take(int count) => _CollectionIterable(() => value.take(count));

  @override
  Iterable<E> takeWhile(bool Function(E value) test) =>
      _CollectionIterable(() => value.takeWhile(test));

  @override
  List<E> toList({bool growable = true}) => value.toList(growable: growable);

  @override
  Set<E> toSet() => value.toSet();

  @override
  Iterable<E> followedBy(Iterable<E> other) =>
      _CollectionIterable(() => value.followedBy(other));

  @override
  Map<int, E> asMap() => _ListIndexMap(this);

  @override
  List<E> operator +(List<E> other) => value + other;

  @override
  List<E> sublist(int start, [int? end]) => value.sublist(start, end);

  @override
  Iterable<E> getRange(int start, int end) {
    RangeError.checkValidRange(start, end, _count);
    return _CollectionIterable(() => value.getRange(start, end));
  }

  @override
  List<R> cast<R>() => List.castFrom<E, R>(this);

  /// Replaces all current elements with [elements] in a single notification.
  ///
  /// No-ops if [elements] is identical to `this` or the current backing list.
  void assign(Iterable<E> elements) {
    if (isDisposed) return;
    if (identical(elements, this) || identical(elements, _value)) return;
    final copy = List<E>.of(elements);
    mutate(
      (list) => list
        ..clear()
        ..addAll(copy),
    );
  }

  /// Replaces the list with a single [element].
  void assignOne(E element) {
    mutate(
      (list) => list
        ..clear()
        ..add(element),
    );
  }
}

class _ListIndexMap<E> extends UnmodifiableMapBase<int, E> {
  final LxList<E> list;
  _ListIndexMap(this.list);
  @override
  E? operator [](Object? key) {
    if (key is! int || key < 0) return null;
    list._observe(_ReadKind.element, key);
    return key < list._count ? list._value[key] : null;
  }

  @override
  Iterable<int> get keys =>
      _CollectionIterable(() => Iterable<int>.generate(list.length));
}

/// A reactive map that notifies observers on modification.
///
/// [LxMap] implements [Map] and intercepts all mutating operations
/// (`operator []=`, `remove`, `clear`, etc.) to trigger reactive updates.
///
/// **Observation granularity:**
/// - Fine-grained reads: `[]`, `containsKey`, `length`, `isEmpty`,
///   `isNotEmpty`, `keys`, and [entry].
/// - Whole-map reads: `values`, `entries`, `containsValue`, `forEach`, and
///   `map`.
///
/// After close, void mutations do nothing and [remove] returns null.
/// [update] and [putIfAbsent] throw [StateError] before invoking user code.
///
/// **Ownership:** [LxMap] borrows its values—removing an entry does not close
/// or dispose it. Passing `initial` to [LxMap.new] wraps that map by reference
/// (and uses conservative address equality checks for custom-equality backing
/// maps); use [LxMap.from] or `.lx` to copy into a standard backing map.
///
/// ```dart
/// final settings = {'theme': 'dark'}.lx;
///
/// // Update triggers observers
/// settings['theme'] = 'light';
/// ```
///
/// {@category Reactive State}
class LxMap<K, V> extends _KeyedCollection<Map<K, V>>
    with _CollectionWithEntries<Map<K, V>, V>
    implements Map<K, V> {
  /// Creates a reactive map.
  ///
  /// Wraps [initial] by reference if provided, otherwise creates an empty map.
  LxMap({Map<K, V>? initial, String? name, bool isSensitive = false})
      : super(
          initial ?? <K, V>{},
          defaultBacking: initial == null,
          name: name,
          isSensitive: isSensitive,
        );

  /// Copies entries before initialization observers run. Keys and values
  /// are borrowed. Defaults to unnamed and visible.
  LxMap.from(
    Map<K, V> other, {
    String? name,
    bool isSensitive = false,
  }) : this._standard(Map<K, V>.of(other),
            name: name, isSensitive: isSensitive);

  LxMap._standard(
    Map<K, V> initial, {
    String? name,
    bool isSensitive = false,
  }) : super(
          initial,
          defaultBacking: true,
          name: name,
          isSensitive: isSensitive,
        );

  @override
  int get _count => _value.length;
  Iterable<Object?> get _orderedKeys => _value.keys;
  @override
  bool _existsAt(Object? key) => _value.containsKey(key);
  @override
  V? _valueAt(Object? key) => _value[key];

  /// Observes one key without owning its value.
  LxMapEntry<V> entry(K key) => LxMapEntry._(this, key);

  @override
  V? operator [](Object? key) {
    _observe(_ReadKind.element, key);
    return _value[key];
  }

  @override
  void operator []=(K key, V val) {
    if (isDisposed) return;
    _value[key] = val;
    _changed(address: key, single: true);
  }

  @override
  void addAll(Map<K, V> other) {
    if (!isDisposed) addEntries(other.entries);
  }

  @override
  void addEntries(Iterable<MapEntry<K, V>> entries) {
    if (isDisposed) return;
    final touched = !_hasChannels
        ? null
        : (_standardAddresses ? <Object?>{} : Set<Object?>.identity());
    try {
      for (final item in entries) {
        _value[item.key] = item.value;
        touched?.add(item.key);
      }
    } finally {
      _changed(written: touched?.contains);
    }
  }

  @override
  V? remove(Object? key) {
    if (isDisposed) return null;
    if (!_value.containsKey(key)) return null;
    final old = _value.remove(key);
    _changed(address: key, single: true);
    return old;
  }

  @override
  void removeWhere(bool Function(K, V) test) =>
      mutate((m) => m.removeWhere(test));
  @override
  void clear() {
    if (isDisposed) return;
    if (_value.isEmpty) return;
    _value.clear();
    _changed();
  }

  @override
  V update(K key, V Function(V) update, {V Function()? ifAbsent}) {
    if (isDisposed) throw StateError('Collection is closed.');
    final result = _value.update(key, update, ifAbsent: ifAbsent);
    _changed(address: key, single: true);
    return result;
  }

  @override
  void updateAll(V Function(K, V) update) {
    if (isDisposed) return;
    final touched = !_hasChannels
        ? null
        : (_standardAddresses ? <Object?>{} : Set<Object?>.identity());
    try {
      _value.updateAll((key, old) {
        final next = update(key, old);
        touched?.add(key);
        return next;
      });
    } finally {
      _changed(written: touched?.contains);
    }
  }

  @override
  V putIfAbsent(K key, V Function() ifAbsent) {
    if (isDisposed) throw StateError('Collection is closed.');
    final hadKey = _value.containsKey(key);
    final result = _value.putIfAbsent(key, ifAbsent);
    if (!hadKey) _changed(address: key, single: true);
    return result;
  }

  @override
  bool containsKey(Object? key) {
    _observe(_ReadKind.membership, key);
    return _value.containsKey(key);
  }

  @override
  bool containsValue(Object? value) => this.value.containsValue(value);
  @override
  int get length {
    _observe(_ReadKind.length);
    return _count;
  }

  @override
  bool get isEmpty {
    _observe(_ReadKind.empty);
    return _value.isEmpty;
  }

  @override
  bool get isNotEmpty => !isEmpty;
  @override
  Iterable<K> get keys {
    _observe(_ReadKind.keys);
    return _CollectionIterable(() {
      _observe(_ReadKind.keys);
      return _value.keys;
    });
  }

  @override
  Iterable<V> get values {
    value;
    return _CollectionIterable(() => value.values);
  }

  @override
  Iterable<MapEntry<K, V>> get entries {
    value;
    return _CollectionIterable(() => value.entries);
  }

  @override
  void forEach(void Function(K, V) action) => value.forEach(action);
  @override
  Map<K2, V2> map<K2, V2>(MapEntry<K2, V2> Function(K, V) transform) =>
      value.map(transform);
  @override
  Map<RK, RV> cast<RK, RV>() => Map.castFrom<K, V, RK, RV>(this);

  /// Replaces all entries as one mutation, using the destination's key
  /// equality even when [other] is a view of the current backing map.
  ///
  /// No-ops if [other] is identical to `this` or the current backing map.
  void assign(Map<K, V> other) {
    if (isDisposed) return;
    if (identical(other, this) || identical(other, _value)) return;
    // [other] can be a view of this map, which clearing would empty.
    // Preserve distinct keys until the destination applies its own equality.
    final copy = other.entries.toList(growable: false);
    mutate(
      (m) => m
        ..clear()
        ..addEntries(copy),
    );
  }
}

/// A reactive set that notifies observers on modification.
///
/// **Observation granularity:** Only [contains] is fine-grained (observing
/// membership of the queried element). Unlike [LxList] and [LxMap], reading
/// `length`, `isEmpty`, `isNotEmpty`, `first`, `last`, `lookup`, or iterating
/// the set observes the whole set. Lazy iterables and [cast] views follow the
/// current backing set when [value] is replaced.
///
/// After close, void mutations do nothing and boolean mutations return false.
///
/// **Ownership:** [LxSet] borrows its elements—removing an element does not
/// close or dispose it. Passing `initial` to [LxSet.new] wraps that set by
/// reference; use [LxSet.from] or `.lx` to copy into a standard backing set.
///
/// ```dart
/// final selected = <String>{}.lx;
/// final hasAlpha = LxComputed(() => selected.contains('alpha'));
/// selected.add('beta'); // hasAlpha does not recompute
/// selected.add('alpha'); // hasAlpha recomputes to true
/// ```
///
/// {@category Reactive State}
class LxSet<E> extends _KeyedCollection<Set<E>> implements Set<E> {
  /// Creates a reactive set.
  ///
  /// Wraps [initial] by reference if provided, otherwise creates an empty set.
  LxSet({Set<E>? initial, String? name, bool isSensitive = false})
      : super(
          initial ?? <E>{},
          defaultBacking: initial == null,
          name: name,
          isSensitive: isSensitive,
        );

  /// Creates an [LxSet] from an existing [Iterable].
  LxSet.from(
    Iterable<E> elements, {
    String? name,
    bool isSensitive = false,
  }) : super(
          Set<E>.from(elements),
          defaultBacking: true,
          name: name,
          isSensitive: isSensitive,
        );

  @override
  bool _sample(_ReadKind kind, Object? element) {
    assert(kind == _ReadKind.membership);
    return _value.contains(element);
  }

  @override
  bool add(E value) {
    if (isDisposed) return false;
    final result = _value.add(value);
    if (result) _changed(address: value, single: true);
    return result;
  }

  @override
  void addAll(Iterable<E> elements) => mutate((set) => set.addAll(elements));

  @override
  bool remove(Object? value) {
    if (isDisposed) return false;
    final result = _value.remove(value);
    if (result) _changed(address: value, single: true);
    return result;
  }

  @override
  void removeWhere(bool Function(E) test) =>
      mutate((set) => set.removeWhere(test));

  @override
  void retainWhere(bool Function(E) test) =>
      mutate((set) => set.retainWhere(test));

  @override
  void removeAll(Iterable<Object?> elements) =>
      mutate((set) => set.removeAll(elements));

  @override
  void retainAll(Iterable<Object?> elements) =>
      mutate((set) => set.retainAll(elements));

  @override
  void clear() {
    if (isDisposed) return;
    _value.clear();
    _changed();
  }

  @override
  bool contains(Object? value) {
    _observe(_ReadKind.membership, value);
    return _value.contains(value);
  }

  @override
  bool containsAll(Iterable<Object?> other) => value.containsAll(other);

  @override
  Set<E> intersection(Set<Object?> other) => value.intersection(other);

  @override
  Set<E> union(Set<E> other) => value.union(other);

  @override
  Set<E> difference(Set<Object?> other) => value.difference(other);

  @override
  E? lookup(Object? object) => value.lookup(object);

  @override
  Iterator<E> get iterator => value.iterator;

  @override
  int get length => value.length;

  @override
  bool get isEmpty => value.isEmpty;

  @override
  bool get isNotEmpty => value.isNotEmpty;

  @override
  E get first => value.first;

  @override
  E get last => value.last;

  @override
  E get single => value.single;

  // Observe both creation and iteration of a retained view.
  Iterable<E> get _iterableView {
    value;
    return UnmodifiableSetView<E>(this);
  }

  @override
  Iterable<E> where(bool Function(E) test) => _iterableView.where(test);

  @override
  Iterable<T> whereType<T>() => _iterableView.whereType<T>();

  @override
  Iterable<T> map<T>(T Function(E) f) => _iterableView.map(f);

  @override
  Iterable<T> expand<T>(Iterable<T> Function(E) f) => _iterableView.expand(f);

  @override
  void forEach(void Function(E) f) => value.forEach(f);

  @override
  String join([String separator = '']) => value.join(separator);

  @override
  Iterable<E> skip(int count) => _iterableView.skip(count);

  @override
  Iterable<E> skipWhile(bool Function(E) test) => _iterableView.skipWhile(test);

  @override
  Iterable<E> take(int count) => _iterableView.take(count);

  @override
  Iterable<E> takeWhile(bool Function(E) test) => _iterableView.takeWhile(test);

  @override
  List<E> toList({bool growable = true}) => value.toList(growable: growable);

  @override
  Set<E> toSet() => value.toSet();

  @override
  bool any(bool Function(E) test) => value.any(test);

  @override
  bool every(bool Function(E) test) => value.every(test);

  @override
  T fold<T>(T initialValue, T Function(T, E) combine) =>
      value.fold(initialValue, combine);

  @override
  E reduce(E Function(E, E) combine) => value.reduce(combine);

  @override
  E elementAt(int index) => value.elementAt(index);

  @override
  E firstWhere(bool Function(E) test, {E Function()? orElse}) =>
      value.firstWhere(test, orElse: orElse);

  @override
  E lastWhere(bool Function(E) test, {E Function()? orElse}) =>
      value.lastWhere(test, orElse: orElse);

  @override
  E singleWhere(bool Function(E) test, {E Function()? orElse}) =>
      value.singleWhere(test, orElse: orElse);

  @override
  Iterable<E> followedBy(Iterable<E> other) => _iterableView.followedBy(other);

  @override
  Set<R> cast<R>() => Set.castFrom<E, R>(this, newSet: _emptyCastSet);

  // The SDK cast view requests a fresh set for toSet and set algebra.
  // Preserve the backing's cast semantics, including identity and ordering.
  Set<R> _emptyCastSet<R>() =>
      _standardAddresses ? <R>{} : _value.difference(_value).cast<R>().toSet();

  /// Replaces all elements with [elements] in a single notification.
  ///
  /// No-ops if [elements] is identical to `this` or the current backing set.
  void assign(Iterable<E> elements) {
    if (isDisposed) return;
    if (identical(elements, this) || identical(elements, _value)) return;
    final copy = List<E>.of(elements);
    mutate(
      (set) => set
        ..clear()
        ..addAll(copy),
    );
  }

  /// Replaces the set with a single [element].
  void assignOne(E element) {
    mutate(
      (set) => set
        ..clear()
        ..add(element),
    );
  }
}

/// Helper extensions for creating reactive collections.
///
/// {@category Reactive State}
extension LxListExtension<E> on List<E> {
  /// Converts this list into a reactive [LxList].
  LxList<E> get lx => LxList<E>.from(this);
}

/// Helper extensions for creating reactive maps.
///
/// {@category Reactive State}
extension LxMapExtension<K, V> on Map<K, V> {
  /// Converts this map into a reactive [LxMap].
  LxMap<K, V> get lx => LxMap<K, V>.from(this);
}

/// Helper extensions for creating reactive sets.
///
/// {@category Reactive State}
extension LxSetExtension<E> on Set<E> {
  /// Converts this set into a reactive [LxSet].
  LxSet<E> get lx => LxSet<E>.from(this);
}

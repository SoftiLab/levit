part of 'dart_core_library.dart';

final class _CaptureState {
  _CaptureState(this.ownerId, [this.localCapture, this.releasableCapture]);
  final String? ownerId;
  // Local captures and store builders defer to explicit `own()` ownership.
  final List<LxReactive>? localCapture;
  final List<LxReactive>? releasableCapture;
  bool active = true;
}

/// Internal scope for capturing reactive objects creation.
///
/// Uses [Zone] values to intercept [LxReactive] objects initialized within
/// its callback context.
class _AutoLinkScope {
  static int _activeCaptureScopes = 0;

  static final Object _captureKey = Object();
  static final Object _captureStateKey = Object();

  /// The Zone key used to store the capture list.
  static Object get captureKey => _captureKey;

  static R runCaptured<R>(
    R Function() builder,
    void Function(List<LxReactive> captured, dynamic result) processor, {
    String? ownerId,
    void Function(Future<void> operation)? onSettled,
    List<LxReactive>? localCapture,
    bool releasable = false,
  }) {
    R core() {
      if (_activeCaptureScopes == 0 && !LxSpi.hasInitMiddlewares) {
        final result = builder();
        if (result is Future && onSettled != null) {
          onSettled(
            result.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
          );
        }
        return result;
      }

      // A nested registration owns its allocations even when another owner's
      // builder is the first caller to resolve it.
      final captured = localCapture ?? <LxReactive>[];
      final inheritedOwnerId = ownerId ??
          (Zone.current[_captureStateKey] as _CaptureState?)?.ownerId;
      final state = _CaptureState(
        inheritedOwnerId,
        localCapture,
        releasable ? captured : null,
      );

      _activeCaptureScopes++;
      try {
        final R result = runZoned(
          builder,
          zoneValues:
              LsSpi.zoneValues(_captureKey, captured, _captureStateKey, state),
        );

        if (result is Future) {
          final processing = result.then<void>(
            (resolvedResult) {
              // A local builder must be synchronous, even when a Future
              // implementation calls its continuations synchronously.
              if (localCapture != null) return _disposeCaptured(captured);
              processor(captured, resolvedResult);
            },
            onError: (Object _, StackTrace __) async {
              await _disposeCaptured(captured);
            },
          ).whenComplete(() {
            state.active = false;
            _activeCaptureScopes--;
          });
          if (onSettled != null) {
            onSettled(processing);
          } else {
            unawaited(
              processing.catchError((Object error, StackTrace stack) {
                Zone.current.handleUncaughtError(error, stack);
              }),
            );
          }
        } else {
          state.active = false;
          processor(captured, result);
          _activeCaptureScopes--;
        }

        return result;
      } catch (e) {
        state.active = false;
        final cleanup = _disposeCaptured(captured);
        if (onSettled != null) {
          onSettled(cleanup);
        } else {
          unawaited(cleanup);
        }
        _activeCaptureScopes--;
        rethrow;
      }
    }

    if (ownerId != null) {
      return LxSpi.runWithOwner(ownerId, core);
    }
    return core();
  }

  static Future<void> _disposeCaptured(List<LxReactive> captured) async {
    final failures = <LevitDisposalFailure>[];
    for (final reactive in captured.reversed) {
      try {
        await reactive.dispose();
      } catch (error, stackTrace) {
        failures.add(
          LevitDisposalFailure(
            resource: reactive,
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
    }
    if (failures.isNotEmpty) throw LevitDisposalException.aggregate(failures);
  }

  static S Function() _createCaptureHook<S>(
    S Function() builder,
    String key,
    LevitDependency info,
  ) {
    return () => _AutoLinkScope.runCaptured(
          builder,
          (captured, instance) => _processInstance(instance, captured),
          ownerId: key,
          onSettled: info.trackInitialization,
        );
  }

  static void Function() _createCaptureHookInit<S>(
    void Function() onInit,
    String key,
    S instance,
    LevitDependency info,
  ) {
    return () {
      // Controllers use live capture so async onInit allocations are linked immediately.
      List<LxReactive> captured;
      if (instance is LevitController) {
        captured = _LiveCaptureList(instance);
      } else {
        captured = <LxReactive>[];
      }

      _AutoLinkScope._activeCaptureScopes++;
      final state = _CaptureState(key);
      try {
        // `onInit` may return `Future` despite the static `void` signature.
        final zoneValues =
            LsSpi.zoneValues(_captureKey, captured, _captureStateKey, state);
        final dynamic result = LxSpi.runWithOwner(
          key,
          () => instance is LevitController
              ? instance._runInitialization(
                  () => (onInit as dynamic)(),
                  zoneValues: zoneValues,
                )
              : runZoned(() => (onInit as dynamic)(), zoneValues: zoneValues),
        );

        if (result is Future) {
          final initialization = result.whenComplete(() {
            state.active = false;
            _AutoLinkScope._activeCaptureScopes--;
          }).then<void>((_) {});
          if (instance is LevitController) {
            instance._trackCapturedInitialization(initialization);
            info.trackInitialization(
              initialization.then<void>(
                (_) {},
                onError: (Object _, StackTrace __) {},
              ),
            );
          } else {
            info.trackInitialization(initialization);
          }
        } else {
          state.active = false;
          _AutoLinkScope._activeCaptureScopes--;
        }
      } catch (e) {
        state.active = false;
        _AutoLinkScope._activeCaptureScopes--;
        rethrow;
      }
    };
  }

  static void _processInstance(dynamic instance, List<LxReactive> captured) {
    if (instance is LevitController) {
      for (final reactive in captured) {
        instance._ownShorthand(reactive);
      }
    }
  }
}

class _AutoLinkMiddleware extends LevitReactiveMiddleware {
  @override
  final void Function(LxReactive) onInit = _onReactiveInit;
}

void _onReactiveInit(LxReactive reactive) {
  // Fast exit when neither capture nor owner context is active and this zone
  // does not carry a capture state from a previous initialization.
  final context = LxSpi.listenerContext;
  final hasOwnerContext = context != null && context.type == 'Owner';
  final zone = Zone.current;
  final captureState = zone[_AutoLinkScope._captureStateKey];

  if (_AutoLinkScope._activeCaptureScopes == 0 &&
      !hasOwnerContext &&
      captureState == null) {
    return;
  }

  if (LxSpi.isConstructingOwned) {
    LxSpi.deferAutoLink(reactive, () => _captureReactiveIfNeeded(reactive));
  } else if (_AutoLinkScope._activeCaptureScopes > 0 || captureState != null) {
    _captureReactiveInZone(reactive, zone, captureState);
  }
  _assignReactiveOwnerIfNeeded(
    reactive,
    context,
    hasOwnerContext,
    captureState,
  );
}

String _missingCaptureListWarning(LxReactive reactive) =>
    'Levit: Reactive "${reactive.name ?? reactive.runtimeType}" created inside an active capture scope but no capture list found in current Zone. This may indicate the reactive was created in a different Zone (e.g., runZonedGuarded). Use own() to manually register it.';

void _emitAutoLinkDebugWarning(String message) {
  assert(() {
    dev.log(message, name: 'levit_dart');
    Zone.current.print(message);
    return true;
  }());
}

void _captureReactiveIfNeeded(LxReactive reactive) {
  final zone = Zone.current;
  final captureState = zone[_AutoLinkScope._captureStateKey];
  if (_AutoLinkScope._activeCaptureScopes <= 0 && captureState == null) return;
  _captureReactiveInZone(reactive, zone, captureState);
}

void _captureReactiveInZone(
  LxReactive reactive,
  Zone zone,
  Object? captureState,
) {
  // A pending async initializer can keep capture active in another zone.
  if (captureState is! _CaptureState) return;
  final captureList = zone[_AutoLinkScope._captureKey];
  if (!captureState.active) {
    if (captureList is _LiveCaptureList && captureList._owner.isDisposed) {
      captureList.add(reactive);
    }
    return;
  }

  if (captureList is List<LxReactive>) {
    captureList.add(reactive);
  } else {
    _emitAutoLinkDebugWarning(_missingCaptureListWarning(reactive));
  }
}

void _assignReactiveOwnerIfNeeded(
  LxReactive reactive,
  dynamic context,
  bool hasOwnerContext,
  Object? captureState,
) {
  if (reactive.ownerId != null) return;

  if (captureState is _CaptureState && captureState.active) {
    final zonedOwnerId = captureState.ownerId;
    if (zonedOwnerId != null) {
      reactive.ownerId = zonedOwnerId;
      return;
    }
  }

  if (!hasOwnerContext) return;

  final data = context.data;
  if (data is Map<String, dynamic>) {
    reactive.ownerId = data['ownerId'] as String?;
  }
}

class _AutoDisposeMiddleware extends LevitScopeMiddleware {
  /// Intercepts dependency creation to wrap the builder in a capture scope.
  @override
  S Function() onDependencyCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (S == _LevitStoreInstance) return builder;
    final scopedKey = '${scope.id}:$key';
    return _AutoLinkScope._createCaptureHook(builder, scopedKey, info);
  }

  /// Intercepts [onInit] execution to capture reactives created during initialization.
  @override
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (instance is _LevitStoreInstance) return onInit;
    final scopedKey = '${scope.id}:$key';
    return _AutoLinkScope._createCaptureHookInit(
      onInit,
      scopedKey,
      instance,
      info,
    );
  }
}

class _LiveCaptureList extends ListBase<LxReactive> {
  final List<LxReactive> _inner = [];
  final LevitController _owner;

  _LiveCaptureList(this._owner) {
    _owner._liveCaptureList = _inner;
  }

  @override
  int get length => _inner.length;

  @override
  set length(int newLength) => _inner.length = newLength;

  @override
  LxReactive operator [](int index) => _inner[index];

  @override
  void operator []=(int index, LxReactive value) {
    _inner[index] = value;
  }

  @override
  void add(LxReactive element) {
    _inner.add(element);

    // Register on insert so capture order cannot race with async init logic.
    _owner._adoptCaptured(element);
  }
}

/// Internal auto-linking hooks exposed via `package:levit_dart_core/spi.dart`.
///
/// {@category SPI}
abstract final class LevitAutoLinkSpi {
  // Registration is rare. Replace the set on mutation so in-flight reports
  // keep their snapshot without copying it for every resource.
  static var _cleanupObservers =
      <void Function(LevitController, LxReactive, bool)>{};

  /// Internal, unstable. Observe direct registration, path reconciliation
  /// and removal synchronously. No replay. Returns an idempotent unsubscribe.
  static void Function() observeCleanup(
    void Function(LevitController owner, LxReactive resource, bool registered)
        listener,
  ) {
    _cleanupObservers = {..._cleanupObservers, listener};
    return () => _cleanupObservers = {..._cleanupObservers}..remove(listener);
  }

  static void _report(
      LevitController owner, LxReactive resource, bool registered) {
    if (_cleanupObservers.isEmpty) return;
    for (final listener in _cleanupObservers) {
      try {
        listener(owner, resource, registered);
      } catch (_) {
        // Instrumentation cannot interrupt adoption or disposal.
      }
    }
  }

  /// Whether [instance] holds a scoped sync or async store registration.
  static bool isStoreInstance(Object? instance) =>
      instance is _LevitStoreInstance;

  /// The [Zone] key used to store the active auto-link capture list.
  static Object get captureKey => _AutoLinkScope.captureKey;

  /// Runs [builder] inside an auto-link capture zone without adopting results.
  static R runCaptured<R>(R Function() builder, [String? ownerId]) {
    return _AutoLinkScope.runCaptured(
      builder,
      (captured, result) {},
      ownerId: ownerId,
    );
  }

  /// Internal, unstable. Runs [builder] inside an auto-link capture zone and
  /// returns its result together with the unclaimed [LxReactive] objects
  /// created during the call, in creation order. Explicit ownership through
  /// [LevitController.own] or [LevitRef.own] takes precedence, including
  /// when first reading a lazy field inside [builder].
  ///
  /// The caller takes ownership of the returned reactives: nothing is adopted
  /// or closed on its behalf. [ownerId], when given, is assigned to captured
  /// reactives that have no owner yet (for diagnostics).
  ///
  /// The returned list is empty when auto-linking is disabled via
  /// [Levit.disableAutoLinking], matching controller semantics where ownership
  /// is then fully manual.
  ///
  /// If [builder] throws, reactives it already created are closed in reverse
  /// order and the error is rethrown. [builder] must be synchronous: a
  /// [Future] result throws an [ArgumentError], and reactives captured by that
  /// future are closed once it settles.
  static (R, List<LxReactive>) runCapturing<R>(
    R Function() builder, {
    String? ownerId,
  }) {
    final captured = <LxReactive>[];
    final result = _AutoLinkScope.runCaptured(
      builder,
      (_, __) {},
      ownerId: ownerId,
      localCapture: captured,
    );
    if (result is Future) {
      throw ArgumentError.value(
        result,
        'builder',
        'runCapturing requires a synchronous builder',
      );
    }
    return (result, captured);
  }

  /// Internal, unstable. Removes [resource] by identity from the current
  /// [runCapturing] call when another owner has accepted cleanup. Returns
  /// whether the new owner should replace the capture's diagnostic ID.
  /// Has no effect outside the active local builder.
  static bool releaseFromCapture(LxReactive resource) {
    if (_AutoLinkScope._activeCaptureScopes == 0) return false;
    final state =
        Zone.current[_AutoLinkScope._captureStateKey] as _CaptureState?;
    final captured = state?.localCapture ?? state?.releasableCapture;
    if (captured == null || !state!.active) return false;
    final index = captured.indexWhere((item) => identical(item, resource));
    if (index < 0) return false;
    captured.removeAt(index);
    return resource.ownerId == state.ownerId;
  }

  /// Enables auto-linking unless the application explicitly opted out via
  /// [Levit.disableAutoLinking].
  ///
  /// Used by runtime entry points (`LevitTestScope`, `LevitFlutter`, etc.) so
  /// controllers and stores receive auto-linking by default.
  static void ensureDefaultAutoLinking() {
    Levit._ensureDefaultAutoLinking();
  }

  /// Clears the explicit opt-out flag recorded by [Levit.disableAutoLinking].
  ///
  /// Intended for test isolation when verifying default auto-linking behavior.
  static void resetAutoLinkingPreference() {
    Levit._autoLinkingDisabledByUser = false;
  }
}

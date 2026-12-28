import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';

part 'mixins/app_lifecycle_mixin.dart';
part 'mixins/lifecycle_loop_mixin.dart';

class _LifecycleObserver with WidgetsBindingObserver {
  _LifecycleObserver(this.owner, this.onState) {
    WidgetsBinding.instance.addObserver(this);
  }

  final LevitController owner;
  final void Function(AppLifecycleState) onState;

  void detach() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (owner.isClosing || owner.isDisposed) return;
    onState(state);
  }
}

FutureOr<void> _closeAfterDetaching(
  void Function() detachObserver,
  FutureOr<void> Function() closeController,
) {
  detachObserver();
  return closeController();
}

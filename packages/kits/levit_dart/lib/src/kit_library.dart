/// Internal library for `levit_dart`.
///
/// Public consumers should import `package:levit_dart/levit_dart.dart` (or
/// `package:levit/levit.dart`). Add the kit’s `tasks.dart` for advanced task
/// orchestration or `utilities.dart` for keyed queries, loops, and timers.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/spi.dart';

import 'utilities/isolate_bridge.dart';

part 'mixins/task_history.dart';
part 'mixins/task_projections.dart';
part 'mixins/tasks_mixin.dart';
part 'mixins/time_mixin.dart';
part 'mixins/execution_loop_mixin.dart';
part 'utilities/task_engine_models.dart';
part 'utilities/task_events.dart';
part 'utilities/task_tracker.dart';
part 'utilities/task_isolate.dart';
part 'utilities/task_group.dart';
part 'utilities/async_map.dart';
part 'utilities/async_map_resource.dart';
part 'utilities/task_engine_cache.dart';
part 'utilities/task_engine_queue.dart';
part 'utilities/levit_task_engine.dart';
part 'utilities/levit_loop_engine.dart';

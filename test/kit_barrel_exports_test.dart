import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:test/test.dart';

const dartUtilities = {
  'LxAsyncMap',
  'LxAsyncMapEntry',
  'LevitControllerAsyncMapExtension',
  'LevitCountdown',
  'LevitLoopEngine',
  'LevitLoopMixin',
  'LevitLoopService',
  'LevitRefAsyncMapExtension',
  'LevitTimeMixin',
};

const everydayTasks = {
  'LevitTasksMixin',
  'LevitTaskPolicy',
  'LevitTaskMeta',
  'LevitRetryPolicy',
};

const advancedTasks = {
  'LevitTaskEngine',
  'LevitTaskGroup',
  'LevitTaskTelemetry',
  'LevitTaskTracker',
  'LevitTaskExecutionSummary',
};

void main() {
  const kits = ['levit_dart', 'levit', 'levit_flutter'];
  late AnalysisContextCollection contexts;

  setUpAll(() {
    contexts = AnalysisContextCollection(
      includedPaths: [
        for (final kit in kits)
          Directory('packages/kits/$kit/lib').absolute.path,
      ],
    );
  });

  tearDownAll(() => contexts.dispose());

  for (final kit in kits) {
    test(
      '$kit exposes utilities, tasks and testing through their entry points',
      () async {
        final lib = Directory('packages/kits/$kit/lib').absolute.path;
        final session = contexts.contextFor(lib).currentSession;
        final flutter = kit == 'levit_flutter';
        const loopLifecycle = 'LevitLoopLifecycleMixin';
        final typeName = RegExp('^[A-Z]');
        final prefix = RegExp(flutter ? '^(Levit|Lx|L[A-Z])' : '^(Levit|Lx)');

        final defaultNames = <String>{};
        for (final barrel in [kit, 'utilities', 'tasks', 'testing']) {
          final uri = 'package:$kit/$barrel.dart';
          final result = await session.getLibraryByUri(uri);
          expect(result, isA<LibraryElementResult>(), reason: uri);
          final exports = (result as LibraryElementResult)
              .element
              .exportNamespace
              .definedNames2;
          final names = exports.keys.toSet();
          expect(
            names,
            isNot(contains('LevitReactiveTasksMixin')),
            reason: uri,
          );
          expect(
            names.where(typeName.hasMatch),
            everyElement(matches(prefix)),
            reason: uri,
          );
          if (barrel == 'utilities') {
            expect(
              names,
              unorderedEquals({...dartUtilities, if (flutter) loopLifecycle}),
              reason: uri,
            );
            continue;
          }
          expect(
            names.intersection({...dartUtilities, loopLifecycle}),
            isEmpty,
            reason: uri,
          );
          expect(names, containsAll(everydayTasks), reason: uri);
          if (barrel == 'tasks') {
            expect(names, containsAll(advancedTasks), reason: uri);
          } else {
            expect(names.intersection(advancedTasks), isEmpty, reason: uri);
            if (flutter) {
              expect(names, contains('LevitAppLifecycleMixin'), reason: uri);
            }
          }
          if (barrel == kit) defaultNames.addAll(names);
          if (barrel == 'testing') {
            expect(names, containsAll(defaultNames), reason: uri);
            expect(names, contains('LevitTestScope'), reason: uri);
            if (flutter) {
              expect(exports['LevitTestScope']?.library?.uri.toString(), uri);
            }
          }
        }
      },
    );
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../fixtures/inspector_events.dart';
import '../support/inspector_client.dart';

void main() {
  group('MCP investigations', () {
    late LevitSessionStore store;
    late ServerConnection connection;

    setUp(() async {
      store = LevitSessionStore(historyCapacity: 50);
      connection = await connectInspector(store);
    });

    Future<Map<String, dynamic>> query(
      String name, [
      Map<String, Object?> args = const {},
    ]) async => decodeToolJson(
      await connection.callTool(CallToolRequest(name: name, arguments: args)),
    );

    LevitEventEnvelope transition(
      int seq,
      String executionId,
      String transition, {
      String session = 'field',
      String owner = 'report',
      String task = 'export',
      Map<String, Object?> extra = const {},
    }) => LevitEventEnvelope({
      'sessionId': session,
      'seq': seq,
      'category': 'custom',
      'type': 'custom',
      'namespace': 'levit.tasks',
      'name': 'transition',
      'attributes': {
        'ownerPath': owner,
        'taskId': task,
        'executionId': executionId,
        'transition': transition,
        'attempt': 1,
        'phase': 'running',
        ...extra,
      },
    });

    test(
      'same-name executions stay separate after the timeline rolls over',
      () async {
        for (final event in [
          transition(1, 'run-a', 'started'),
          transition(2, 'run-b', 'started'),
          transition(3, 'run-a', 'progress', extra: {'progress': 0.5}),
          transition(4, 'run-b', 'skipped', extra: {'outcome': 'superseded'}),
          transition(5, 'run-a', 'retryScheduled', extra: {'retryInUs': 200}),
          transition(
            6,
            'run-a',
            'finished',
            extra: {'attempt': 2, 'phase': 'completed', 'outcome': 'succeeded'},
          ),
          transition(7, 'run-c', 'started', owner: 'editor'),
          transition(8, 'run-d', 'started', task: 'save'),
        ]) {
          store.applyEnvelope('field', event);
        }
        for (var seq = 9; seq <= 558; seq++) {
          store.applyEnvelope(
            'field',
            LevitEventEnvelope({'seq': seq, 'type': 'log'}),
          );
        }
        final sessions = await query('list_sessions');
        expect(sessions['sessions'].single['lastSeq'], 558);
        expect(
          (await query('query_timeline', {'category': 'custom'}))['events'],
          isEmpty,
        );
        const filters = {'ownerPath': 'report', 'taskId': 'export', 'limit': 1};
        final tree = await query('inspect_task_tree', filters);
        expect(tree['taskTrees'], isEmpty);
        expect(tree['activeIsolates'], isNull);
        expect(tree['totalMatched'], 2);
        expect(tree['truncated'], isTrue);
        final run = tree['executions'].single;
        expect(run['executionId'], 'run-a');
        expect(run['progress'], 0.5);
        expect(run['attempt'], 2);
        expect(run['outcome'], 'succeeded');
        expect(tree['nextBeforeSeq'], 6);
        final older = await query('inspect_task_tree', {
          ...filters,
          'beforeSeq': tree['nextBeforeSeq'],
        });
        expect(older['executions'].single['executionId'], 'run-b');
        expect(older['executions'].single['outcome'], 'superseded');
        expect(older['truncated'], isFalse);
        final target = {
          'sessionId': tree['sessionId'],
          'executionId': run['executionId'],
        };
        final first = await query('inspect_task_execution', {
          ...target,
          'sinceSeq': -1,
          'limit': 2,
        });
        expect(first['execution'], run);
        expect(first['totalMatched'], 4);
        expect(first['events'].map((e) => e['seq']), [1, 3]);
        expect(first['hasMore'], isTrue);
        expect(first['historyComplete'], isFalse);
        expect(first['lastSeq'], 558);
        expect(first['connected'], isTrue);
        final second = await query('inspect_task_execution', {
          ...target,
          'sinceSeq': first['nextSinceSeq'],
        });
        expect(second['events'].map((e) => e['seq']), [5, 6]);
        expect(second['events'].first['attributes']['retryInUs'], 200);
        expect(second['hasMore'], isFalse);
        expect(store['field']?.snapshot.events.first.seq, 509);
      },
    );

    test(
      'task lookup replays only the selected session and preserves opaque IDs',
      () async {
        final event = transition(
          1,
          'same',
          'started',
          owner: 'owner-abc',
          task: 'task-xyz',
          extra: {'taskSensitive': true},
        );
        store.applyEnvelope(
          'field',
          LevitEventEnvelope({
            'type': 'snapshot',
            'seq': 10,
            'state': {
              'lastSeq': 9,
              'snapshotKind': 'reconnect',
              'timelineFirstSeq': 4,
              'recentTaskTransitions': [event.data, event.data],
            },
          }),
        );
        store.markDisconnected('field');
        store.applyEnvelope(
          'other',
          transition(1, 'same', 'failed', session: 'other'),
        );
        final result = await query('inspect_task_execution', {
          'sessionId': 'field',
          'executionId': 'same',
        });
        expect(result['connected'], isFalse);
        expect(result['lastSeq'], 10);
        expect(result['execution']['taskSensitive'], isTrue);
        expect(result['execution']['ownerPath'], 'owner-abc');
        expect(result['execution']['taskId'], 'task-xyz');
        expect(result['events'], [event.data]);
        expect(result['execution'].containsKey('outcome'), isFalse);
        expect(
          (await query('inspect_task_execution', {
            'executionId': 'same',
          }))['events'].single['attributes']['transition'],
          'failed',
        );
      },
    );

    test(
      'active worker evidence is deduplicated and survives task eviction',
      () async {
        final worker = transition(
          1,
          'worker',
          'isolateStarted',
          extra: {'isolateActivityVersion': 1, 'isolateStep': 2},
        );
        store.applyEnvelope('field', worker);
        Future<Map> inspect() =>
            query('inspect_task_execution', {'executionId': 'worker'});
        expect((await inspect())['events'], [worker.data]);
        for (var seq = 2; seq <= 51; seq++) {
          store.applyEnvelope('field', transition(seq, 'noisy', 'progress'));
        }
        final active = await inspect();
        expect(active['events'], [worker.data]);
        expect(active['activeIsolate']['isolateStep'], 2);
        store.applyEnvelope(
          'field',
          transition(
            52,
            'worker',
            'isolateFinished',
            extra: {
              'isolateActivityVersion': 1,
              'isolateOutcome': 'succeeded',
              'isolateDurationUs': 300,
            },
          ),
        );
        final exited = await inspect();
        expect(exited['activeIsolate'], isNull);
        expect(exited['execution']['phase'], 'running');
        expect(exited['execution'].containsKey('outcome'), isFalse);
        expect(exited['events'].single['attributes']['isolateDurationUs'], 300);
      },
    );

    test(
      'missing execution IDs and invalid page sizes cannot dump all runs',
      () async {
        store.openSession('field');
        for (final args in <Map<String, Object?>>[
          {},
          {'executionId': ''},
          {'executionId': 'missing'},
          {'executionId': 'x', 'limit': 201},
        ]) {
          final result = await connection.callTool(
            CallToolRequest(name: 'inspect_task_execution', arguments: args),
          );
          expect(result.isError, isTrue);
          if (args['executionId'] == 'missing') {
            expect(
              (result.content.first as TextContent).text,
              contains('inspect_task_tree'),
            );
          }
        }
      },
    );

    test(
      'an exact reactive ID and sequence window isolate one reproduction',
      () async {
        for (var id = 1; id <= 3; id++) {
          store.applyEnvelope(
            'field',
            LevitEventEnvelope({
              'type': 'reactive_init',
              'name': 'count',
              'ownerId': '7:Editor',
              'seq': id,
              'reactiveId': id,
            }),
          );
        }
        final nodes = await query('inspect_dependencies', {
          'query': 'count',
          'limit': 1,
        });
        expect(nodes['truncated'], isTrue);
        expect(nodes['lastSeq'], 3);
        expect(nodes['connected'], isTrue);
        final graph = await query('inspect_reactive_graph', {'reactiveId': 2});
        expect(graph['variables'].single['id'], 2);
        final page = await query('query_timeline', {
          'sinceSeq': 1,
          'untilSeq': 2,
        });
        expect(page['events'].single['seq'], 2);
        expect(page['lastSeq'], 3);
        expect(page['truncated'], isFalse);
      },
    );

    test(
      'diagnostic follow-ups target the original session and exact evidence',
      () async {
        store.applyEnvelope('field', LevitEventEnvelope(pendingFactory));
        store.applyEnvelope('field', LevitEventEnvelope(failedEditor));
        store.applyEnvelope(
          'field',
          LevitEventEnvelope({
            'type': 'listener_add',
            'reactiveId': 42,
            'seq': 4,
          }),
        );
        store.openSession('other');
        final report = await query('diagnose_runtime', {
          'sessionId': 'field',
          'highListenerThreshold': 1,
        });
        final links = report['nextQueries'] as List;
        expect(
          links.map((link) => link['findingCode']),
          unorderedEquals([
            'pending_initializations',
            'recent_errors',
            'unowned_reactives',
            'high_listener_count',
          ]),
        );
        for (final link in links) {
          final result = await query(link['name'], link['arguments']);
          expect(result['sessionId'], 'field');
          switch (link['name']) {
            case 'inspect_scope_tree':
              expect(result['roots'].single['id'], 7);
            case 'inspect_reactive_graph':
              expect(result['variables'].single['id'], 42);
            case 'query_timeline':
              expect(result['events'], [failedEditor]);
            default:
              fail('Unexpected follow-up ${link['name']}');
          }
        }
        store.applyEnvelope(
          'field',
          LevitEventEnvelope({'type': 'log', 'level': 'error'}),
        );
        final legacy = await query('diagnose_runtime', {'sessionId': 'field'});
        expect(
          (legacy['nextQueries'] as List).map((link) => link['name']),
          isNot(contains('query_timeline')),
        );
      },
    );

    test(
      'baseline lifecycle is session-local and preserves the first observation',
      () async {
        for (final data in [pendingFactory, quantityBatch]) {
          store.applyEnvelope('field', LevitEventEnvelope(data));
        }
        store.openSession('other');
        const field = {'sessionId': 'field'};
        Future<void> rejected(String name, String id) async {
          final response = await connection.callTool(
            CallToolRequest(name: name, arguments: {'sessionId': id}),
          );
          expect(response.isError, true);
        }

        await rejected('compare_snapshot', 'field');
        expect((await query('capture_baseline', field))['baselineSeq'], 2);
        await rejected('compare_snapshot', 'other');
        final sessions = (await query('list_sessions'))['sessions'] as List;
        expect(
          sessions.singleWhere((s) => s['sessionId'] == 'field')['baselineSeq'],
          2,
        );
        for (final limit in [0, 51]) {
          final bad = await connection.callTool(
            CallToolRequest(
              name: 'compare_snapshot',
              arguments: {...field, 'limit': limit},
            ),
          );
          expect(bad.isError, true);
        }
        for (final data in editorGrowth) {
          store.applyEnvelope('field', LevitEventEnvelope(data));
        }
        await rejected('capture_baseline', 'field');
        final result = await query('compare_snapshot', {...field, 'limit': 1});
        expect(result['baselineSeq'], 2);
        expect(result['lastSeq'], 4);
        expect(result['totals']['listeners']['delta'], 1);
        expect(result['totals']['factoryInstances']['delta'], 2);
        expect(result['nextQueries'], hasLength(3));
        for (final call in result['nextQueries']) {
          final evidence = await query(call['name'], call['arguments']);
          expect(evidence['sessionId'], 'field');
        }
        store.markDisconnected('field');
        expect((await query('compare_snapshot', field))['connected'], false);
        expect((await query('clear_baseline', field))['cleared'], true);
        expect((await query('clear_baseline', field))['cleared'], false);
        await rejected('capture_baseline', 'field');
        store.openSession('field');
        await query('capture_baseline', field);
        store.applyEnvelope(
          'field',
          LevitEventEnvelope({
            'type': 'snapshot',
            'state': {'lastSeq': 0},
          }),
        );
        expect((await query('capture_baseline', field))['baselineSeq'], 0);
      },
    );

    test(
      'comparison links a persistent isolate to the matching execution',
      () async {
        store.applyEnvelope(
          'field',
          transition(
            1,
            'run',
            'isolateStarted',
            extra: {'isolateActivityVersion': 1},
          ),
        );
        await query('capture_baseline');
        store.applyEnvelope('field', transition(2, 'other', 'started'));
        final result = await query('compare_snapshot');
        final link = result['nextQueries'].single;
        expect(link['name'], 'inspect_task_execution');
        expect(link['arguments']['executionId'], 'run');
        expect(
          (await query(link['name'], link['arguments']))['sessionId'],
          'field',
        );
      },
    );

    test(
      'the skill examples retrieve evidence and remove their temporary watch',
      () async {
        store.applyEnvelope(
          'field',
          LevitEventEnvelope({
            'sessionId': 'field',
            'type': 'snapshot',
            'seq': 0,
            'state': LevitStateSnapshot().toJson(),
          }),
        );
        for (final row in [pendingFactory, quantityBatch, failedEditor]) {
          store.applyEnvelope('field', LevitEventEnvelope(row));
        }
        store.applyEnvelope(
          'field',
          LevitEventEnvelope({
            'sessionId': 'field',
            'type': 'reactive_metadata',
            'reactiveId': 42,
            'seq': 4,
            'name': 'quantity',
          }),
        );
        store.applyEnvelope('field', transition(5, 'run-a', 'started'));
        store.applyEnvelope(
          'field',
          transition(
            6,
            'run-a',
            'finished',
            extra: {'phase': 'completed', 'outcome': 'succeeded'},
          ),
        );
        store.openSession('unrelated');

        final examples =
            await File(
              'test/fixtures/investigation_queries.json',
            ).readAsString();
        final tools = {
          for (final tool in (await connection.listTools()).tools)
            tool.name: tool,
        };
        final results = <String, List<Map<String, dynamic>>>{};
        for (final call in jsonDecode(examples) as List) {
          final name = call['name'] as String;
          final args = call['arguments'] as Map<String, dynamic>;
          final tool = tools[name] ?? fail('Unknown tool $name');
          expect(
            args.keys,
            everyElement(
              isIn(tool.inputSchema.properties?.keys ?? const <String>[]),
            ),
          );
          final result = await query(name, args);
          if (name != 'list_sessions') {
            expect(result['sessionId'], 'field');
          }
          (results[name] ??= []).add(result);
          if (name == 'create_watch') {
            store.applyEnvelope(
              'field',
              LevitEventEnvelope({
                'sessionId': 'field',
                'type': 'state_change',
                'reactiveId': 42,
                'typedValue': -1,
                'seq': 7,
              }),
            );
          }
        }
        expect(results.keys, unorderedEquals(tools.keys));
        expect(
          results['inspect_dependencies']?.first['nodes'].single['reactiveId'],
          42,
        );
        expect(
          results['inspect_dependencies']?.last['anchor']['id'],
          'reactive:42',
        );
        expect(results['query_timeline']?.first['events'], [quantityBatch]);
        expect(results['query_timeline']?.last['events'], [
          pendingFactory,
          failedEditor,
        ]);
        expect(
          results['inspect_task_tree']
              ?.single['executions']
              .single['executionId'],
          'run-a',
        );
        expect(
          results['inspect_task_execution']?.single['execution']['outcome'],
          'succeeded',
        );
        expect(
          results['get_watch_hits']?.single['hits'].single['change']['value'],
          -1,
        );
        expect(
          (await query('list_watches', {'sessionId': 'field'}))['watches'],
          isEmpty,
        );
      },
    );
  });
}

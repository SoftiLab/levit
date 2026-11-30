import 'dart:convert';

import 'package:dart_mcp/client.dart';
import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/spi.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

Map<String, dynamic> _decodeToolJson(CallToolResult result) {
  expect(result.isError, isNot(true));
  final text = (result.content.first as TextContent).text;
  return Map<String, dynamic>.from(jsonDecode(text) as Map);
}

void main() {
  group('LevitMcpProtocolServer tools and resources', () {
    late LevitSessionStore store;
    late StreamChannelController<String> pipe;
    late LevitMcpProtocolServer server;
    late MCPClient client;
    late ServerConnection connection;

    setUp(() async {
      store = LevitSessionStore(historyCapacity: 50);
      pipe = StreamChannelController<String>();
      server = LevitMcpProtocolServer(pipe.local, store: store);
      client = MCPClient(Implementation(name: 'test-client', version: '1.0.0'));
      connection = client.connectServer(pipe.foreign);
      await connection.initialize(
        InitializeRequest(
          protocolVersion: ProtocolVersion.latestSupported,
          capabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      connection.notifyInitialized();
      await server.initialized;
    });

    tearDown(() async {
      await client.shutdown();
      await server.shutdown();
    });

    test(
      'advertises inspection and local watch tools and reports missing sessions',
      () async {
        final toolsResult = await connection.listTools();
        final names = toolsResult.tools.map((t) => t.name).toSet();
        expect(
          names,
          equals({
            'list_sessions',
            'inspect_dependencies',
            'create_watch',
            'list_watches',
            'get_watch_hits',
            'remove_watch',
            'inspect_scope_tree',
            'inspect_reactive_graph',
            'query_timeline',
            'inspect_task_tree',
            'diagnose_runtime',
          }),
        );

        final emptySessions = _decodeToolJson(
          await connection.callTool(CallToolRequest(name: 'list_sessions')),
        );
        expect(emptySessions['total'], 0);

        for (final toolName in const [
          'inspect_dependencies',
          'list_watches',
          'inspect_scope_tree',
          'inspect_reactive_graph',
          'query_timeline',
          'inspect_task_tree',
          'diagnose_runtime',
        ]) {
          final res = await connection.callTool(
            CallToolRequest(name: toolName),
          );
          expect(res.isError, isTrue);
        }
      },
    );

    test(
      'invalid or disconnected watches return a reason and stay unarmed',
      () async {
        store.applyEnvelope(
          'app',
          LevitEventEnvelope({
            'type': 'snapshot',
            'sessionId': 'app',
            'seq': 0,
            'state': LevitStateSnapshot().toJson(),
          }),
        );
        store.applyEnvelope(
          'app',
          LevitEventEnvelope({
            'type': 'reactive_init',
            'sessionId': 'app',
            'seq': 1,
            'reactiveId': '7',
          }),
        );
        Future<CallToolResult> arm(Object value) => connection.callTool(
          CallToolRequest(
            name: 'create_watch',
            arguments: {
              'sessionId': 'app',
              'reactiveId': 7,
              'operator': '>',
              'value': value,
            },
          ),
        );
        final invalid = await arm('5');
        expect(invalid.isError, true);
        expect(
          (invalid.content.single as TextContent).text,
          contains('number for ordering'),
        );
        store.markDisconnected('app');
        final offline = await arm(5);
        expect(offline.isError, true);
        expect(
          (offline.content.single as TextContent).text,
          contains('Reconnect'),
        );
        final list = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'list_watches',
              arguments: {'sessionId': 'app'},
            ),
          ),
        );
        expect(list['watches'], isEmpty);
      },
    );

    test(
      'task inspection filters live workers by owner without a group tree',
      () async {
        void emit(int seq, String transition, String owner) {
          store.applyEnvelope(
            'field',
            LevitEventEnvelope({
              'seq': seq,
              'type': 'custom',
              'namespace': 'levit.tasks',
              'name': 'transition',
              'attributes': {
                'ownerPath': owner,
                'taskId': 'resize',
                'executionId': owner,
                'attempt': 1,
                'isolateStep': 1,
                'isolateActivityVersion': 1,
                'transition': transition,
              },
            }),
          );
        }

        Future<List<dynamic>> active([String? owner]) async {
          final result = await connection.callTool(
            CallToolRequest(
              name: 'inspect_task_tree',
              arguments: {if (owner != null) 'ownerPath': owner},
            ),
          );
          return _decodeToolJson(result)['activeIsolates'] as List<dynamic>;
        }

        emit(1, 'isolateStarted', 'uploads');
        emit(2, 'isolateStarted', 'thumbnails');
        expect((await active()).map((e) => e['executionId']), [
          'uploads',
          'thumbnails',
        ]);
        expect((await active('uploads')).single['isolateStep'], 1);
        emit(3, 'isolateFinished', 'uploads');
        expect(await active('uploads'), isEmpty);
        expect((await active()).single['executionId'], 'thumbnails');
      },
    );

    test(
      'watch IDs remain local to their session across relay reconnects',
      () async {
        final state =
            LevitStateSnapshot()..applyEnvelope(
              LevitEventEnvelope({
                'type': 'reactive_init',
                'seq': 1,
                'reactiveId': '7',
                'name': 'progress',
              }),
            );
        void hydrate(String session, int seq) {
          store.applyEnvelope(
            session,
            LevitEventEnvelope({
              'type': 'snapshot',
              'sessionId': session,
              'seq': seq,
              'state': state.toJson(),
            }),
          );
        }

        hydrate('first', 2);
        hydrate('second', 2);
        Future<CallToolResult> call(String name, Map<String, Object?> args) =>
            connection.callTool(CallToolRequest(name: name, arguments: args));
        final rule = _decodeToolJson(
          await call('create_watch', {
            'sessionId': 'first',
            'reactiveId': 7,
            'operator': '==',
            'value': null,
          }),
        );
        final lookup = {'sessionId': 'first', 'watchId': rule['watchId']};
        final delta = LevitEventEnvelope({
          'sessionId': 'first',
          'seq': 3,
          'type': 'state_change',
          'reactiveId': '7',
          'typedValue': null,
        });
        store.applyEnvelope('first', delta);
        store.markDisconnected('first');
        hydrate('first', 4);
        store.applyEnvelope('first', delta);
        final hits = _decodeToolJson(await call('get_watch_hits', lookup));
        expect(hits['hitCount'], 1);
        final other = _decodeToolJson(
          await call('list_watches', {'sessionId': 'second'}),
        );
        expect(other['watches'], isEmpty);
        final nodes = _decodeToolJson(
          await call('inspect_dependencies', {
            'sessionId': 'first',
            'query': 'progress',
          }),
        );
        expect((nodes['nodes'] as List).single['id'], 'reactive:7');
        expect(
          _decodeToolJson(await call('remove_watch', lookup))['removed'],
          rule['watchId'],
        );
        expect((await call('get_watch_hits', lookup)).isError, true);
      },
    );

    test(
      'queries scopes, reactive graph, timeline, task trees, diagnostics, and resources',
      () async {
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 1,
            'category': 'di',
            'type': 'scope_create',
            'scopeId': 1,
            'scopeName': 'root',
          }),
          appId: 'nexus',
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 2,
            'category': 'di',
            'type': 'scope_create',
            'scopeId': 2,
            'scopeName': 'feature',
            'parentScopeId': 1,
          }),
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 3,
            'category': 'di',
            'type': 'di_register',
            'scopeId': 2,
            'scopeName': 'feature',
            'key': 'CounterController',
            'isLazy': false,
            'isFactory': false,
            'isAsync': false,
          }),
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 4,
            'category': 'state',
            'type': 'reactive_init',
            'reactiveId': 10,
            'name': 'count',
            'ownerId': '2:CounterController',
            'initialValue': 1,
            'valueType': 'int',
          }),
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 5,
            'category': 'state',
            'type': 'reactive_init',
            'reactiveId': 11,
            'name': 'doubledCount',
            'ownerId': '2:CounterController',
            'initialValue': 2,
            'valueType': 'int',
          }),
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 6,
            'category': 'state',
            'type': 'graph_change',
            'reactiveId': 11,
            'dependencies': [
              {'id': 10},
            ],
          }),
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 7,
            'category': 'state',
            'type': 'reactive_init',
            'reactiveId': 12,
            'name': 'dangling',
            'initialValue': 'orphan',
          }),
        );
        store.applyEnvelope(
          'app-session',
          LevitEventEnvelope({
            'seq': 8,
            'category': 'custom',
            'type': 'custom',
            'namespace': 'levit.tasks',
            'name': 'tree',
            'attributes': {
              'ownerPath': '2:CounterController',
              'nodes': [
                {
                  'id': 'root-group',
                  'children': [
                    {
                      'id': 'leaf-1',
                      'nested': {'deep': true},
                    },
                  ],
                },
              ],
            },
          }),
        );

        // inspect_scope_tree (full tree + subtree + missing subtree)
        final fullTree = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(name: 'inspect_scope_tree'),
          ),
        );
        expect(fullTree['scopeCount'], 2);
        final roots = fullTree['roots'] as List;
        expect((roots.first as Map)['name'], 'root');
        expect(((roots.first as Map)['children'] as List).length, 1);

        final subTree = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'inspect_scope_tree',
              arguments: {'rootScopeId': 2, 'includeRegistrations': false},
            ),
          ),
        );
        expect(((subTree['roots'] as List).first as Map)['id'], 2);

        final missingScope = await connection.callTool(
          CallToolRequest(
            name: 'inspect_scope_tree',
            arguments: {'rootScopeId': 999},
          ),
        );
        expect(missingScope.isError, isTrue);

        // inspect_reactive_graph filters & edges
        final allVars = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'inspect_reactive_graph',
              arguments: {'limit': 2},
            ),
          ),
        );
        expect(allVars['totalMatched'], 3);
        expect(allVars['truncated'], isTrue);
        expect((allVars['edges'] as List).first, {'from': 10, 'to': 11});

        final byOwner = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'inspect_reactive_graph',
              arguments: {
                'ownerId': '2:CounterController',
                'scopeId': 2,
                'nameContains': 'doubled',
              },
            ),
          ),
        );
        expect(byOwner['totalMatched'], 1);

        final orphans = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'inspect_reactive_graph',
              arguments: {'orphansOnly': true},
            ),
          ),
        );
        expect(orphans['totalMatched'], 1);

        // query_timeline filters + limit slice
        final timeline = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'query_timeline',
              arguments: {
                'category': 'state',
                'type': 'reactive_init',
                'reactiveId': 11,
                'sinceSeq': 4,
                'limit': 1,
              },
            ),
          ),
        );
        expect(timeline['returned'], 1);

        final scopeTimeline = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'query_timeline',
              arguments: {'scopeId': 2, 'limit': 1},
            ),
          ),
        );
        expect(scopeTimeline['returned'], 1);

        // inspect_task_tree (all, exact ownerPath, bounded depth, missing owner)
        final allTasks = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'inspect_task_tree',
              arguments: {'maxDepth': 2},
            ),
          ),
        );
        expect(allTasks['count'], 1);
        expect(allTasks['activeIsolates'], isNull);

        final ownerTask = _decodeToolJson(
          await connection.callTool(
            CallToolRequest(
              name: 'inspect_task_tree',
              arguments: {'ownerPath': '2:CounterController', 'maxDepth': 1},
            ),
          ),
        );
        final bounded =
            (ownerTask['taskTrees'] as Map)['2:CounterController'] as Map;
        expect(bounded['nodes'], ['<truncated>']);

        final missingTask = await connection.callTool(
          CallToolRequest(
            name: 'inspect_task_tree',
            arguments: {'ownerPath': 'missing'},
          ),
        );
        expect(missingTask.isError, isTrue);

        // diagnose_runtime flags the dangling unowned reactive
        final diag = _decodeToolJson(
          await connection.callTool(CallToolRequest(name: 'diagnose_runtime')),
        );
        expect(diag['healthy'], isFalse);
        expect(diag['findingCount'], 1);

        // Resources: levit://sessions and levit://sessions/{id}/snapshot
        final resources = await connection.listResources();
        expect(
          resources.resources.map((r) => r.uri),
          contains('levit://sessions'),
        );

        final sessionsRes = await connection.readResource(
          ReadResourceRequest(uri: 'levit://sessions'),
        );
        final sessionsJson =
            jsonDecode(
                  (sessionsRes.contents.first as TextResourceContents).text,
                )
                as Map;
        expect((sessionsJson['sessions'] as List).length, 1);

        final templates = await connection.listResourceTemplates();
        expect(
          templates.resourceTemplates.map((t) => t.uriTemplate),
          contains('levit://sessions/{sessionId}/snapshot'),
        );

        final snapRes = await connection.readResource(
          ReadResourceRequest(uri: 'levit://sessions/app-session/snapshot'),
        );
        final snapJson =
            jsonDecode((snapRes.contents.first as TextResourceContents).text)
                as Map;
        expect((snapJson['session'] as Map)['sessionId'], 'app-session');

        // Unknown resource URIs trigger RPC error cleanly.
        await expectLater(
          connection.readResource(
            ReadResourceRequest(uri: 'levit://sessions/unknown/snapshot'),
          ),
          throwsA(anything),
        );
        await expectLater(
          connection.readResource(
            ReadResourceRequest(uri: 'levit://sessions//snapshot'),
          ),
          throwsA(anything),
        );
        await expectLater(
          connection.readResource(ReadResourceRequest(uri: 'levit://other')),
          throwsA(anything),
        );
      },
    );
  });
}

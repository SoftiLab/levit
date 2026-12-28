import 'package:dart_mcp/client.dart';
import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../support/inspector_client.dart';

LevitEventEnvelope _event(int seq, Map<String, dynamic> fields) =>
    LevitEventEnvelope({
      'sessionId': 'app',
      'seq': seq,
      'timestamp': '2026-01-01T00:00:00Z',
      'category': 'state',
      ...fields,
    });

LevitEventEnvelope _snapshot(int lastSeq, Map<String, dynamic> state) =>
    LevitEventEnvelope({
      'sessionId': 'app',
      'seq': lastSeq,
      'type': 'snapshot',
      'category': 'snapshot',
      'state': {'inspectionVersion': 1, 'lastSeq': lastSeq, ...state},
    });

Map<String, dynamic> _reactive(int id) => {
  'id': id,
  'name': 'value$id',
  'ownerId': '1:Owner',
  'isSensitive': false,
};

void main() {
  late LevitSessionStore store;
  late ServerConnection client;

  setUp(() async {
    store = LevitSessionStore();
    client = await connectInspector(store);
  });

  Future<CallToolResult> call(String name, [Map<String, Object?>? arguments]) =>
      client.callTool(CallToolRequest(name: name, arguments: arguments ?? {}));

  Future<Map<String, dynamic>> json(
    String name, [
    Map<String, Object?>? arguments,
  ]) async => decodeToolJson(await call(name, arguments));

  group('Tool arguments', () {
    setUp(() {
      store.applyEnvelope(
        'app',
        _snapshot(1, {
          'variables': [_reactive(1), _reactive(2)],
        }),
      );
    });

    test('an unknown argument is rejected by name in every tool', () async {
      final tools = (await client.listTools(ListToolsRequest())).tools;
      expect(tools, hasLength(15));
      for (final tool in tools) {
        final result = await call(tool.name, {'reactiveID': 2});
        expect(result.isError, isTrue, reason: tool.name);
        expect(
          result.content.map((part) => (part as TextContent).text).join(),
          contains('reactiveID'),
          reason: tool.name,
        );
      }
    });

    test('whole numbers written as decimals filter like integers', () async {
      final graph = await json('inspect_reactive_graph', {'reactiveId': 2.0});
      expect(graph['totalMatched'], 1);

      final watch = await json('create_watch', {
        'reactiveId': 2.0,
        'operator': '>=',
        'value': 1.5,
      });
      expect(watch['reactiveId'], 2);
      expect(watch['value'], 1.5);

      store.applyEnvelope(
        'app',
        _event(2, {'type': 'log', 'level': 'info', 'data': 'two'}),
      );
      store.applyEnvelope(
        'app',
        _event(3, {'type': 'log', 'level': 'info', 'data': 'three'}),
      );
      final page = await json('query_timeline', {
        'sinceSeq': 1.0,
        'untilSeq': 2.0,
      });
      expect((page['events'] as List).single['data'], 'two');
    });

    test('a fractional number is still rejected', () async {
      final result = await call('inspect_reactive_graph', {'reactiveId': 2.5});
      expect(result.isError, isTrue);
    });
  });

  group('Scope tree limit', () {
    Map<String, dynamic> registration(String key, {int pending = 0}) => {
      'key': key,
      'pendingInitializations': pending,
    };

    setUp(() {
      store.applyEnvelope(
        'app',
        _snapshot(1, {
          'scopes': [
            {
              'id': 0,
              'name': 'root',
              'progress': {
                'ownedChildren': [
                  for (var i = 1; i <= 30; i++) {'id': i, 'name': 'child$i'},
                ],
                'registrations': [
                  registration('ready'),
                  registration('ready2'),
                  registration('stuck', pending: 1),
                ],
              },
            },
            for (var i = 1; i <= 30; i++)
              {'id': i, 'name': 'child$i', 'parentScopeId': 0},
            {'id': 31, 'name': 'grandchild', 'parentScopeId': 1},
          ],
          'dependencies': [
            for (var i = 0; i < 60; i++)
              {
                'scopeId': i % 30,
                'key': 'Service$i',
                'isLazy': false,
                'isFactory': false,
                'isAsync': false,
                'status': 'active',
              },
          ],
        }),
      );
    });

    test('keeps a small tree complete', () async {
      final tree = await json('inspect_scope_tree', {'limit': 200});
      expect(tree['truncated'], isFalse);
      expect(tree['returnedScopes'], 32);
      final root = (tree['roots'] as List).single as Map;
      expect(root, isNot(contains('omittedChildren')));
      expect(root['progress']['registrations'], hasLength(3));
    });

    test('keeps outer scopes and reports what it left out', () async {
      final tree = await json('inspect_scope_tree', {'limit': 5});
      expect(tree['truncated'], isTrue);
      expect(tree['scopeCount'], 32);
      expect(tree['returnedScopes'], 5);
      expect(tree['returnedRegistrations'], 0);
      final root = (tree['roots'] as List).single as Map;
      expect(root['children'], hasLength(4));
      expect(root['omittedChildren'], 26);
      expect(root['omittedRegistrations'], 3);
      expect(root['progress']['ownedChildren'], hasLength(5));
      expect((root['children'] as List).first['omittedChildren'], 1);
    });

    test('shows pending registrations first', () async {
      final tree = await json('inspect_scope_tree', {'limit': 33});
      final root = (tree['roots'] as List).single as Map;
      expect(
        (root['progress']['registrations'] as List).single['key'],
        'stuck',
      );

      final outline = await json('inspect_scope_tree', {
        'includeRegistrations': false,
      });
      final bare = (outline['roots'] as List).single as Map;
      expect(bare, isNot(contains('dependencies')));
      expect(
        (bare['progress']['registrations'] as List).single['key'],
        'stuck',
      );
      expect(outline['truncated'], isFalse);
    });

    test('continues from a returned scope', () async {
      final tree = await json('inspect_scope_tree', {
        'rootScopeId': 1,
        'limit': 2,
      });
      final root = (tree['roots'] as List).single as Map;
      expect((root['children'] as List).single['id'], 31);
      expect(root['omittedRegistrations'], 2);
    });
  });

  test(
    'a session address that is not UTF-8 is reported as not found',
    () async {
      await expectLater(
        client.readResource(
          ReadResourceRequest(uri: 'levit://sessions/%FF/snapshot'),
        ),
        throwsA(predicate((error) => '$error'.contains('Resource not found'))),
      );
    },
  );
}

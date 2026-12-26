/// @docImport 'package:stream_channel/stream_channel.dart';
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:dart_mcp/server.dart';
import 'package:levit_monitor/spi.dart';

import 'diagnostics.dart';
import 'session_store.dart';

part 'task_investigation.dart';

/// MCP protocol server exposing app-read-only Levit runtime inspection tools,
/// inspector-local conditional watches, and session snapshot resources over a
/// [StreamChannel].
///
/// Inspection tools never mutate the monitored application. Watch and baseline
/// management affect only the in-memory session store.
///
/// Successful calls provide the same JSON object as structured content and
/// text. Session-scoped results include `sessionId`, `connected` and `lastSeq`.
/// A disconnected session describes retained observations only.
///
/// Unknown arguments are rejected. Whole numbers may be written as `7.0`.
///
/// Exposes these runtime queries and inspector-local operations:
/// - `capture_baseline`: Freeze one connected session's lifecycle metadata.
///   Fails if already captured. Session eviction or a cursor rewind clears it.
/// - `compare_snapshot`: Compare with the retained observation without advancing
///   the baseline. Returns totals, changes, lifecycle leads and read-only
///   `nextQueries`. Sample limit per group defaults to 10 (1–50). Requires a baseline.
/// - `clear_baseline`: Release local metadata. Returns `cleared: false` if absent.
/// - `inspect_dependencies`: Search or navigate current one-hop relationships.
/// - `create_watch`, `list_watches`, `get_watch_hits`, `remove_watch`: Manage
///   instance-bound scalar comparisons in the inspector.
/// - `list_sessions`: Active and recently disconnected sessions.
/// - `inspect_scope_tree`: Live DI scope hierarchy, registrations, and cleanup
///   state (disconnected or cyclic parent chains are surfaced as fallback roots
///   without infinite recursion). Returns at most `limit` scopes plus
///   registrations (default 200, 1–2000), outer scopes first, and reports the
///   rest through `truncated`, `omittedChildren` and `omittedRegistrations`.
/// - `inspect_reactive_graph`: Redacted variables, dependency edges and listener
///   counts. Use `reactiveId` to inspect a single instance.
/// - `query_timeline`: Bounded history after `sinceSeq` through `untilSeq`
///   (inclusive) with drop accounting. Both bounds are optional.
/// - `inspect_task_tree`: Confirmed active offloads, group trees (depth-capped
///   by [maxTaskTreeDepth]) and newest execution summaries. Use `beforeSeq`
///   for older summaries (default 20, maximum 100 per call).
/// - `inspect_task_execution`: One exact `executionId` from retained transitions
///   and active isolate starts. Event pages default to the latest 50 (maximum
///   200). Pass `sinceSeq` for forward pages. Missing executions return an
///   error. Reading an execution never changes retention.
/// - `diagnose_runtime`: Deterministic report via [LevitRuntimeDiagnostics.analyze].
///   `nextQueries` suggests at most one read-only tool call per finding with
///   a concrete scope, reactive or error sequence. Calls are never run automatically.
///
/// Also exposes two MCP resources:
/// - `levit://sessions`: JSON list of session summaries.
/// - `levit://sessions/{sessionId}/snapshot`: Full JSON snapshot for a session.
///
/// {@category MCP Protocol}
final class LevitMcpProtocolServer extends MCPServer
    with ToolsSupport, ResourcesSupport {
  /// Session store queried by all tools and resources.
  final LevitSessionStore store;

  /// Maximum depth allowed when projecting task trees.
  final int maxTaskTreeDepth;

  static const _readOnlyAnnotations = {
    'readOnlyHint': true,
    'destructiveHint': false,
    'idempotentHint': true,
    'openWorldHint': false,
  };

  /// Creates an MCP protocol server bound to [channel] and [store].
  ///
  /// - [channel]: Line-delimited JSON-RPC transport (for example `stdioChannel`).
  /// - [store]: Multi-session telemetry store backing all tool and resource
  ///   queries.
  /// - [maxTaskTreeDepth]: Maximum recursion depth returned by
  ///   `inspect_task_tree` (defaults to `16`; throws [RangeError] if `< 1`).
  /// - [version]: Server implementation version advertised during the MCP
  ///   handshake (defaults to `'0.5.0'`).
  LevitMcpProtocolServer(
    super.channel, {
    required this.store,
    this.maxTaskTreeDepth = 16,
    String version = '0.5.0',
  }) : super.fromStreamChannel(
         implementation: Implementation(name: 'levit_mcp', version: version),
         instructions:
             'Start with list_sessions. Pin sessionId and check connected before '
             'treating findings as live. Use diagnose_runtime for triage, '
             'inspect_dependencies for graph links, or inspect_task_tree then '
             'inspect_task_execution for a specific run. Bound query_timeline '
             'with sequence numbers. Use capture_baseline before a lifecycle, '
             'compare_snapshot after teardown, then clear_baseline. Watches '
             'and baselines affect only this inspector.',
       ) {
    if (maxTaskTreeDepth < 1) {
      throw RangeError.value(maxTaskTreeDepth, 'maxTaskTreeDepth');
    }
    _registerTools();
    _registerInspectionTools();
    _registerResources();
  }

  /// Registers [tool], converting whole numbers sent as `7.0` to the [int] its
  /// schema declares. Validation accepts both spellings.
  @override
  void registerTool(
    Tool tool,
    FutureOr<CallToolResult> Function(CallToolRequest) impl, {
    bool validateArguments = true,
  }) {
    final integers = {
      for (final entry
          in (tool.inputSchema.properties ?? const <String, Schema>{}).entries)
        if (entry.value.type == JsonType.int) entry.key,
    };
    super.registerTool(tool, (request) {
      final args = request.arguments;
      if (args == null || !integers.any((name) => args[name] is double)) {
        return impl(request);
      }
      return impl(
        CallToolRequest(
          name: request.name,
          arguments: {
            for (final MapEntry(:key, :value) in args.entries)
              key:
                  value is double && integers.contains(key)
                      ? value.toInt()
                      : value,
          },
        ),
      );
    }, validateArguments: validateArguments);
  }

  void _registerTools() {
    final annotations = ToolAnnotations.fromMap(_readOnlyAnnotations);

    registerTool(
      Tool(
        name: 'list_sessions',
        description:
            'List connected and recently disconnected Levit runtime sessions '
            'with counts of scopes, dependencies, reactives, tasks, and errors.',
        inputSchema: Schema.object(additionalProperties: false),
        annotations: annotations,
      ),
      _handleListSessions,
    );

    registerTool(
      Tool(
        name: 'inspect_scope_tree',
        description:
            'Inspect the live Levit DI scope hierarchy, registrations, '
            'lifecycle flags, and pending initializations.',
        inputSchema: Schema.object(
          additionalProperties: false,
          properties: {
            'sessionId': Schema.string(
              description:
                  'Target session ID (optional when only one session exists).',
            ),
            'rootScopeId': Schema.int(
              description: 'Optional scope ID to use as the subtree root.',
            ),
            'includeRegistrations': Schema.bool(
              description:
                  'Include registered dependencies per scope (default: true).',
            ),
            'limit': Schema.int(
              description:
                  'Maximum scopes plus registrations returned (default: 200). '
                  'Outer scopes come first. When truncated, pass a returned '
                  'scope ID as rootScopeId to see more of it.',
              minimum: 1,
              maximum: 2000,
            ),
          },
        ),
        annotations: annotations,
      ),
      _handleInspectScopeTree,
    );

    registerTool(
      Tool(
        name: 'inspect_reactive_graph',
        description:
            'Inspect redacted reactive variables, LxComputed dependency edges, '
            'ownership metadata, and active listener counts.',
        inputSchema: Schema.object(
          additionalProperties: false,
          properties: {
            'sessionId': Schema.string(
              description:
                  'Target session ID (optional when only one session exists).',
            ),
            'ownerId': Schema.string(
              description: 'Filter to reactives matching exact ownerId.',
            ),
            'reactiveId': Schema.int(
              description: 'Exact live instance ID, even when names repeat.',
            ),
            'scopeId': Schema.int(
              description: 'Filter to reactives owned by a specific scope ID.',
            ),
            'nameContains': Schema.string(
              description:
                  'Case-insensitive substring filter on reactive name.',
            ),
            'orphansOnly': Schema.bool(
              description:
                  'Return only unowned reactives (missing or "?" ownerId).',
            ),
            'limit': Schema.int(
              description:
                  'Maximum variables returned (default: 100, max: 500).',
              minimum: 1,
              maximum: 500,
            ),
          },
        ),
        annotations: annotations,
      ),
      _handleInspectReactiveGraph,
    );

    registerTool(
      Tool(
        name: 'query_timeline',
        description:
            'Query bounded historical LevitMonitor events for a session with '
            'optional category, type, scope, reactive, and sequence filters.',
        inputSchema: Schema.object(
          additionalProperties: false,
          properties: {
            'sessionId': Schema.string(
              description:
                  'Target session ID (optional when only one session exists).',
            ),
            'category': Schema.string(
              description:
                  'Event category filter (e.g. di, state, log, custom).',
            ),
            'type': Schema.string(
              description:
                  'Exact event type filter (e.g. state_change, scope_create).',
            ),
            'scopeId': Schema.int(
              description: 'Match scope IDs, including compact scope progress.',
            ),
            'reactiveId': Schema.int(
              description:
                  'Match reactive IDs, including whole batches containing a matching entry.',
            ),
            ..._eventPageInputs,
          },
        ),
        annotations: annotations,
      ),
      _handleQueryTimeline,
    );

    registerTool(
      Tool(
        name: 'inspect_task_tree',
        description:
            'Find recent execution IDs, group trees and active isolate steps. '
            'Pass an executionId to inspect_task_execution for attempts and outcomes.',
        inputSchema: Schema.object(
          additionalProperties: false,
          properties: {
            'sessionId': Schema.string(
              description:
                  'Target session ID (optional when only one session exists).',
            ),
            'ownerPath': Schema.string(
              description: 'Optional exact ownerPath filter.',
            ),
            'taskId': Schema.string(
              description: 'Exact task ID filter for execution summaries only.',
            ),
            'limit': Schema.int(
              description: 'Maximum execution summaries (default 20).',
              minimum: 1,
              maximum: 100,
            ),
            'beforeSeq': Schema.int(
              description:
                  'Older summaries ending before this sequence. Use nextBeforeSeq.',
            ),
            'maxDepth': Schema.int(
              description:
                  'Maximum nesting depth to include '
                  '(default: ${maxTaskTreeDepth < 8 ? maxTaskTreeDepth : 8}, '
                  'max: $maxTaskTreeDepth).',
              minimum: 1,
              maximum: maxTaskTreeDepth,
            ),
          },
        ),
        annotations: annotations,
      ),
      _handleInspectTaskTree,
    );

    registerTool(
      Tool(
        name: 'diagnose_runtime',
        description:
            'Run deterministic runtime diagnostics on a Levit session to flag '
            'unowned reactives, closing scopes, pending initializations, high '
            'listener counts, recent errors, and dropped telemetry. '
            'Follow a finding with its session-scoped nextQueries entry. '
            'A disconnected session cannot confirm live health.',
        inputSchema: Schema.object(
          additionalProperties: false,
          properties: {
            'sessionId': Schema.string(
              description:
                  'Target session ID (optional when only one session exists).',
            ),
            'highListenerThreshold': Schema.int(
              description:
                  'Listener count threshold for warnings (default: 50).',
              minimum: 1,
            ),
          },
        ),
        annotations: annotations,
      ),
      _handleDiagnoseRuntime,
    );
  }

  void _registerInspectionTools() {
    final sessionId = Schema.string(
      description: 'Producer session. Optional for a single session.',
    );
    final watchId = Schema.int(description: 'Watch ID from create_watch.');
    void register(
      String name,
      String description,
      Map<String, Schema> properties,
      List<String> required,
      Map<String, dynamic> Function(LevitMcpSession, Map<String, Object?>)
      run, {
      bool mutating = false,
    }) {
      registerTool(
        Tool(
          name: name,
          description: description,
          inputSchema: Schema.object(
            additionalProperties: false,
            properties: {'sessionId': sessionId, ...properties},
            required: required,
          ),
          annotations: ToolAnnotations.fromMap({
            ..._readOnlyAnnotations,
            if (mutating) 'readOnlyHint': false,
            if (mutating) 'idempotentHint': false,
            if (name == 'remove_watch' || name == 'clear_baseline')
              'destructiveHint': true,
          }),
        ),
        (request) {
          final args = request.arguments ?? const <String, Object?>{};
          try {
            final resolved = store.resolveSession(
              _optionalString(args, 'sessionId'),
            );
            final session = resolved.session;
            if (session == null) return _errorResult(resolved.error!);
            return _sessionResult(session, run(session, args));
          } on StateError catch (e) {
            return _errorResult(e.message);
          } on FormatException catch (e) {
            return _errorResult(e.message);
          }
        },
      );
    }

    register(
      'capture_baseline',
      'Capture lifecycle metadata before reproducing an issue. Requires a connected '
          'session without an existing baseline. No application values are copied.',
      {},
      [],
      (s, a) {
        final baseline = s.captureBaseline();
        return {'baselineSeq': baseline.lastSeq, 'counts': baseline.counts};
      },
      mutating: true,
    );
    register(
      'compare_snapshot',
      'Compare the retained snapshot with capture_baseline. Inspect changes and '
          'lifecycle findings after teardown. Disconnected results are historical. '
          'Repeated comparisons keep the same baseline.',
      {
        'limit': Schema.int(
          minimum: 1,
          maximum: 50,
          description: 'Samples per change group or finding. Defaults to 10.',
        ),
      },
      [],
      (s, a) {
        final report = s.compareSnapshot(_optionalInt(a, 'limit') ?? 10);
        return {
          ...report.toJson(),
          'nextQueries': [
            for (final finding in report.findings)
              if (_nextQuery(s.sessionId, finding) case final query?) query,
          ],
        };
      },
    );
    register(
      'clear_baseline',
      'Release this session’s local comparison baseline. Safe to repeat.',
      {},
      [],
      (s, a) => {'cleared': s.clearBaseline()},
      mutating: true,
    );
    register(
      'inspect_task_execution',
      'Inspect one retained run by executionId, including retries, progress, cancellation '
          'and isolate steps. Task history survives ordinary timeline eviction.',
      {
        'executionId': Schema.string(
          description:
              'Exact executionId from inspect_task_tree in this session.',
          minLength: 1,
        ),
        ..._eventPageInputs,
      },
      ['executionId'],
      (s, a) => _TaskExecutions(s.snapshot).inspect(a),
    );
    register(
      'inspect_dependencies',
      'Search live nodes or follow one hop in either direction from an anchor ID.',
      {
        'anchor': Schema.string(),
        'query': Schema.string(),
        'limit': Schema.int(minimum: 1, maximum: 500),
      },
      [],
      (s, a) {
        final limit = (_optionalInt(a, 'limit') ?? 100).clamp(1, 500);
        final result = s.snapshot.inspectDependencies(
          anchor: _optionalString(a, 'anchor'),
          query: _optionalString(a, 'query') ?? '',
          limit: limit,
        );
        return {...result, 'truncated': result['total'] > limit};
      },
    );
    register(
      'create_watch',
      'Record future matching scalar changes to one live reactive in this MCP session.',
      {
        'reactiveId': Schema.int(),
        'operator': UntitledSingleSelectEnumSchema(
          values: ['==', '!=', '<', '<=', '>', '>='],
        ),
        'value': Schema.combined(
          anyOf: [Schema.num(), Schema.string(), Schema.bool(), Schema.nil()],
        ),
      },
      ['reactiveId', 'operator', 'value'],
      (s, a) {
        if (!s.connected) {
          throw StateError('Reconnect the producer before arming a watch.');
        }
        return s.watchList
            .create(
              s.snapshot,
              a['reactiveId'] as int,
              a['operator'] as String,
              a['value'],
            )
            .toJson();
      },
      mutating: true,
    );
    register(
      'list_watches',
      'List active and ended watches in this MCP session.',
      {},
      [],
      (s, a) => {
        'watches': [for (final w in s.watchList.watches) w.toJson()],
      },
    );
    register(
      'get_watch_hits',
      'Read the latest 50 matches, their preceding context and dropped-hit count.',
      {'watchId': watchId},
      ['watchId'],
      (s, a) => s.watchList.get(a['watchId'] as int).toJson(includeHits: true),
    );
    register(
      'remove_watch',
      'Remove an inspector-local watch and its retained hits.',
      {'watchId': watchId},
      ['watchId'],
      (s, a) {
        final id = a['watchId'] as int;
        s.watchList.remove(id);
        return {'removed': id};
      },
      mutating: true,
    );
  }

  void _registerResources() {
    addResource(
      Resource(
        uri: 'levit://sessions',
        name: 'sessions',
        description: 'Summary index of connected and recent Levit sessions.',
        mimeType: 'application/json',
      ),
      (request) => ReadResourceResult(
        contents: [
          TextResourceContents(
            uri: request.uri,
            mimeType: 'application/json',
            text: _encodeJson({
              'sessions': store.sessions.map((s) => s.toSummaryJson()).toList(),
            }),
          ),
        ],
      ),
    );

    addResourceTemplate(
      ResourceTemplate(
        uriTemplate: 'levit://sessions/{sessionId}/snapshot',
        name: 'session_snapshot',
        description: 'Current redacted LevitStateSnapshot for a session.',
        mimeType: 'application/json',
      ),
      (request) {
        const prefix = 'levit://sessions/';
        const suffix = '/snapshot';
        if (!request.uri.startsWith(prefix) || !request.uri.endsWith(suffix)) {
          return null;
        }
        final encodedId = request.uri.substring(
          prefix.length,
          request.uri.length - suffix.length,
        );
        if (encodedId.isEmpty) return null;
        final String sessionId;
        try {
          sessionId = Uri.decodeComponent(encodedId);
        } on ArgumentError {
          return null;
        } on FormatException {
          return null; // Valid escapes that are not UTF-8.
        }
        final session = store[sessionId];
        if (session == null) return null;
        return ReadResourceResult(
          contents: [
            TextResourceContents(
              uri: request.uri,
              mimeType: 'application/json',
              text: _encodeJson({
                'session': session.toSummaryJson(),
                'snapshot': session.snapshot.toJson(),
              }),
            ),
          ],
        );
      },
    );
  }

  CallToolResult _handleListSessions(CallToolRequest request) {
    final sessions = store.sessions.map((s) => s.toSummaryJson()).toList();
    return _jsonResult({'sessions': sessions, 'total': sessions.length});
  }

  CallToolResult _runValidated(
    CallToolRequest request,
    CallToolResult Function(Map<String, Object?> args) run,
  ) => run(request.arguments ?? const <String, Object?>{});

  CallToolResult _handleInspectScopeTree(CallToolRequest request) =>
      _runValidated(request, (args) {
        final resolved = store.resolveSession(
          _optionalString(args, 'sessionId'),
        );
        if (resolved.session == null) {
          return _errorResult(resolved.error!);
        }
        final session = resolved.session!;
        final snapshot = session.snapshot;
        final includeRegistrations =
            _optionalBool(args, 'includeRegistrations') ?? true;
        final rootScopeId = _optionalInt(args, 'rootScopeId');

        final depsByScope = <int, List<Map<String, dynamic>>>{};
        if (includeRegistrations) {
          for (final dep in snapshot.dependencies.values) {
            depsByScope.putIfAbsent(dep.scopeId, () => []).add(dep.toJson());
          }
        }

        final childrenByParent = <int?, List<LevitScopeModel>>{};
        for (final scope in snapshot.scopes.values) {
          final parentKey =
              (scope.parentScopeId != null &&
                      snapshot.scopes.containsKey(scope.parentScopeId))
                  ? scope.parentScopeId
                  : null;
          childrenByParent.putIfAbsent(parentKey, () => []).add(scope);
        }

        final List<LevitScopeModel> roots;
        if (rootScopeId != null) {
          final root = snapshot.scopes[rootScopeId];
          if (root == null) {
            return _errorResult(
              'Scope $rootScopeId not found in session "${session.sessionId}".',
            );
          }
          roots = [root];
        } else {
          roots = [...?childrenByParent[null]];
        }

        // Outline the tree breadth first, so that a limit keeps outer scopes.
        // Scopes in a parent cycle are unreachable and become extra roots.
        final children = <int, List<LevitScopeModel>>{};
        final outline = <int, LevitScopeModel>{};
        void visit(Iterable<LevitScopeModel> starts) {
          final queue = ListQueue.of(starts);
          while (queue.isNotEmpty) {
            final scope = queue.removeFirst();
            final next = [
              for (final child
                  in childrenByParent[scope.id] ?? const <LevitScopeModel>[])
                if (!outline.containsKey(child.id)) child,
            ];
            children[scope.id] = next;
            for (final child in next) {
              outline[child.id] = child;
            }
            queue.addAll(next);
          }
        }

        for (final root in roots) {
          outline[root.id] = root;
        }
        visit(roots);
        if (rootScopeId == null) {
          for (final scope in snapshot.scopes.values) {
            if (outline.containsKey(scope.id)) continue;
            roots.add(scope);
            outline[scope.id] = scope;
            visit([scope]);
          }
        }

        final limit = _optionalInt(args, 'limit') ?? 200;
        final returned = outline.values.take(limit).toList();
        final nodes = <int, Map<String, dynamic>>{};
        var remaining = limit - returned.length;
        var registrationCount = 0;
        var returnedRegistrations = 0;
        for (final scope in returned) {
          final dependencies = depsByScope[scope.id] ?? const [];
          final progress = scope.progress;
          final registrations = switch (progress['registrations']) {
            final List all => all,
            _ => const [],
          };
          final rows = [
            // Unfinished work is the likely reason to inspect a scope.
            ...registrations.where(_isPending),
            if (includeRegistrations)
              ...registrations.where((row) => !_isPending(row)),
          ];
          final total = max(dependencies.length, rows.length);
          final shown = min(total, remaining);
          remaining -= shown;
          registrationCount += total;
          returnedRegistrations += shown;
          final ownedChildren = progress['ownedChildren'];
          nodes[scope.id] = {
            'id': scope.id,
            'name': scope.name,
            'parentScopeId': scope.parentScopeId,
            if (progress.isNotEmpty)
              'progress': {
                ...progress,
                if (registrations.length > shown)
                  'registrations': rows.take(shown).toList(),
                if (ownedChildren is List && ownedChildren.length > limit)
                  'ownedChildren': ownedChildren.take(limit).toList(),
              },
            if (includeRegistrations)
              'dependencies': dependencies.take(shown).toList(),
            if (total > shown) 'omittedRegistrations': total - shown,
          };
        }
        // Children always follow their parent in the outline.
        for (final scope in returned.reversed) {
          final all = children[scope.id]!;
          final shown = [
            for (final child in all)
              if (nodes[child.id] case final node?) node,
          ];
          nodes[scope.id]!.addAll({
            'children': shown,
            if (all.length > shown.length)
              'omittedChildren': all.length - shown.length,
          });
        }

        return _sessionResult(session, {
          if (rootScopeId == null) 'scopeCount': snapshot.scopes.length,
          'returnedScopes': returned.length,
          'returnedRegistrations': returnedRegistrations,
          'truncated':
              outline.length > returned.length ||
              registrationCount > returnedRegistrations,
          'roots': [
            for (final root in roots)
              if (nodes[root.id] case final node?) node,
          ],
        });
      });

  static bool _isPending(Object? registration) =>
      registration is Map &&
      registration['pendingInitializations'] is int &&
      registration['pendingInitializations'] > 0;

  CallToolResult _handleInspectReactiveGraph(
    CallToolRequest request,
  ) => _runValidated(request, (args) {
    final resolved = store.resolveSession(_optionalString(args, 'sessionId'));
    if (resolved.session == null) {
      return _errorResult(resolved.error!);
    }
    final session = resolved.session!;
    final snapshot = session.snapshot;
    final reactiveId = _optionalInt(args, 'reactiveId');
    final ownerId = _optionalString(args, 'ownerId');
    final scopeId = _optionalInt(args, 'scopeId');
    final nameContains = _optionalString(args, 'nameContains')?.toLowerCase();
    final orphansOnly = _optionalBool(args, 'orphansOnly') ?? false;
    final limit = (_optionalInt(args, 'limit') ?? 100).clamp(1, 500);

    final matched = <LevitReactiveModel>[];
    for (final variable in snapshot.variables.values) {
      if (reactiveId != null && variable.id != reactiveId) continue;
      if (ownerId != null && variable.ownerId != ownerId) continue;
      if (scopeId != null && variable.scopeId != scopeId) continue;
      if (nameContains != null &&
          !variable.name.toLowerCase().contains(nameContains)) {
        continue;
      }
      if (orphansOnly &&
          variable.ownerId != null &&
          variable.ownerId!.isNotEmpty &&
          variable.ownerId != '?') {
        continue;
      }
      matched.add(variable);
    }

    final sliced = matched.take(limit).toList();
    final edges = <Map<String, int>>[];
    for (final v in sliced) {
      for (final depId in v.dependencies) {
        edges.add({'from': depId, 'to': v.id});
      }
    }

    return _sessionResult(session, {
      'totalMatched': matched.length,
      'truncated': matched.length > sliced.length,
      'droppedVariables': snapshot.droppedVariables,
      'reactiveDetailsAvailable': snapshot.supportsReactiveDetails,
      'variables': sliced.map((v) => v.toJson()).toList(),
      'edges': edges,
    });
  });

  CallToolResult _handleQueryTimeline(CallToolRequest request) => _runValidated(
    request,
    (args) {
      final resolved = store.resolveSession(_optionalString(args, 'sessionId'));
      if (resolved.session == null) {
        return _errorResult(resolved.error!);
      }
      final session = resolved.session!;
      final snapshot = session.snapshot;
      final category = _optionalString(args, 'category');
      final type = _optionalString(args, 'type');
      final scopeId = _optionalInt(args, 'scopeId');
      final reactiveId = _optionalInt(args, 'reactiveId');
      return _sessionResult(session, {
        'historyComplete': false,
        'droppedHistoryEvents': snapshot.droppedHistoryEvents,
        ...LevitStateSnapshot.timelinePage(
          _through(snapshot.events, args),
          limit: (_optionalInt(args, 'limit') ?? 50).clamp(1, 200),
          sinceSeq: _optionalInt(args, 'sinceSeq'),
          category: category,
          type: type,
          scopeId: scopeId,
          reactiveId: reactiveId,
        ),
      });
    },
  );

  CallToolResult _handleInspectTaskTree(
    CallToolRequest request,
  ) => _runValidated(request, (args) {
    final resolved = store.resolveSession(_optionalString(args, 'sessionId'));
    if (resolved.session == null) {
      return _errorResult(resolved.error!);
    }
    final session = resolved.session!;
    final ownerPath = _optionalString(args, 'ownerPath');
    final depthLimit = (_optionalInt(args, 'maxDepth') ?? 8).clamp(
      1,
      maxTaskTreeDepth,
    );

    final snapshot = session.snapshot;
    final trees = snapshot.taskTrees;
    final executions = _TaskExecutions(snapshot);
    final workers =
        snapshot.activeIsolates.values
            .map((e) => e.data['attributes'])
            .whereType<Map>()
            .where((a) => ownerPath == null || a['ownerPath'] == ownerPath)
            .toList();
    if (ownerPath != null &&
        !trees.containsKey(ownerPath) &&
        workers.isEmpty &&
        !executions.hasOwner(ownerPath)) {
      return _errorResult(
        'Task tree for "$ownerPath" not found in session "${session.sessionId}".',
      );
    }
    return _sessionResult(session, {
      if (ownerPath == null) 'count': trees.length,
      'taskTrees': {
        for (final entry in trees.entries)
          if (ownerPath == null || ownerPath == entry.key)
            entry.key: _boundDepth(entry.value, depthLimit),
      },
      'activeIsolates': snapshot.supportsIsolateActivity ? workers : null,
      ...executions.summaries(args),
    });
  });

  CallToolResult _handleDiagnoseRuntime(
    CallToolRequest request,
  ) => _runValidated(request, (args) {
    final resolved = store.resolveSession(_optionalString(args, 'sessionId'));
    if (resolved.session == null) {
      return _errorResult(resolved.error!);
    }
    final session = resolved.session!;
    final rawThreshold =
        _optionalInt(args, 'highListenerThreshold') ??
        LevitRuntimeDiagnostics.defaultHighListenerThreshold;
    final threshold = rawThreshold < 1 ? 1 : rawThreshold;
    final findings = LevitRuntimeDiagnostics.analyze(
      session,
      highListenerThreshold: threshold,
    );

    return _sessionResult(session, {
      'healthy': session.connected && findings.isEmpty,
      'findingCount': findings.length,
      'findings': findings.map((f) => f.toJson()).toList(),
      'nextQueries': [
        for (final finding in findings)
          if (_nextQuery(session.sessionId, finding) case final query?) query,
      ],
    });
  });

  static Map<String, Object?>? _nextQuery(
    String sessionId,
    LevitDiagnosticFinding finding,
  ) {
    Map<String, Object?> call(String name, Map<String, Object?> args) => {
      'findingCode': finding.code,
      'name': name,
      'arguments': {'sessionId': sessionId, ...args},
    };

    final details = finding.details;
    switch (finding.code) {
      case 'persistent_closing_scopes':
      case 'persistent_pending':
      case 'factory_growth':
        final sample = details['sample'].first;
        return call('inspect_scope_tree', {
          'rootScopeId': sample['scopeId'] ?? sample['id'],
        });
      case 'persistent_isolates':
        return call('inspect_task_execution', {
          'executionId': details['sample'].first['executionId'],
        });
      case 'pending_initializations':
      case 'closing_scopes':
        return call('inspect_scope_tree', {
          'rootScopeId': details['scopes'].first['id'],
        });
      case 'unowned_reactives':
      case 'high_listener_count':
      case 'listener_growth':
      case 'new_unowned_listeners':
      case 'cleanup_registration_lost':
        final sample = details['sample'] ?? details['variables'];
        return call('inspect_reactive_graph', {
          'reactiveId': sample.first['id'],
        });
      case 'recent_errors':
        // Bounded history may already have evicted this error. Never return
        // a newer event as evidence for the reported sequence.
        if (details['recent'].last['seq'] case final int seq) {
          return call('query_timeline', {'sinceSeq': seq - 1, 'untilSeq': seq});
        }
    }
    return null;
  }

  static String? _optionalString(Map<String, Object?> args, String name) =>
      args[name] is String ? args[name] as String : null;

  static int? _optionalInt(Map<String, Object?> args, String name) =>
      args[name] is int ? args[name] as int : null;

  static bool? _optionalBool(Map<String, Object?> args, String name) =>
      args[name] is bool ? args[name] as bool : null;

  static Object? _boundDepth(Object? value, int remainingDepth) {
    if (value is Map) {
      if (remainingDepth <= 0) return const {'truncated': true};
      return {
        for (final entry in value.entries)
          entry.key.toString(): _boundDepth(entry.value, remainingDepth - 1),
      };
    }
    if (value is List) {
      if (remainingDepth <= 0) return const ['<truncated>'];
      return [for (final item in value) _boundDepth(item, remainingDepth - 1)];
    }
    return value;
  }

  static CallToolResult _sessionResult(
    LevitMcpSession session,
    Map<String, Object?> payload,
  ) => _jsonResult({
    'sessionId': session.sessionId,
    'connected': session.connected,
    'lastSeq': session.snapshot.lastSeq,
    ...payload,
  });

  static CallToolResult _jsonResult(Map<String, Object?> payload) =>
      CallToolResult(
        structuredContent: payload,
        content: [TextContent(text: jsonEncode(payload))],
      );

  static CallToolResult _errorResult(String message) =>
      CallToolResult(isError: true, content: [TextContent(text: message)]);

  static String _encodeJson(Object payload) =>
      const JsonEncoder.withIndent('  ').convert(payload);
}

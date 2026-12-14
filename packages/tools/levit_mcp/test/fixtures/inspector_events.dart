// One producer stream for the MCP and Flutter inspector tests. The scope is
// idle but one registration is rolling back a failed factory result.
const pendingFactory = <String, dynamic>{
  'sessionId': 'field',
  'seq': 1,
  'timestamp': '2026-01-01T00:00:00.000Z',
  'category': 'di',
  'type': 'scope_progress',
  'version': 1,
  'scope': [
    7,
    'editor',
    0,
    0,
    [],
    [],
    [
      ['Editor#default', 'Editor', null, 5, 1, 0],
      ['Store#default', 'Store', null, 0, 0, 1],
    ],
  ],
};

const quantityBatch = <String, dynamic>{
  'sessionId': 'field',
  'seq': 2,
  'timestamp': '2026-01-01T00:00:00.001Z',
  'category': 'state',
  'type': 'batch',
  'entries': [
    {'reactiveId': '42', 'newValue': '1', 'ownerId': '7:Editor'},
    {'reactiveId': 42, 'newValue': '2', 'ownerId': '7:Editor'},
    {
      'reactiveId': 43,
      'newValue': '***',
      'isSensitive': true,
      'ownerId': '7:Editor',
    },
  ],
};

const failedEditorSummary = <String, dynamic>{
  'seq': 3,
  'timestamp': '2026-01-01T00:00:00.002Z',
  'type': 'di_instance_init_failed',
  'scopeId': 7,
  'key': 'Editor',
};

const failedEditor = <String, dynamic>{
  ...failedEditorSummary,
  'sessionId': 'field',
  'category': 'di',
  'scopeName': 'editor',
  'isLazy': true,
  'isFactory': true,
  'isAsync': false,
  'permanent': false,
  'isInstantiated': false,
  'ownedInstances': 0,
};

// Apply after pendingFactory and quantityBatch. The editor gains a listener
// and two factory instances while one registration still has pending work.
const editorGrowth = <Map<String, dynamic>>[
  {
    'sessionId': 'field',
    'seq': 3,
    'timestamp': '2026-01-01T00:00:00.003Z',
    'category': 'state',
    'type': 'listener_add',
    'reactiveId': 42,
  },
  {
    'sessionId': 'field',
    'category': 'di',
    'type': 'scope_progress',
    'version': 1,
    'seq': 4,
    'timestamp': '2026-01-01T00:00:00.004Z',
    'scope': [
      7,
      'editor',
      0,
      0,
      [],
      [],
      [
        ['Editor#default', 'Editor', null, 5, 1, 2],
        ['Store#default', 'Store', null, 0, 0, 1],
      ],
    ],
  },
];

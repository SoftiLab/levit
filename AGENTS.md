# Agent instructions

When building, refactoring, reviewing, documenting, or explaining Levit code in
this repository, follow the guides in [`docs/contributing/`](./docs/contributing/README.md)
before improvising patterns.

## Which doc to read

| Situation | Document |
| :-- | :-- |
| Routine edits, quick orientation | [`docs/contributing/QUICK_REFERENCE.md`](./docs/contributing/QUICK_REFERENCE.md) |
| Scopes, stores, async DI, middleware, unfamiliar APIs | [`docs/contributing/ARCHITECTURE_AND_PATTERNS.md`](./docs/contributing/ARCHITECTURE_AND_PATTERNS.md) |
| SDK/Melos setup, CI checks, testing & naming rules, release checks | [`docs/contributing/DEVELOPMENT_AND_TESTING.md`](./docs/contributing/DEVELOPMENT_AND_TESTING.md) |
| Public API DartDoc, READMEs, guides, and change propagation | [`docs/contributing/DOCUMENTATION_STANDARDS.md`](./docs/contributing/DOCUMENTATION_STANDARDS.md) |
| Runnable reference patterns | [`examples/`](./examples) |
| Public API details | Inline DartDoc + package READMEs |

Start with [`docs/contributing/QUICK_REFERENCE.md`](./docs/contributing/QUICK_REFERENCE.md). Open the deeper guides in `docs/contributing/` when the quick reference is not enough.

## Core rules (always)

1. Identify the lifetime boundary first (app, route, feature, subtree, test).
2. Prefer kit imports: `levit_flutter` (Flutter) or `levit` (pure Dart).
3. In Flutter widgets, resolve deps with `context.levit.find` — not bare
   `Levit.find` when an `LScope` is in the tree.
4. Auto-linking is enabled by default in both Flutter and pure Dart; use `own(...)`
   primarily for external disposables (Flutter controllers, timers, stream
   subscriptions, third-party clients) and `lx*` shorthands (`lxComputed`,
   `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`)
   for `late final` Levit fields.
5. Keep business logic in controllers/stores; keep widgets thin.
6. Use `LWatch` for focused reactive rebuilds.

## Test naming

Name test files, groups, and cases after the behavior and expected outcome they
verify (for example `middleware_token_removal_test.dart` and
`removing middleware clears its tokens`). Do not use `coverage` (any case),
generic labels such as `Final Gaps`, or source-line numbers. CI enforces this
with `dart run scripts/check_test_names.dart`. See
[`docs/contributing/DEVELOPMENT_AND_TESTING.md`](./docs/contributing/DEVELOPMENT_AND_TESTING.md#testing--semantic-naming-rules).

## Documentation

1. Document behavioral contracts on every public symbol and member (defaults,
   bounds, sync vs async exceptions, disposal/cancellation/idempotency, reactive
   vs untracked reads, observer error isolation).
2. Tag every exported top-level symbol with `{@category <Name>}` matching the
   package's `dartdoc_options.yaml`.
3. Use valid `[Symbol]` links (`[Zone.handleUncaughtError]`, `[LxStatus]`
   without `<T>`), target library files (never `part` files) in `@docImport`,
   qualify links in shared `{@template}` blocks (`[LevitScope.dispose]`), wrap
   `<T>` in backticks, and specify a language on every fenced code block.
4. Mark `spi.dart` APIs with `{@category SPI}` and internal/unstable notices;
   show explicit sub-barrel imports (`utilities.dart`, `tasks.dart`,
   `levit_testing.dart`) when snippets use them.
5. Do not add resolution-dependent doc lints (`comment_references`,
   `public_member_api_docs`) to `analysis_options.yaml` — they break
   unresolved-import source-only analysis (`scripts/check_source_lints.dart` and
   CodeFactor) and are enforced instead by `scripts/check_docs.dart`.
6. Follow the [Change-Propagation Matrix](./docs/contributing/DOCUMENTATION_STANDARDS.md#change-propagation-matrix)
   and [Positioning, Style & Anti-Accretion Rules](./docs/contributing/DOCUMENTATION_STANDARDS.md#positioning-style--anti-accretion-rules)
   so package READMEs, runnable examples, `docs/using/`, `skills/levit/`, and
   `docs/contributing/` stay readable, strength-led, and free of release-note accretion.

## Repo checks

```bash
melos run format
melos run analyze --no-select
melos run test --no-select
melos run test:flutter --no-select
melos run doc:check
melos run ci --no-select
```

See [`docs/contributing/DOCUMENTATION_STANDARDS.md`](./docs/contributing/DOCUMENTATION_STANDARDS.md)
and [`docs/contributing/DEVELOPMENT_AND_TESTING.md`](./docs/contributing/DEVELOPMENT_AND_TESTING.md)
for full checklists.

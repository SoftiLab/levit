# Documentation Standards

Standards and verification rules for inline DartDoc, package READMEs, runnable examples, guides, and AI skill files across the Levit monorepo. Both human contributors and AI coding agents must follow these rules whenever adding or changing public APIs, tools, or behavior.

---

## DartDoc Authoring Checklist

Document **behavioral contracts**, not just restatements of symbol names.

### Library Directives (`library;`)
- Summarize the library's purpose and primary exported symbols.
- List sibling entry points when applicable (`utilities.dart`, `tasks.dart`, `levit_testing.dart`, `levit_monitor_io.dart`, `spi.dart`).
- Include a minimal, compilable usage snippet on primary package barrels.
- Place `@docImport` directives directly on the `library;` doc block (never dangling above an `import`/`export`).

### Types (`class`, `mixin`, `extension`, `enum`, `typedef`)
- State the type's role, ownership/lifetime boundary, and when to choose it over sibling types (include **"See also"** `[Symbol]` links across related primitives such as `LWatch` / `LBuilder` / `LSelectorBuilder` / `LStatusBuilder` / `LView` / `LScopedView` / `LScope`).
- Document platform, isolate, or concurrency constraints (e.g., top-level/static isolate entrypoints, web vs IO transport auth differences).
- Add a concise, compilable code example on high-traffic classes, mixins, and extensions.

### Members (Constructors, Methods, Getters, Setters, Fields)
Explicitly document:
- **Defaults and validation bounds** (e.g., `maxEntries = 512`, `RangeError` when `< 1`, `ArgumentError` for negative durations).
- **Synchronous vs asynchronous errors** (distinguish exceptions thrown synchronously at call time from errors completing a returned `Future`).
- **Lifecycle, idempotency, and re-entrancy guards** (post-close no-op vs `StateError`, self-disposal guards, cleanup aggregation into `LxCleanupException` / `LevitDisposalException`, drain-before-close ordering).
- **Reactive tracking semantics** (whether reading a getter subscribes the active observer or uses `Lx.untracked`).
- **Callback error isolation** (whether observer callbacks are caught and ignored vs rethrown or replacing task failures).

### Enum Values
- Document the exact conditions that trigger or accept each value; never conflate sibling policies (for example, `superseded` applies to `LevitTaskConflictPolicy.restart`, not `coalesceLatest`).

---

## DartDoc Syntax, Links, Macros & Categories

### `{@category ...}` Discipline
- Every exported top-level symbol in all 11 publishable packages **must** have a `{@category <Name>}` tag matching a category declared in that package's `dartdoc_options.yaml`.
- When re-exporting symbols from another package (such as `spi.dart` symbols re-exported by `levit_mcp`), `dart doc` renders the badge under the declaring package's topic name—declare that topic name in the re-exporting package's `dartdoc_options.yaml`.
- Do not leave any exported top-level symbol without a category tag; `scripts/check_docs.dart` fails CI if any symbol is missing a category or uses an undeclared category name.

### `@docImport` Rules
- Always target a **library** file (for example `/// @docImport '../../levit_monitor.dart';`), **never** a `part` file.

### `{@template}` and `{@macro}` Reuse
- Use `{@template ...}` / `{@macro ...}` to keep mirrored facade APIs in sync (e.g., `LevitScope` and `Ls`, `Levit` and `LevitScope`, constructor families such as `LxWorker.new` / `LxWorker.withContext`).
- Whenever a `{@template}` expands inside a different class, qualify member links with their declaring type (write `[LevitScope.dispose]`, not bare `[dispose]`).

### Links, Generics & Code Fences
- Prefer `[Symbol]` links over bare backticks whenever the symbol is in scope or imported via `@docImport`.
- Reference methods on types, not instance getters: write `[Zone.handleUncaughtError]` on `[Zone.current]`, **never** `[Zone.current.handleUncaughtError]`.
- Omit type arguments inside doc-reference brackets: write `[LxStatus]`, **never** `[LxStatus<T>]`.
- Wrap generic notation like `<T>` in backticks outside fenced blocks to satisfy `unintended_html_in_doc_comment`.
- Always specify a language on fenced code blocks (`dart`, `bash`, `yaml`, `json`, `text`) to satisfy `missing_code_block_language_in_doc_comment`.
- Respect package dependency boundaries: zero-dependency packages such as `levit_reactive` do **not** depend on `package:meta`, so never add `@protected` there.

---

## Positioning, Style & Anti-Accretion Rules

- **Strength-led framing:** Describe Levit through its own contracts, readability, lifecycle safety, and developer/AI tooling. Do not frame documentation around comparisons to other state management frameworks.
- **Anti-accretion rule:** Version-specific breaking changes, deprecation timelines (such as `showWaiting` → `emitWaitingOnRecompute`), and release-by-release deltas belong **only** in [`docs/using/UPGRADING.md`](../using/UPGRADING.md), `CHANGELOG.md`, and DartDoc `@Deprecated` annotations. Never append release-note paragraphs to `README.md`, `docs/using/ONBOARDING.md`, `docs/using/ADVANCED.md`, package READMEs, or `skills/levit/` reference files.
- **No SPI internals in user READMEs:** Keep `spi.dart` hooks in inline DartDoc and [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) rather than user-facing package READMEs.
- **Canonical readable Dart idioms:**
  - Prefer `count()` for concise reactive reads in expressions, widgets, and computeds; use `count.value = next` for writes (mention `.value` once as the write setter and optional explicit read).
  - Use block bodies in `void` registration callbacks (`configure: (scope) { scope.put(MyController.new); }`) rather than arrow bodies that require explicit type arguments to avoid `put<void>`.
  - Lead with `LevitController` as the primary logic owner; present `LevitStore` as the lightweight shared or overridable state recipe.
  - Centralize full tables (the 12-rule `levit_lints` catalog, SDK minimum matrices, and version upgrade checklists) in their canonical pages and link to them instead of duplicating them across READMEs.

## SPI, Kit Entry Points & Terminology Standards

- **SPI libraries (`spi.dart`):** Tag exported symbols with `{@category SPI}` and include an explicit stability notice stating that `spi.dart` is an internal cross-package hook that may change in any release and should not be imported by application code.
- **Kit vs utility layer:** Present `levit` as the recommended single-import kit for pure-Dart apps and `levit_dart` as the underlying pure-Dart utility layer re-exported by both `levit` and `levit_flutter`.
- **Sub-barrel imports:** Whenever a snippet uses a symbol from `utilities.dart`, `tasks.dart`, `levit_testing.dart`, or `levit_monitor_io.dart` (such as `LevitIsolateTaskContext`, `lxAsyncMap`, `LevitTestScope`, or `LevitFileTransport`), show the import explicitly.
- **Default auto-linking:** Auto-linking is enabled by default in both Flutter and pure Dart—never show redundant `Levit.enableAutoLinking()` calls in standard examples. Use `lx*` shorthands for `late final` Levit fields and `own(...)` for external disposables (noting that Flutter `ChangeNotifier` subclasses dispose automatically via `own(...)`).
- **Sensitive state:** Recommend construction-time `LxVar(value, isSensitive: true)` over calling `.sensitive()` afterward so the initial value is never emitted unredacted.
- **MCP terminology:** Describe `levit_mcp` as **app-read-only** (never mutating monitored application state) while noting accurately that conditional watches (`create_watch` / `remove_watch`) mutate inspector-local state inside the MCP server process.

---

## Change-Propagation Matrix

When making any change below, update **all** listed documentation surfaces in the same change:

| Change Made | Required Documentation Updates |
| :--- | :--- |
| Add or modify a public API or its behavior | Inline DartDoc (`{@category ...}`, contracts, links), package `README.md`, package `example/` if affected, [`docs/using/STABILITY.md`](../using/STABILITY.md) if stable/experimental surface changes |
| Add or modify a kit barrel or sub-barrel (`utilities.dart`, `tasks.dart`, `levit_testing.dart`) | Barrel library DartDoc, kit `README.md`, [`docs/using/ONBOARDING.md`](../using/ONBOARDING.md), [`skills/levit/SKILL.md`](../../skills/levit/SKILL.md), [Quick Reference](QUICK_REFERENCE.md), [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) |
| Add or modify a `levit_lints` rule | Rule DartDoc (Bad/Good + Behavior & limits), [`packages/tools/levit_lints/README.md`](../../packages/tools/levit_lints/README.md), `packages/tools/levit_lints/example/example.dart`, [`docs/using/AI_WORKFLOW.md`](../using/AI_WORKFLOW.md) if workflow changes, [`skills/levit/references/testing_and_lints.md`](../../skills/levit/references/testing_and_lints.md), [Quick Reference](QUICK_REFERENCE.md), [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) |
| Add or modify a `levit_mcp` CLI flag, tool, or resource | Inline DartDoc (`config.dart` / `mcp_tools.dart`), [`packages/tools/levit_mcp/README.md`](../../packages/tools/levit_mcp/README.md), [`docs/using/AI_WORKFLOW.md`](../using/AI_WORKFLOW.md) if workflow changes, [`skills/levit/references/monitoring_and_mcp.md`](../../skills/levit/references/monitoring_and_mcp.md), [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) |
| Add or modify a `levit_devtools` option or protocol constant | Inline DartDoc (`levit_devtools.dart` / `vm_service_transport.dart`), [`packages/tools/levit_devtools/README.md`](../../packages/tools/levit_devtools/README.md), [`skills/levit/references/monitoring_and_mcp.md`](../../skills/levit/references/monitoring_and_mcp.md) |
| Change SDK / Flutter version minimums or `.fvmrc` | [`docs/using/SDK_COMPATIBILITY.md`](../using/SDK_COMPATIBILITY.md), [Development & Testing](DEVELOPMENT_AND_TESTING.md), affected package `README.md`, root [`README.md`](../../README.md), [Quick Reference](QUICK_REFERENCE.md), [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) |
| Add or rename a runnable example in `examples/` | Root [`README.md`](../../README.md), [Development & Testing](DEVELOPMENT_AND_TESTING.md), [`docs/using/ONBOARDING.md`](../using/ONBOARDING.md), [Quick Reference](QUICK_REFERENCE.md), [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) |
| Introduce new domain terminology in docs | Verify against `cspell.jsonc` (CI runs CSpell in strict mode) and add approved domain terms if needed |

---

## Runnable Examples & Code Snippets

- Every code snippet in DartDoc, READMEs, guides, and skills must compile against current signatures (e.g., `Levit.createScope('app')`, `LScope(configure: ...)`, `LevitRetryPolicy(shouldRetry: ...)`).
- Always `await` cleanup and disposal in examples (`await scope.dispose()`, `await rx.close()`, `await loopEngine.stopService(...)`, `await LevitMonitor.detach()`).
- In Flutter examples using `LevitLoopLifecycleMixin`, keep user pause separate from lifecycle bulk pause by using per-service `pauseService`/`resumeService` for user controls.
- Execute every modified pure-Dart package example with `dart run <example-path>` and verify exit code `0`.

---

## Automated Enforcement & CodeFactor Compatibility

Documentation quality is enforced through **two complementary layers** so both full CI and CodeFactor stay clean:

1. **Syntactic doc lints in [`analysis_options.yaml`](../../analysis_options.yaml):**
   - `dangling_library_doc_comments: true`
   - `missing_code_block_language_in_doc_comment: true`
   - `unintended_html_in_doc_comment: true`
   - **Do not** add resolution-dependent doc lints (`comment_references`, `public_member_api_docs`) to `analysis_options.yaml`: [`scripts/check_source_lints.dart`](../../scripts/check_source_lints.dart) and CodeFactor run `dart analyze` with application imports unresolved, where those two rules emit hundreds of false positives on cross-package doc links and `@override` members.
2. **Resolved DartDoc & Markdown validation in [`scripts/check_docs.dart`](../../scripts/check_docs.dart) (`melos run doc:check`):**
   - Runs `dart doc --validate-links` with strict `errors:` (`broken-link`, `unresolved-doc-reference`, `ambiguous-reexport`, `missing-code-block-language`, `unknown-directive`) and `linkToSource:` in all 11 publishable packages' `dartdoc_options.yaml`.
   - Verifies every exported top-level symbol has a declared `{@category ...}` badge.
   - Verifies every exported public API symbol and member in `index.json` has DartDoc (directly or inherited).
   - Validates every relative Markdown link and `#heading` anchor across `README.md`, `CONTRIBUTING.md`, `AGENTS.md`, `docs/contributing/*.md`, `docs/using/*.md`, `skills/**/*.md`, and all 11 package READMEs.

### Validation Commands

```bash
# Fast single-package DartDoc check while iterating:
dart run scripts/check_docs.dart packages/core/levit_reactive

# Full 11-package DartDoc + category + public API doc + Markdown link/anchor check:
dart run scripts/check_docs.dart

# Static analysis + CodeFactor source-only lint parity:
melos run analyze --no-select
```

---

## Related Guides

- [Contributing Hub](README.md)
- [Quick Reference](QUICK_REFERENCE.md)
- [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md)
- [Development & Testing](DEVELOPMENT_AND_TESTING.md)
- [Agent Entry Point](../../AGENTS.md)
- [API Stability](../using/STABILITY.md) · [SDK Compatibility](../using/SDK_COMPATIBILITY.md)

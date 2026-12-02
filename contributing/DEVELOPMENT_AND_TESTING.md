# Development & Testing Guide

Everything needed to set up the Levit monorepo, run CI and local checks, follow test naming and coverage contracts, regenerate performance reports, and verify releases.

---

## Development Setup

Levit is a monorepo managed by **Melos**.

### Prerequisites

Use FVM to select the repository's Flutter version from `.fvmrc` and Melos `6.3.3` to run workspace commands.

| What you want to do | Minimum SDK | Why |
| :--- | :--- | :--- |
| Use `levit` in a pure Dart app | Dart 3.2.0 | The reactive runtime uses Dart 3.2's type promotion for private final fields. |
| Use `levit_flutter` in a Flutter app | Flutter 3.16.0 | Bundles Dart 3.2.0 and provides the bottom-sheet sizing API used by the Flutter kit. |
| Build the DevTools extension UI on its own | Flutter 3.22.0 | Provides the Material surface colors the UI uses and bundles Dart 3.4.0 for `levit_monitor`. |
| Start a new app with all Levit tools (recommended) | **Dart 3.10.0** (pure Dart) or **Flutter 3.38.1** (Flutter) | `levit_lints` requires Dart 3.10.0; Flutter 3.38.1 is the first stable release bundling Dart 3.10.0. |
| Run all repository checks | **Flutter 3.44.9** (Dart 3.12.0, pinned in `.fvmrc`) | The workspace runs Flutter tests, `examples/field_desk` (`sdk: ^3.12.0`), and `levit_lints` with Flutter's bundled Dart SDK. |

### Standalone Workspace Projects

For library and tool requirements, see [minimums by package](../docs/SDK_COMPATIBILITY.md#minimums-by-package).

| Standalone workspace project | Minimum Dart | Minimum Flutter | Reason |
| :--- | :--- | :--- | :--- |
| Nexus Studio shared | 3.2.0 | — | Depends on the Dart core runtime. |
| Bundled widget examples, task board, async catalog, scope playground, stress tests | 3.2.0 | 3.16.0 | Depend on the Flutter runtime. |
| Nexus Studio server | 3.5.0 | — | Uses `shelf_web_socket` 3.x. |
| Route scopes and Nexus Studio app | 3.6.0 | 3.27.0 | Use Flutter's `Color.withValues` API. |
| Benchmarks | 3.9.0 | 3.35.0 | `fl_chart` requires `vector_math` 2.2, first pinned in Flutter 3.35. |
| Field Desk (`examples/field_desk`) | 3.12.0 | 3.44.9 | Uses the workspace SDK constraint (`sdk: ^3.12.0`). |

### Bootstrap

Run these commands from the repository root so Melos and Pub use the same SDK:

```bash
fvm install
export PATH="$PWD/.fvm/flutter_sdk/bin:$PATH"
dart pub global activate melos 6.3.3
dart pub get
melos bootstrap
```

If you manage Flutter directly, set `MELOS_SDK_PATH` to your Flutter SDK directory and place its `bin` directory on `PATH` before bootstrapping.

---

## Running Checks

Run the narrowest relevant check while iterating, then broaden before opening a PR.

### Full Workspace Checks

```bash
melos run ci --no-select
melos run coverage --no-select
melos run publish:dry-run --no-select
```

### Focused Local Checks

```bash
melos run format
melos run analyze --no-select
melos run doc:check
melos run test --no-select
melos run test:flutter --no-select
```

### Two-Pass Analysis & CodeFactor Parity

`melos run analyze --no-select` (and `melos analyze` / CI) runs two passes:

1. **Type-aware pass:** `dart analyze --fatal-infos .` across the entire workspace, including scripts and tests.
2. **Source-only pass:** `dart run scripts/check_source_lints.dart` loads each package's analyzer presets and checks Dart lint diagnostics with application imports unresolved, reproducing findings reported by CodeFactor.

To inspect the second pass for a single path:

```bash
dart run scripts/check_source_lints.dart packages/core/levit_reactive
```

In VS Code, save the file and choose **Tasks: Run Task -> Check source-only Dart lints in current file**.

Because missing types can occasionally cause misleading lints, confirmed false positives can be recorded in `scripts/reviewed_source_lints.txt` by file, rule, and source line (once per occurrence). A full scan fails if any reviewed entry becomes obsolete. Change lint policy in [`analysis_options.yaml`](../analysis_options.yaml); keep resolution-dependent doc checks in `scripts/check_docs.dart` (see [Documentation Standards](DOCUMENTATION_STANDARDS.md#automated-enforcement--codefactor-compatibility)).

---

## Testing & Semantic Naming Rules

- **Semantic naming:** Name test files, groups, and cases after the **behavior and expected outcome** they verify (e.g., `middleware_token_removal_test.dart` and `'removing middleware clears its tokens'`). Avoid generic names like `test_utils.dart` or source-line-number labels.
- **Forbidden terms:** Never use `coverage` (any casing), `regression`, `final`, or `gap` (e.g., `Final Gaps`) in test filenames, group/test labels, or unrelated comments. CI enforces test naming statically via:

  ```bash
  dart run scripts/check_test_names.dart
  ```

- **Directory structure:** Mirror the source directory inside `test/` and split complex suites into focused files by behavior.
- **Isolation & teardown:** Prefer `LevitTestScope` (from each kit's `levit_testing.dart`) or `await Levit.runInScope(...)` over mutating and resetting the global root scope. In Flutter widget tests with `LScope`/`LAsyncScope`, attach a `LevitScopeLifecycleController` and await `lifecycle.close()` (or `closeScopeLifecycleInTest` when owned broadcast `StreamSubscription`s close inside `FakeAsync`).
- **Coverage discipline:** Publishable packages target 100% instrumented line coverage verified by `dart run scripts/check_coverage.dart --fail-under=100`. Never add `// coverage:ignore-*` directives in `lib/` (rejected by `test/lcov_report_validation_test.dart`).

---

## Development Tools and Reports

Keep `scripts/` limited to maintained development, CI, build, and release checks. Use Dart for reusable tooling and Melos directly when no script is needed. Keep temporary investigations outside the repository.

To reproduce a package's CI score locally, activate Pana with
`dart pub global activate pana 0.23.17` and run
`dart run scripts/check_pana.dart packages/core/levit_scope` from the
workspace root. The command serves workspace packages from a temporary local
registry and reports any sections that put the score below 160.

Regenerate the retained performance reports from the repository root on an idle machine:

```bash
melos run stress --no-select
melos run report:benchmarks --no-select
```

These write [`performance/reports/stress_test_report.md`](../performance/reports/stress_test_report.md) and [`performance/reports/benchmark_report.md`](../performance/reports/benchmark_report.md). See [`performance/benchmarks/README.md`](../performance/benchmarks/README.md) and [`performance/stress_tests/README.md`](../performance/stress_tests/README.md) for methodology and limits.

For an optional local HTML/Markdown coverage summary, run:

```bash
dart run scripts/check_coverage.dart --fail-under=100 --generate-report
```

This writes `coverage/packages_test_coverage.md` (git-ignored).

---

## Release Checks

### One-time publishing setup

1. Create the `pub-dev` environment in the GitHub settings for `SoftiLab/levit`.
2. Create a fine-grained personal access token for that repository with
   **Contents** read and write access. Save it as the Actions **repository
   secret** `RELEASE_TAG_TOKEN` and rotate it before expiry. The tagging job
   uses this token so each tag push starts its own GitHub Actions run.
3. For each public package, open its **Admin** tab on pub.dev and enable
   publishing from GitHub Actions. Enter `SoftiLab/levit`, set the tag pattern
   to the package name followed by `-v{{version}}` (for example,
   `levit_flutter-v{{version}}`), and require the GitHub environment `pub-dev`.
   Run `dart run melos list --no-private` to list the packages. Pub.dev requires
   an uploader or publisher admin for this setup and a manual first release for
   newly created packages. See the [Dart automated publishing guide](https://dart.dev/tools/pub/automated-publishing).

### Release a package

1. Bump the package's `version` in its `pubspec.yaml` and update its
   `CHANGELOG.md`. If it needs a new sibling API, raise the corresponding
   dependency constraint. For `levit_devtools`, also update
   `extension/devtools/config.yaml` in that package.
2. Merge to `main`. Once **Main Pipeline** passes, **Release** pushes one tag
   per unpublished package version at the tested commit. For example, bumping
   only `levit_flutter` to `0.1.1` creates `levit_flutter-v0.1.1`.
3. The tag run checks the commit's successful main CI run and publishes the
   matching package using OIDC. If a required sibling version is pending, the
   run waits up to 15 minutes and reports the missing tags on timeout. After
   resolving a transient failure or publishing the sibling, rerun the failed
   job on the original tag. Existing tags and published versions are skipped.
   Use the manual **Publish** workflow for a read-only workspace dry run.

### Verify a release

Before announcing a release, verify the published packages from outside the repository:

1. Run `melos run publish:dry-run --no-select` and check each package's Pana report in CI. Confirm that `levit` and `levit_flutter` list the web platform.
2. Verify `dart run scripts/check_devtools_version.dart` passes and that the DevTools extension bundle validates cleanly (`melos run build:devtools`).
3. In a fresh Flutter app with no `dependency_overrides`, add `levit_flutter`, `levit_devtools`, and `levit_monitor` from pub.dev. Follow [Inspect a Flutter task](../packages/tools/levit_devtools/README.md#inspect-a-flutter-task) and confirm **prepare-report** appears in the rendered DevTools tab.
4. Run the README quick starts in a fresh Flutter app and a fresh pure-Dart app.
5. Regenerate [`performance/reports/stress_test_report.md`](../performance/reports/stress_test_report.md) and [`performance/reports/benchmark_report.md`](../performance/reports/benchmark_report.md) for the release.

---

## Style Guide

- Follow the official [Dart Style Guide](https://dart.dev/guides/language/effective-dart/style).
- Prefer **explicit over implicit** — code should be easy to read, trace, and dispose.
- Prioritize **correctness over convenience**.

---

## Related Guides

- [Contributing Hub](README.md)
- [Quick Reference](QUICK_REFERENCE.md)
- [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md)
- [Documentation Standards](DOCUMENTATION_STANDARDS.md)
- [SDK Compatibility](../docs/SDK_COMPATIBILITY.md)

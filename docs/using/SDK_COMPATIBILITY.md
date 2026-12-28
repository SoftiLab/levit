# SDK Compatibility

The runtime kits support older SDKs than the tooling. Use this page to choose an SDK for a new app or to check a single package.

| What you want to do | Minimum SDK | Why |
| --- | --- | --- |
| Use `levit` in a pure Dart app | Dart 3.2.0 | The reactive runtime uses Dart 3.2’s type promotion for private final fields. |
| Use `levit_flutter` in a Flutter app | Flutter 3.16.0 | It bundles Dart 3.2.0 and provides the bottom-sheet sizing API the Flutter kit uses. |
| Build the DevTools extension UI on its own | Flutter 3.22.0 | It provides the Material surface colors the UI uses and bundles Dart 3.4.0 for `levit_monitor`. |
| Start a new app with all Levit tools (recommended) | **Dart 3.10.0** for pure Dart apps or **Flutter 3.38.1** for Flutter apps | The `levit_lints` plugin requires Dart 3.10.0. Flutter 3.38.1 is the first stable Flutter release to bundle stable Dart 3.10.0. |
| Run all repository checks | **Flutter 3.44.9** (Dart 3.12.2, pinned in `.fvmrc`) | The workspace runs Flutter tests, `examples/field_desk` (`sdk: ^3.12.0`), and `levit_lints` with Flutter’s bundled Dart SDK. |

## Minimums by package

| Package | Minimum Dart | Minimum Flutter | What sets the minimum |
| --- | --- | --- | --- |
| `levit_scope` | 3.0.0 | — | Uses Dart 3 class modifiers, including `final class` and `abstract interface class`. |
| `levit_reactive`, `levit_dart_core`, `levit_dart`, `levit` | 3.2.0 | — | The reactive runtime uses type promotion of private final fields. The core and kits depend on it. |
| `levit_flutter_core`, `levit_flutter` | 3.2.0 | 3.16.0 | Flutter 3.16 bundles Dart 3.2 and provides the bottom-sheet sizing API exposed by the Flutter kit. |
| `levit_monitor`, `levit_devtools` | 3.4.0 | — | The monitor uses `JSAny.isA` in its browser WebSocket connector. The DevTools transport depends on the monitor. |
| [`levit_devtools_extension`](../../packages/tools/levit_devtools/levit_devtools_extension) (building the bundled UI) | 3.4.0 | 3.22.0 | The UI uses the monitor and Material surface-container colors. |
| `levit_mcp` | 3.7.0 | — | Its `dart_mcp` dependency requires Dart 3.7. |
| `levit_lints` | 3.10.0 | — | Native analyzer plugins require Dart 3.10. Flutter apps using the plugin need Flutter 3.38.1+. |

To build and test the repository itself, see [Development Setup](../contributing/DEVELOPMENT_AND_TESTING.md#development-setup).

## Related Docs

- [Getting Started](ONBOARDING.md)
- [AI-Assisted Workflow](AI_WORKFLOW.md)
- [Upgrading Levit](UPGRADING.md)
- [API Stability](STABILITY.md)
- [Advanced Recipes](ADVANCED.md)
- [Adopting Levit Incrementally](ADOPTING.md)

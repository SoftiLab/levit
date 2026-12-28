/// Service Provider Interface (SPI) for cross-package integrations with `levit_scope`.
///
/// Exposes [LsSpi], [LsIndex], [LevitDrainable], [LevitDrainAbandonable],
/// [LevitExecutionBoundary], [LevitDependencyInitObserver], and
/// [LevitScopeProgressObserver] for higher Levit layers without cluttering the
/// application-facing barrel.
///
/// @docImport 'src/scope_library.dart';
library;

export 'src/ordered_index.dart';
export 'src/scope_library.dart'
    show
        LevitDependencyInitObserver,
        LevitDrainAbandonable,
        LevitDrainable,
        LevitExecutionBoundary,
        LevitScopeProgressObserver,
        LsSpi;

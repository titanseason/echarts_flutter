import 'package:flutter/widgets.dart';

/// Kinds of fatal chart-construction errors.
///
/// Only errors that make the whole chart impossible to build reach this
/// point: option parsing failures, coordinate-system / series combinations
/// outside the subset, or unexpected exceptions during construction.
/// **Property-level** unsupported features (e.g. an unimplemented style
/// field) are still ignored / degraded and never produce this error, nor
/// do they throw.
enum EChartsErrorKind {
  /// The option structure is invalid (e.g. `series` is not an array, or a
  /// series lacks `type`).
  ///
  /// Corresponds to the [ArgumentError] / [FormatException] thrown during
  /// the parsing phase.
  invalidOption,

  /// The option structure is valid but exceeds what this subset supports.
  ///
  /// Corresponds to `UnsupportedSeriesException` and `UnsupportedError`,
  /// e.g. unknown series types, multiple grids, or mixing calendar with
  /// cartesian series.
  unsupported,

  /// Other exceptions during construction (parsing passed, but building
  /// the primitives failed).
  ///
  /// Usually means a kernel bug or an edge case not covered by a renderer;
  /// [cause] / [stackTrace] can be used directly for filing a bug report.
  buildFailure,
}

/// A snapshot of one fatal chart-construction error.
///
/// After catching an exception, [EChartsChart] does not rethrow it into
/// the widget tree; instead it hands this object to an
/// [EChartsErrorBuilder], or degrades to an empty chart when no builder is
/// configured.
class EChartsChartError {
  /// Creates an error snapshot; normally constructed internally by [EChartsChart].
  const EChartsChartError({
    required this.kind,
    required this.message,
    this.cause,
    this.stackTrace,
  });

  /// Error category, so callers can apply different fallbacks per kind.
  final EChartsErrorKind kind;

  /// Human-readable error text: brief context + the original exception text.
  final String message;

  /// The original exception object (may be `null`, e.g. for text-only failures).
  final Object? cause;

  /// The original stack trace; for bug reports, not meant to be shown to end users directly.
  final StackTrace? stackTrace;

  @override
  String toString() => 'EChartsChartError(${kind.name}): $message';
}

/// Fallback UI for fatal chart-construction errors.
///
/// The returned widget is placed inside the chart's existing background
/// [ColoredBox] and inherits the size constraints given by the parent;
/// the implementation is responsible for its own alignment / padding.
typedef EChartsErrorBuilder = Widget Function(
  BuildContext context,
  EChartsChartError error,
);

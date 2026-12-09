import '../render/group_element.dart';
import 'series_context.dart';

/// Series renderer contract: one implementation per `series.type`,
/// registered in `SeriesRegistry`.
///
/// Reference implementations: the `*View` classes of each series, e.g.
/// `.refs/echarts/src/chart/line/LineView.ts`.
///
/// **Invariants**
/// - Returns a primitive group that has **not** been `update()`d yet;
///   `ChartScene` updates it uniformly before drawing / hit-testing.
/// - [build] only consumes [SeriesContext] (model + coordinates + theme),
///   never reads layout fields of the raw option, and never depends on
///   Widget / BuildContext.
/// - Returns an empty group when the data is empty and must not throw — a
///   single series failing to draw must not fail the whole chart.
abstract class SeriesRenderer {
  /// Const constructor for subclasses.
  const SeriesRenderer();

  /// Builds the primitive group for this series.
  GroupElement build(SeriesContext context);
}

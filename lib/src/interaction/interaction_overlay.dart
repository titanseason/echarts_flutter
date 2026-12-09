import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../chart/chart_builder.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';
import '../coord/category_scale.dart' show CategoryScale;
import '../coord/polar_coord.dart';
import '../render/group_element.dart';
import '../text/text_measurer.dart';
import '../theme/theme_model.dart';
import 'axis_pointer.dart';
import 'interaction_id.dart';
import 'interaction_model.dart';
import 'tooltip_content.dart';
import 'tooltip_renderer.dart';

/// The overlay controller for tooltip + axisPointer: only rebuilds `ChartBuilder.overlay`.
///
/// **Responsibility boundary**: this class holds no scene, listens to no pointer, and changes no series / coordinates; the caller
/// (`EChartsChart`) feeds in the hit id and pointer position, and this class rebuilds the overlay subtree from them.
/// SP5 emphasis may rebuild the series layer, but this class only touches the foreground overlay, and the two do not
/// clear each other (technical design §2).
///
/// **Invariants**
/// Every [update] clears the overlay first, so the previous frame's tooltip never lingers;
/// axisPointer is always added before tooltip (pointer drawn first, then the box);
/// the overlay does not participate in hit testing: the tooltip never blocks hover on the series below.
class InteractionOverlay {
  /// Creates the controller; [measurer] / [theme] are reused across hovers.
  InteractionOverlay({
    required TextMeasurer measurer,
    required ThemeModel theme,
  })  : _measurer = measurer,
        _theme = theme;

  final TextMeasurer _measurer;
  final ThemeModel _theme;

  /// Rebuilds the overlay from [interactionId] and pointer [position].
  ///
  /// - item id → the item tooltip of the corresponding data point;
  /// - whole-series id → the item tooltip of that series' point nearest to x (fallback for lines without symbols);
  /// - `trigger: 'axis'` with a category x → snap to the nearest category, pointer + axis tooltip;
  /// - `trigger: 'axis'` with a value / time / log x → the pointer's x is converted directly to an axis value,
  ///   taking the nearest point per series (24px threshold), without snapping the pointer;
  /// - empty id / unknown id / no content / outside the plot area → the overlay is cleared.
  void update({
    required ChartBuilder builder,
    required Offset position,
    required String? interactionId,
  }) {
    final overlay = builder.overlay;
    if (overlay == null) return;
    _clear(overlay);
    _populate(overlay, builder, position, interactionId);
    _refresh(overlay);
  }

  /// Clears the overlay and marks the foreground layer for repaint.
  void hide(ChartBuilder builder) {
    final overlay = builder.overlay;
    if (overlay == null) return;
    _clear(overlay);
    _refresh(overlay);
  }

  void _populate(
    GroupElement overlay,
    ChartBuilder builder,
    Offset position,
    String? interactionId,
  ) {
    if (!_tooltipVisible(builder)) return;
    final model = builder.interaction;
    if (model == null) return;
    final option = builder.option ?? const <String, dynamic>{};
    final hasCartesianSeries =
        builder.model.series.any((series) => series.isCartesian);

    // Polar axis trigger: a purely polar chart goes polar directly; in a mixed layout, polar is used only when the pointer falls inside the ring,
    // otherwise falling back to cartesian.
    if (_isAxisTrigger(builder) &&
        builder.polar != null &&
        (!hasCartesianSeries || builder.polar!.contains(position))) {
      _populatePolarAxis(overlay, builder, model, position, option);
      return;
    }

    // Axis triggers only handle cartesian coordinates: first pick the hit coord by pointer (multiple axes share one grid's
    // plotRect; pick the x/y axis pair nearest to the axis line), then snap using that coord's x axis,
    // and only take series bound to that coord. Purely non-cartesian charts (pie / themeRiver) fall back to a data-item tooltip even when
    // `trigger: 'axis'` is configured, avoiding a wrong snap on the default cartesian axes.
    if (_isAxisTrigger(builder) &&
        builder.cartesian != null &&
        hasCartesianSeries) {
      final coord = model.coordAt(position);
      if (coord == null) return;
      if (coord.xAxis.type == AxisType.category) {
        _populateCategoryAxis(
          overlay,
          builder,
          model,
          position,
          option,
          coord,
        );
      } else {
        _populateValueAxis(
          overlay,
          builder,
          model,
          position,
          option,
          coord,
        );
      }
      return;
    }

    final item = parseSeriesItem(interactionId);
    SeriesPoint? point;
    if (item != null) {
      point = model.itemAt(item.seriesIndex, item.dataIndex);
    } else {
      final seriesIndex = parseSeries(interactionId);
      if (seriesIndex != null) {
        point = _nearestPointInSeries(model, seriesIndex, position);
      }
    }
    if (point == null) return;

    final content = buildItemTooltip(
      model: model,
      point: point,
      option: option,
      locale: builder.locale,
    );
    if (content == null) return;
    overlay.add(buildTooltip(
      content: content,
      anchor: position,
      chartRect: builder.chartRect,
      measurer: _measurer,
      theme: _theme,
      option: option,
    ));
  }

  /// Category x: snap to the nearest category center, with the axisPointer at the category center.
  void _populateCategoryAxis(
    GroupElement overlay,
    ChartBuilder builder,
    InteractionModel model,
    Offset position,
    Map<String, dynamic> option,
    CartesainCoord coord,
  ) {
    final categoryIndex = _nearestCategoryIndex(coord, position.dx);
    if (categoryIndex == null) return;
    final content = buildAxisTooltip(
      builder: builder,
      categoryIndex: categoryIndex,
      coord: coord,
      locale: builder.locale,
    );
    if (content == null) return;
    final pointer = buildAxisPointer(
      builder: builder,
      categoryIndex: categoryIndex,
      label: categoryLabelOf(model, categoryIndex, coord: coord),
      measurer: _measurer,
      theme: _theme,
      coord: coord,
      xAxisOnTop: model.xAxisPositionOf(coord) == 'top',
    );
    _addAxisOverlay(overlay, builder, pointer, content, position, option);
  }

  /// Polar axis tooltip (SP6-B3).
  ///
  /// The snap axis follows ECharts' `Polar#getBaseAxis`: `ordinal` (category) axes take priority,
  /// so circumferential bars (radiusAxis category) snap to radius categories, and radial bars / lines snap to angle-axis
  /// categories or angle values.
  ///
  /// - When the radius axis is a category axis: snap to the nearest radius category by pointer radius;
  /// - When the angle axis is a category axis: snap to the nearest category center, taking each polar
  ///   series' point by `dataIndex`;
  /// - When the angle axis is a value axis: invert the pointer angle to an axis value, taking each series' nearest point within 24px of angular arc length;
  /// - No axisPointer is drawn (polar axisPointer is outside this subset, see
  ///   `SUPPORT.md`); only the tooltip content is shown.
  void _populatePolarAxis(
    GroupElement overlay,
    ChartBuilder builder,
    InteractionModel model,
    Offset position,
    Map<String, dynamic> option,
  ) {
    final polar = builder.polar;
    if (polar == null) return;
    final angleAxis =
        builder.model.angleAxes.isEmpty ? null : builder.model.angleAxes.first;

    final List<SeriesPoint> points;
    final String? heading;
    final radiusCategory = polar.radiusScale is CategoryScale;
    final angleCategory = polar.angleScale is CategoryScale;
    if (radiusCategory && !angleCategory) {
      // ECharts' `getBaseAxis` prioritizes ordinal axes: a circumferential bar's base axis is the radius axis.
      final index = _nearestPolarRadiusIndex(polar, position);
      if (index == null) return;
      final scale = polar.radiusScale;
      heading = scale is CategoryScale
          ? (scale.valueAt(index)?.toString() ?? '')
          : index.toString();
      final hits = <SeriesPoint>[];
      for (var i = 0; i < model.series.length; i++) {
        if (!model.series[i].isPolar) continue;
        final point = model.itemAt(i, index);
        if (point != null) hits.add(point);
      }
      points = hits;
    } else if (angleCategory && !radiusCategory) {
      final index = _nearestPolarCategoryIndex(polar, position);
      if (index == null) return;
      final scale = polar.angleScale;
      final label = scale is CategoryScale
          ? (scale.valueAt(index)?.toString() ?? '')
          : index.toString();
      heading = label.isEmpty ? null : label;
      final hits = <SeriesPoint>[];
      for (var i = 0; i < model.series.length; i++) {
        if (!model.series[i].isPolar) continue;
        final point = model.itemAt(i, index);
        if (point != null) hits.add(point);
      }
      points = hits;
    } else if (angleCategory && radiusCategory) {
      // When there are two category axes, dataIndex is not a single dimension's index (a scatter's
      // `[radius, angle, value]`); `itemAt` cannot restore the `(radius, angle)` combination under the pointer,
      // so nothing is shown explicitly, avoiding a wrong category.
      return;
    } else {
      final value = polar.angleValueOfPixel(position);
      if (value is double && !value.isFinite) return;
      points = model.pointsNearPolar(position, tolerance: 24, coord: polar);
      heading = angleAxis == null
          ? null
          : formatAxisValue(angleAxis, value, locale: builder.locale);
    }
    if (points.isEmpty) return;
    final content = buildAxisTooltip(
      builder: builder,
      points: points,
      title: heading,
      locale: builder.locale,
    );
    if (content == null) return;
    overlay.add(buildTooltip(
      content: content,
      anchor: position,
      chartRect: builder.chartRect,
      measurer: _measurer,
      theme: _theme,
      option: option,
    ));
  }

  /// Pointer → nearest angle-axis category index (by category-center angle distance).
  int? _nearestPolarCategoryIndex(PolarCoord polar, Offset position) {
    final scale = polar.angleScale;
    if (scale is! CategoryScale || scale.count <= 0) return null;
    final pointerAngle = polar.angleOfPixel(position);
    var nearest = 0;
    var nearestDistance = double.infinity;
    for (var i = 0; i < scale.count; i++) {
      final angle = polar.angleDegrees(i);
      var delta = (angle - pointerAngle).abs() % 360;
      if (delta > 180) delta = 360 - delta;
      if (delta < nearestDistance) {
        nearest = i;
        nearestDistance = delta;
      }
    }
    return nearest;
  }

  /// Pointer → nearest radius category index (by pixel radius distance).
  int? _nearestPolarRadiusIndex(PolarCoord polar, Offset position) {
    final scale = polar.radiusScale;
    if (scale is! CategoryScale || scale.count <= 0) return null;
    final dx = position.dx - polar.center.dx;
    final dy = position.dy - polar.center.dy;
    final pointerRadius = math.sqrt(dx * dx + dy * dy);
    var nearest = 0;
    var nearestDistance = double.infinity;
    for (var i = 0; i < scale.count; i++) {
      final distance = (polar.radiusPixels(i) - pointerRadius).abs();
      if (distance < nearestDistance) {
        nearest = i;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  /// value / time / log x: pointer x → axis value, nearest-point threshold 24px, pointer not snapped.
  void _populateValueAxis(
    GroupElement overlay,
    ChartBuilder builder,
    InteractionModel model,
    Offset position,
    Map<String, dynamic> option,
    CartesainCoord coord,
  ) {
    final axisValue = _axisValueAt(coord, position.dx);
    if (axisValue == null) return;
    final points = model.pointsNearX(
      position.dx,
      tolerance: 24,
      coord: coord,
    );
    if (points.isEmpty) return;
    final title = formatAxisValue(
      coord.xAxis,
      axisValue,
      locale: builder.locale,
    );
    final content = buildAxisTooltip(
      builder: builder,
      points: points,
      title: title,
      coord: coord,
      locale: builder.locale,
    );
    if (content == null) return;
    final pointer = buildAxisPointer(
      builder: builder,
      pixelX: position.dx,
      label: title,
      measurer: _measurer,
      theme: _theme,
      coord: coord,
      xAxisOnTop: model.xAxisPositionOf(coord) == 'top',
    );
    _addAxisOverlay(overlay, builder, pointer, content, position, option);
  }

  /// Attaches the axisPointer first, then the tooltip; when the pointer is null, only the tooltip is attached.
  void _addAxisOverlay(
    GroupElement overlay,
    ChartBuilder builder,
    GroupElement? pointer,
    TooltipContent content,
    Offset position,
    Map<String, dynamic> option,
  ) {
    if (pointer != null) overlay.add(pointer);
    overlay.add(buildTooltip(
      content: content,
      anchor: position,
      chartRect: builder.chartRect,
      measurer: _measurer,
      theme: _theme,
      option: option,
    ));
  }

  /// Pointer x → x-axis data value; returns `null` when width/height are illegal / the result is non-finite.
  ///
  /// `inverse` axes first flip the normalized coordinate, the inverse of [CartesainCoord.xToPixel].
  num? _axisValueAt(CartesainCoord coord, double pixelX) {
    final width = coord.plotRect.width;
    if (!pixelX.isFinite || !width.isFinite || width <= 0) return null;
    var t = (pixelX - coord.plotRect.left) / width;
    if (coord.xAxis.inverse) t = 1 - t;
    final value = coord.xScale.invert(t);
    if (value is double && !value.isFinite) return null;
    return value;
  }

  void _clear(GroupElement overlay) {
    for (final child in overlay.children.toList(growable: false)) {
      overlay.remove(child);
    }
  }

  void _refresh(GroupElement overlay) {
    overlay.update();
    // The foreground layer's dirty region is converged by the invalidator triggered by markNeedsPaint; hover touches no other layer.
    overlay.markNeedsPaint();
  }

  /// Tooltip component visibility: a `tooltip` must be **explicitly configured** (ECharts component semantics).
  ///
  /// Only writing the `show: false` switch is not enough: without a `tooltip` key there is no component, and hovering should not
  /// show a tip (SP4 technical design §4 / §8). Wrong field types are likewise treated as unconfigured.
  bool _tooltipVisible(ChartBuilder builder) {
    final option = builder.option;
    if (option == null || !option.containsKey('tooltip')) return false;
    final raw = option['tooltip'];
    if (raw is! Map) return false;
    final show = raw['show'];
    return show is! bool || show;
  }

  bool _isAxisTrigger(ChartBuilder builder) =>
      tooltipOptionOf(builder.option)['trigger'] == 'axis';

  /// Pointer x → nearest category index (by category-center distance, not bandwidth boundaries).
  int? _nearestCategoryIndex(CartesainCoord coord, double pixelX) {
    if (!pixelX.isFinite) return null;
    final scale = coord.xScale;
    if (scale is! CategoryScale || scale.count <= 0) return null;

    var nearest = 0;
    var nearestDistance = double.infinity;
    for (var i = 0; i < scale.count; i++) {
      final distance = (coord.xToPixel(i) - pixelX).abs();
      if (distance < nearestDistance) {
        nearest = i;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  /// The registered point in the given series nearest to the pointer; returns `null` when there is no point.
  ///
  /// A line without symbols can only hit the whole-series id; this is used to fall back to the nearest data point.
  /// Cartesian series use x distance (legacy behavior), polar series use Euclidean distance.
  SeriesPoint? _nearestPointInSeries(
    InteractionModel model,
    int seriesIndex,
    Offset position,
  ) {
    if (model.polarForSeries(seriesIndex) != null) {
      return model.nearestPolarPoint(position, seriesIndex: seriesIndex);
    }
    final pixelX = position.dx;
    if (!pixelX.isFinite) return null;
    SeriesPoint? nearest;
    var nearestDistance = double.infinity;
    for (final point in model.points) {
      if (point.seriesIndex != seriesIndex) continue;
      final distance = (point.pixel.dx - pixelX).abs();
      if (distance < nearestDistance) {
        nearest = point;
        nearestDistance = distance;
      }
    }
    return nearest;
  }
}

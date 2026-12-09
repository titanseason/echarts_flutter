import 'dart:math' as math;
import 'dart:ui'
    show
        Color,
        Offset,
        Paint,
        PaintingStyle,
        Path,
        PathFillType,
        Rect,
        TextAlign;

import 'package:flutter/painting.dart' show TextStyle;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../geometry/path_builder.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/rich_text_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'series_label.dart';

/// The `pie` series renderer: pie / donut / Nightingale rose charts.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/pie/pieLayout.ts` (angle allocation, `minAngle`, `roseType`)
/// - `src/chart/pie/PieSeries.ts#defaultOption` (`startAngle: 90`,
///   `clockwise: true`, `radius: [0, '50%']`, `center: ['50%', '50%']`)
/// - `src/chart/pie/PieView.ts` (sector + label + labelLine layering)
///
/// **Invariants**
/// - Non-cartesian coordinate system: each series first computes its `viewRect` from its own `left` / `right` / `top` / `bottom` /
///   `width` / `height` (matching ECharts `getLayoutRect`),
///   with center / radius / label bounds all relative to this rectangle; it does not read `cartesian` / `polar`, nor
///   consume `grid` insets. Three side-by-side / stacked pie series are therefore independent.
/// - Angle convention matches `dart:ui`: 0° at 3 o'clock, positive angles clockwise on screen
///   (y axis downward). `startAngle` is an **option angle** (default 90° = 12 o'clock), internally
///   negated per ECharts `pieLayout.ts` as `-startAngle`; `clockwise` defaults to
///   `true` (`direction = +1`), `false` gives `direction = -1`.
/// - Angle closure: the last **valid** sector absorbs the remaining angle, the total strictly 360° (2π),
///   leaving no gap or overlap from float accumulation.
/// - `radius` percentage base is `min(viewRect.width, viewRect.height) / 2`
///   (ECharts `getCircleLayout`); `center` percentages convert by `viewRect`'s
///   width / height respectively, and numbers are also relative to `viewRect`'s top-left corner (ECharts
///   `getViewRectAndCenterForCircleLayout`'s `parsePercent + viewRect.x`).
/// - With empty data / all zeros / radius parsed as 0, return an empty group, never producing NaN coordinates.
/// - All text goes through [TextMeasurer] ([SeriesLabel]); this class never estimates character widths itself.
///
/// **Known deviations**
/// - `itemStyle.borderRadius` / `itemStyle.innerCornerRadius` are **explicitly exempt**:
///   sectors have only square edges, no rounded corners. Recorded in `SUPPORT.md`'s deviation list,
///   a knowing scope trade-off (rounded sectors need custom arc stitching, beyond this task's cost);
///   do not mistake them as implemented. `selectedOffset` is likewise unsupported; emphasis is wired in by SP5
///   (sector radius + `scaleSize`, fill brightening, border overlay, blur).
/// - `stillShowZeroSum` is unsupported: all-zero data outputs an empty group (ECharts by default draws equal sectors).
/// - Label leader lines support two segments (`labelLine.length` radial + `length2` horizontal), with the anchor fixed on the
///   **normal radius**, not moving outward with emphasis sector enlargement. Outside labels support
///   `label.alignTo`'s `none` / `labelLine` / `edge` (ECharts
///   `pie/labelLayout.ts`), with `edgeDistance` / `minMargin` / `bleedMargin`
///   participating in positioning and truncation; plain and rich-text labels are both truncated to `...` by available width (rich text
///   truncates token by token, keeping segment styles / line height). `label.rotate` and
///   `labelLine.maxSurfaceAngle` remain unimplemented (the latter is explicitly debugWarned and then ignored).
///   `inside` / `inner` land at the sector mid-radius, `center` at the pie center.
///   With `label.rich` configured, the rich-text subset (`SUPPORT.md`) applies.
/// - Negative values are handled as 0 angle (ECharts would get negative angles); 0-value data items are skipped as a whole (taking no
///   angle, producing no sector / label); `endAngle` / `padAngle` are unsupported.
/// pie label position categories.
enum _PieLabelPlacement { outer, inner, center }

/// The outside label alignment strategy (`label.alignTo`).
///
/// - [none]: the text anchor sits `distance` outside the leader line's second segment endpoint (default);
/// - [labelLine]: text anchors on the same side align to the outermost leader line endpoint;
/// - [edge]: text hugs the `viewRect` edge, keeping `edgeDistance`.
enum _PieAlignTo { none, labelLine, edge }

class PieSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const PieSeriesRenderer();

  /// ECharts default start angle (option angle, degrees): 90° = 12 o'clock.
  ///
  /// What actually participates in geometry is its negation (`pieLayout.ts`: `-startAngle * RADIAN`),
  /// because `dart:ui` / `atan2` have 0° at 3 o'clock and positive angles clockwise.
  static const double defaultStartAngle = 90;

  /// ECharts default outer radius: `'50%'` (of `min(width, height) / 2`).
  static const double defaultOuterRadiusPercent = 50;

  /// Leader line default length (px, `labelLine.length`).
  static const double defaultLabelLineLength = 15;

  /// Default spacing from outside labels to the leader line endpoint (px, ECharts `distanceToLabelLine`).
  static const double defaultLabelGap = 5;

  /// Label percentage decimal places (ECharts `percentPrecision: 2`).
  static const int percentPrecision = 2;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final chart = context.chartRect;
    if (!chart.width.isFinite ||
        !chart.height.isFinite ||
        chart.width <= 0 ||
        chart.height <= 0) {
      return group;
    }

    // ECharts `getCircleLayout`'s `viewRect`: the series' own box-layout rectangle.
    // Default left/top/right/bottom=0 → the whole canvas; with explicit left/right/top/bottom/
    // width/height, shrink per `getLayoutRect`, so three side-by-side pies never overlap.
    final viewRect = _viewRect(context);
    if (!viewRect.width.isFinite ||
        !viewRect.height.isFinite ||
        viewRect.width <= 0 ||
        viewRect.height <= 0) {
      return group;
    }

    if (PiecewiseVisualMap.fromOption(
          context.option?['visualMap'],
          seriesIndex: context.seriesIndex,
          series: context.option?['series'],
        ) !=
        null) {
      debugWarn(
        'pie series does not implement piecewise visualMap coloring; '
        'sectors keep their series / itemStyle colors.',
        key: 'pie.piecewise',
      );
    }

    final items = _items(context.model);
    if (items.isEmpty) return group;
    var sum = 0.0;
    for (final item in items) {
      sum += item.value;
    }
    // All zeros (or negatives clamped to 0) leave no drawable angle; draw an empty chart directly, avoiding 0/0 → NaN.
    if (!(sum > 0)) return group;

    final radii = _radii(context, viewRect);
    if (radii == null) return group;

    final roseType = _roseType(context.model.raw['roseType']);
    final rawStartAngle = _asDouble(context.model.raw['startAngle']);
    final optionStartAngle = rawStartAngle != null && rawStartAngle.isFinite
        ? rawStartAngle
        : defaultStartAngle;
    final rawEndAngle = _asDouble(context.model.raw['endAngle']);
    final optionEndAngle = rawEndAngle != null && rawEndAngle.isFinite
        ? rawEndAngle
        : optionStartAngle + 360;
    var sweepAngle = (optionEndAngle - optionStartAngle).abs();
    if (!sweepAngle.isFinite || sweepAngle <= 0) sweepAngle = 360;
    sweepAngle = sweepAngle.clamp(0.0, 360.0).toDouble();
    final angles = _allocateAngles(
      items: items,
      sum: sum,
      minAngle: _asDouble(context.model.raw['minAngle']) ?? 0,
      roseType: roseType,
      sweepAngle: sweepAngle,
    );
    if (angles == null) return group;

    final center = _center(context, viewRect);
    // ECharts `pieLayout.ts`: startAngle = -option.startAngle * RADIAN.
    // After negation, 90° → -90°, landing at `atan2`'s 12 o'clock (y axis downward).
    final startAngle = -optionStartAngle;
    final clockwise = context.model.raw['clockwise'] != false;
    final direction = clockwise ? 1.0 : -1.0;

    var maxValue = 0.0;
    for (final item in items) {
      if (item.value > maxValue) maxValue = item.value;
    }

    final showLabel = _showLabel(context.model);
    final placement = _labelPlacement(context.model);
    final showLabelLine = showLabel &&
        placement == _PieLabelPlacement.outer &&
        _showLabelLine(context.model);
    final labelLineLength = _labelLineLength(context.model);
    final labelLineLength2 = _labelLineLength2(context.model);
    final labelLineDistance = _labelDistanceToLine(context.model);
    final labelStyle = _labelStyle(context);
    final labelOption = _asMap(context.model.raw['label']);
    // A user-explicit `label.width` wins over the pie's available width constraint (ECharts
    // `constrainTextWidth`: skipped directly when `labelStyleWidth != null`).
    final fixedLabelWidth = SeriesLabel.truncationWidthOfLabel(labelOption);
    final alignTo = _alignTo(labelOption);
    final edgeDistance = _edgeDistance(
      labelOption,
      viewRect.width,
      alignTo: alignTo,
    );
    final bleedMargin = _bleedMargin(labelOption, viewRect);
    final minMargin = _minMargin(labelOption);
    // Truncation enables when alignTo / bleedMargin / edgeDistance / width /
    // overflow:'truncate' is explicitly configured: ECharts pie defaults to `overflow: 'truncate'`,
    // but this library's historical behavior keeps full text; avoid silently rewriting
    // default pie label copy (all three alignTo examples configure it explicitly).
    final truncateLabels = labelOption != null &&
        (labelOption.containsKey('alignTo') ||
            labelOption.containsKey('bleedMargin') ||
            labelOption.containsKey('edgeDistance') ||
            labelOption.containsKey('width') ||
            SeriesLabel.isTruncateOverflow(labelOption));
    final labelLineOption = _asMap(context.model.raw['labelLine']);
    if (labelLineOption?['maxSurfaceAngle'] != null) {
      debugWarn(
        'pie labelLine.maxSurfaceAngle is not implemented; label lines keep '
        'the straight two-segment geometry.',
        key: 'pie.labelLine.maxSurfaceAngle',
      );
    }
    final seriesLabelFormatter = labelOption?['formatter'];
    final formatter =
        seriesLabelFormatter is String ? seriesLabelFormatter : null;

    final sectorElements = <PathElement>[];
    final labelElements = <PathElement>[];
    final textElements = <Element>[];
    final outerLabels = <_OuterLabel>[];
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final itemStyle = _asMap(context.model.raw['itemStyle']);
    final baseBorderColor = parseColor(itemStyle?['borderColor']);
    final baseBorderWidth = _asDouble(itemStyle?['borderWidth']) ?? 1;

    var cursor = startAngle;
    for (var i = 0; i < items.length; i++) {
      final angle = angles[i];
      if (angle <= 0) continue;

      final a0 = cursor;
      final a1 = cursor + direction * angle;
      cursor = a1;

      final state = context.emphasisStateFor(items[i].dataIndex);
      final emph = state == EmphasisState.emphasis ? config : null;
      final radius = roseType == null
          ? radii.outer
          : radii.inner +
              (radii.outer - radii.inner) *
                  (maxValue <= 0 ? 0 : items[i].value / maxValue);
      final normalOuter = radius.clamp(radii.inner, radii.outer).toDouble();
      var outerRadius = normalOuter;
      if (emph != null) outerRadius += emph.pieScaleSizeAt(progress);
      final color = _colorFor(context, items[i].dataIndex);
      final drawColor = emph == null ? color : emph.fillAt(color, progress);
      final targetBorderColor = emph?.borderColor ?? baseBorderColor;
      // ECharts gives an emphasis with only borderColor at least 1px; a normal-state explicit 0 also counts as
      // "wants a border", or borderColor-only would silently drop the border.
      final effectiveBaseWidth = emph?.borderColor != null
          ? math.max(baseBorderWidth, 1.0)
          : baseBorderWidth;
      final strokeWidth = targetBorderColor == null
          ? 0.0
          : (emph == null
              ? effectiveBaseWidth
              : emph.borderWidthAt(effectiveBaseWidth, progress));
      final drawBorderColor = targetBorderColor == null
          ? null
          : Color.lerp(
              baseBorderColor ?? const Color(0x00000000),
              targetBorderColor,
              progress,
            );
      final stroke = drawBorderColor == null || strokeWidth <= 0
          ? null
          : (Paint()
            ..color = drawBorderColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth);

      sectorElements.add(PathElement(
        id: seriesItemId(context.seriesIndex, items[i].dataIndex),
        path: _sectorPath(
          center: center,
          innerRadius: radii.inner,
          outerRadius: outerRadius,
          startAngle: a0,
          sweepAngle: a1 - a0,
        ),
        fill: Paint()
          ..color = drawColor
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: strokeWidth,
      )..opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(1, progress) ?? 1.0));

      // Mid-angle / mid-radius are both the label's and the interaction point's anchor; compute them first, then decide whether to draw the label.
      final midAngle = a0 + (a1 - a0) / 2;
      final radians = midAngle * math.pi / 180;
      final directionVector = Offset(math.cos(radians), math.sin(radians));
      final midRadius = (radii.inner + normalOuter) / 2;
      _registerPoint(
        context,
        item: items[i],
        pixel: center + directionVector * midRadius,
        percent: items[i].value / sum * 100,
        color: color,
      );

      if (!showLabel) continue;
      final labelOpacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : 1.0;
      final text = _labelText(
        context.model,
        item: items[i],
        formatter: formatter,
        sum: sum,
      );

        // Labels / leader lines stay fixed on the normal radius, not moving outward with emphasis sector enlargement.
      if (placement == _PieLabelPlacement.center) {
        // `center`: the text center lands on the pie center (not the sector mid-radius).
        // This is the whole pie's center label, belonging to no sector interior, so it cannot use the sector color as a contrast color.
        textElements.add(SeriesLabel.buildWithRich(
          label: labelOption,
          text: text,
          anchor: center,
          position: 'center',
          style: labelStyle,
          measurer: context.measurer,
          hostColor: color,
          isDark: context.theme.isDark,
          autoContrast: false,
        )
          ..id = seriesItemId(context.seriesIndex, items[i].dataIndex)
          ..opacity = labelOpacity);
        continue;
      }

      if (placement == _PieLabelPlacement.inner) {
        // `inside` / `inner`: the text center lands on the sector mid-radius, with no leader line.
        textElements.add(SeriesLabel.buildWithRich(
          label: labelOption,
          text: text,
          anchor: center + directionVector * midRadius,
          position: 'center',
          style: labelStyle,
          measurer: context.measurer,
          hostColor: color,
          isDark: context.theme.isDark,
        )
          ..id = seriesItemId(context.seriesIndex, items[i].dataIndex)
          ..opacity = labelOpacity);
        continue;
      }

      // The leader line starts on the outer arc (rose uses the current sector radius); the elbow stays fixed at the **full outer radius**
      // + `labelLine.length` (ECharts `x2 = x1 + nx * (len + r - r1)`),
      // so a rose's small-sector leader line still reaches the whole pie's outer edge.
      final toRight = directionVector.dx >= 0;
      final lineStart = center + directionVector * normalOuter;
      final elbow = center + directionVector * (radii.outer + labelLineLength);
      final rawLineEndX =
          elbow.dx + (toRight ? labelLineLength2 : -labelLineLength2);
      // Text is first built at the origin, with `_layoutOuterLabels` uniformly handling truncation / dodging / edge hugging.
      // ECharts' text alignment is decided by alignTo + left/right side; a user `label.align`
      // has no effect on outside labels:
      // - none / labelLine: right side left-aligned, left side right-aligned;
      // - edge: right side right-aligned, left side left-aligned (the text block hugs the canvas edge).
      final align = alignTo == _PieAlignTo.edge
          ? (toRight ? TextAlign.right : TextAlign.left)
          : (toRight ? TextAlign.left : TextAlign.right);
      final Element textElement = SeriesLabel.buildWithRich(
        label: labelOption,
        text: text,
        anchor: Offset.zero,
        position: 'center',
        style: labelStyle,
        measurer: context.measurer,
        alignOverride: align,
        hostColor: color,
        isDark: context.theme.isDark,
        autoContrast: false,
      );
      outerLabels.add(_OuterLabel(
        text: textElement,
        originalText: text,
        lineStart: lineStart,
        elbow: elbow,
        initialLineEndX: rawLineEndX,
        toRight: toRight,
        alignTo: alignTo,
        labelDistance: labelLineDistance,
        edgeDistance: edgeDistance,
        bleedMargin: bleedMargin,
        minMargin: minMargin,
        fixedWidth: fixedLabelWidth,
        color: color,
        opacity: labelOpacity,
        dataIndex: items[i].dataIndex,
        showLine: showLabelLine,
      ));
    }

    _layoutOuterLabels(
      labels: outerLabels,
      viewRect: viewRect,
      truncate: truncateLabels,
      seriesIndex: context.seriesIndex,
      labelElements: labelElements,
      textElements: textElements,
    );

    // Draw order: sectors → leader lines → text (later is higher).
    for (final element in sectorElements) {
      group.add(element);
    }
    for (final element in labelElements) {
      group.add(element);
    }
    for (final element in textElements) {
      group.add(element);
    }
    return group;
  }

  // ---------------------------------------------------------------------------
  // Data
  // ---------------------------------------------------------------------------

  /// Registers one sector's interaction point: the anchor is at mid-angle / mid-radius, `percent` is the share (0..100).
  static void _registerPoint(
    SeriesContext context, {
    required _PieItem item,
    required Offset pixel,
    required double percent,
    required Color color,
  }) {
    final collector = context.collector;
    if (collector == null) return;
    if (!pixel.dx.isFinite || !pixel.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: item.dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: context.model.dataNameAt(item.dataIndex),
      value: item.value,
      pixel: pixel,
      color: color,
      percent: percent.isFinite ? percent : null,
    ));
  }

  /// Valid data items: finite values > 0, keeping dataIndex order.
  ///
  /// Negative values clamp to 0 (no sector drawn); `null` / `'-'` / illegal values are skipped directly.
  static List<_PieItem> _items(SeriesModel model) {
    final values = model.numericValues;
    final items = <_PieItem>[];
    for (var i = 0; i < values.length; i++) {
      final raw = values[i];
      if (raw == null) continue;
      final value = raw.toDouble();
      if (!value.isFinite) continue;
      final clamped = value > 0 ? value : 0.0;
      if (clamped <= 0) continue;
      items.add(_PieItem(
        dataIndex: i,
        value: clamped,
        name: _nameAt(model, i),
      ));
    }
    return items;
  }

  /// A data item's name: `{name, value}` shapes take `name`, otherwise returns null.
  static String? _nameAt(SeriesModel model, int index) {
    if (index < 0 || index >= model.data.length) return null;
    final item = model.data[index];
    if (item is Map) {
      final name = item['name'];
      if (name is String && name.isNotEmpty) return name;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Angles
  // ---------------------------------------------------------------------------

  /// Allocates angles (degrees, positive) per ECharts `pieLayout`, letting the last valid sector complete the circle.
  ///
  /// Flow: proportional by value (equal split when `roseType: 'area'`) → `minAngle` clamps too-small sectors →
  /// remaining angles re-split by "values not clamped" → the last valid sector absorbs the float residual.
  static List<double>? _allocateAngles({
    required List<_PieItem> items,
    required double sum,
    required double minAngle,
    required String? roseType,
    required double sweepAngle,
  }) {
    final count = items.length;
    final angles = List<double>.filled(count, 0);
    for (var i = 0; i < count; i++) {
      angles[i] = roseType == 'area'
          ? sweepAngle / count
          : items[i].value / sum * sweepAngle;
    }

    final effectiveMin = minAngle.isFinite && minAngle > 0 ? minAngle : 0.0;
    if (effectiveMin > 0) {
      final constrained = List<bool>.filled(count, false);
      var rest = sweepAngle;
      var valueAboveMin = 0.0;
      for (var i = 0; i < count; i++) {
        if (angles[i] < effectiveMin) {
          angles[i] = effectiveMin;
          constrained[i] = true;
          rest -= effectiveMin;
        } else {
          valueAboveMin += items[i].value;
        }
      }
      if (rest < sweepAngle - 1e-9) {
        if (rest > 1e-9 && valueAboveMin > 0) {
          final unit = rest / valueAboveMin;
          for (var i = 0; i < count; i++) {
            if (!constrained[i]) angles[i] = items[i].value * unit;
          }
        } else {
          // minAngle's sum already ate the whole circle: degrade to equal split, keeping the total still 360°.
          final equal = sweepAngle / count;
          for (var i = 0; i < count; i++) {
            angles[i] = equal;
          }
        }
      }
    }

    // Closure: the last valid sector absorbs the residual, the total strictly 360°.
    var last = -1;
    for (var i = 0; i < count; i++) {
      if (angles[i] > 0) last = i;
    }
    if (last < 0) return null;
    var others = 0.0;
    for (var i = 0; i < count; i++) {
      if (i != last) others += angles[i];
    }
    final remainder = sweepAngle - others;
    if (remainder <= 0 || !remainder.isFinite) {
      final equal = sweepAngle / count;
      for (var i = 0; i < count; i++) {
        angles[i] = equal;
      }
      return angles;
    }
    angles[last] = remainder;
    return angles;
  }

  // ---------------------------------------------------------------------------
  // Geometry
  // ---------------------------------------------------------------------------

  /// The series box-layout rectangle (ECharts `getViewRectAndCenterForCircleLayout` +
  /// `getLayoutRect`).
  ///
  /// - `left` / `right` / `top` / `bottom` / `width` / `height` support px and
  ///   `'x%'` (percentages relative to canvas width / height respectively); `left: 'center'`, `top: 'middle'`
  ///   and other keywords are handled per `getLayoutRect`.
  /// - Explicit `width` / `height` win, no longer shrunk by `right` / `bottom`;
  ///   the default four sides are 0, i.e. the whole canvas.
  /// - When `left` / `right` are both missing, start from 0; same for `top` / `bottom`.
  static Rect _viewRect(SeriesContext context) {
    final chart = context.chartRect;
    final raw = context.model.raw;
    var left = _parsePercent(raw['left'], chart.width);
    var right = _parsePercent(raw['right'], chart.width);
    var top = _parsePercent(raw['top'], chart.height);
    var bottom = _parsePercent(raw['bottom'], chart.height);
    var width = _parsePercent(raw['width'], chart.width);
    var height = _parsePercent(raw['height'], chart.height);

    width ??= chart.width - (right ?? 0) - (left ?? 0);
    height ??= chart.height - (bottom ?? 0) - (top ?? 0);
    if (left == null) {
      switch (raw['left']) {
        case 'center':
        case 'middle':
          left = (chart.width - width) / 2;
        case 'right':
          left = chart.width - width;
        case 'left':
          left = 0;
        default:
          left = right != null ? chart.width - right - width : 0;
      }
    }
    if (top == null) {
      switch (raw['top']) {
        case 'middle':
        case 'center':
          top = (chart.height - height) / 2;
        case 'bottom':
          top = chart.height - height;
        case 'top':
          top = 0;
        default:
          top = bottom != null ? chart.height - bottom - height : 0;
      }
    }
    if (!width.isFinite || !height.isFinite || width < 0 || height < 0) {
      return Rect.zero;
    }
    return Rect.fromLTWH(
      chart.left + left,
      chart.top + top,
      width,
      height,
    );
  }

  /// The center: `center: [x, y]`, percentages convert by [viewRect] width / height, and numbers are also relative to
  /// [viewRect]'s top-left corner (ECharts `parsePercent(...) + viewRect.x/y`).
  static Offset _center(SeriesContext context, Rect viewRect) {
    final raw = context.model.raw['center'];
    if (raw is List && raw.length >= 2) {
      final x = _parsePercent(raw[0], viewRect.width);
      final y = _parsePercent(raw[1], viewRect.height);
      if (x != null && y != null) {
        return Offset(viewRect.left + x, viewRect.top + y);
      }
    }
    return viewRect.center;
  }

  /// Inner and outer radii: `radius` scalar or `[inner, outer]`, `'x%'` base is
  /// `min(viewRect.width, viewRect.height) / 2`.
  static ({double inner, double outer})? _radii(
    SeriesContext context,
    Rect viewRect,
  ) {
    final base = math.min(viewRect.width, viewRect.height) / 2;
    final raw = context.model.raw['radius'];

    double? inner;
    double? outer;
    if (raw is List) {
      if (raw.isEmpty) return null;
      // A single-element array is handled as the "outer radius" (ECharts would get NaN; here it degrades to a solid pie).
      inner = raw.length > 1 ? _parsePercent(raw[0], base) : 0;
      outer = _parsePercent(raw.length > 1 ? raw[1] : raw[0], base);
    } else if (raw != null) {
      inner = 0;
      outer = _parsePercent(raw, base);
    } else {
      inner = 0;
      outer = base * defaultOuterRadiusPercent / 100;
    }

    if (outer == null || !outer.isFinite || outer <= 0) return null;
    var innerRadius = inner ?? 0;
    if (!innerRadius.isFinite || innerRadius < 0) innerRadius = 0;
    // Inner radius not smaller than outer radius → ring band thickness is 0, and ECharts likewise draws nothing.
    if (innerRadius >= outer) return null;
    return (inner: innerRadius, outer: outer);
  }

  /// Sector path: inner radius 0 → sector (center + arc + close); otherwise a ring sector.
  ///
  /// A full circle (a single data item) is handled separately: `dart:ui`'s `arcTo` is unreliable when start and end points coincide,
  /// so use two ellipse sub-paths + even-odd fill to cut out the inner hole.
  static Path _sectorPath({
    required Offset center,
    required double innerRadius,
    required double outerRadius,
    required double startAngle,
    required double sweepAngle,
  }) {
    final outerRect = Rect.fromCircle(center: center, radius: outerRadius);
    if (sweepAngle.abs() >= 359.999) {
      final path = Path()..addOval(outerRect);
      if (innerRadius > 0 && innerRadius < outerRadius) {
        path.addOval(Rect.fromCircle(center: center, radius: innerRadius));
      }
      path.fillType = PathFillType.evenOdd;
      return path;
    }

    final builder = PathBuilder();
    if (innerRadius <= 0 || innerRadius >= outerRadius) {
      builder.moveTo(center.dx, center.dy);
      builder.arcTo(outerRect, startAngle, sweepAngle);
      builder.close();
      return builder.build();
    }

    final innerRect = Rect.fromCircle(center: center, radius: innerRadius);
    final radians = startAngle * math.pi / 180;
    final innerStart = Offset(
      center.dx + innerRadius * math.cos(radians),
      center.dy + innerRadius * math.sin(radians),
    );
    builder.moveTo(innerStart.dx, innerStart.dy);
    // Radial edge (inner → outer) + outer arc.
    builder.arcTo(outerRect, startAngle, sweepAngle);
    // Radial edge (outer → inner) + inner arc walking back to the start.
    builder.arcTo(innerRect, startAngle + sweepAngle, -sweepAngle);
    builder.close();
    return builder.build();
  }

  // ---------------------------------------------------------------------------
  // Style / labels
  // ---------------------------------------------------------------------------

  /// Sector fill color: data item `itemStyle.color` > series `itemStyle.color` > shared palette.
  ///
  /// A pie's default `colorBy` is `'data'`, and the palette is shared across series through
  /// [SeriesContext.pieColors] injected by `ChartBuilder` (ECharts `dataColorPaletteTask`):
  /// same-named data items reuse colors, and an explicit `itemStyle.color` takes no slot. Without an injected resolver (rendering directly
  /// without the builder), fall back to single-series `dataIndex` color taking.
  static Color _colorFor(SeriesContext context, int dataIndex) {
    final model = context.model;
    final item = dataIndex < model.data.length ? model.data[dataIndex] : null;
    final itemStyle = item is Map ? _asMap(item['itemStyle']) : null;
    return parseColor(itemStyle?['color']) ??
        parseColor(_asMap(model.raw['itemStyle'])?['color']) ??
        context.pieColors?.colorOf(
          seriesIndex: context.seriesIndex,
          dataIndex: dataIndex,
          dataItem: item,
          seriesSlot: context.paletteSlot,
        ) ??
        context.resolved.colorAt(dataIndex);
  }

  /// `label.show` defaults to `true` (ECharts `PieSeries.defaultOption.label.show`).
  static bool _showLabel(SeriesModel model) {
    final label = _asMap(model.raw['label']);
    return label?['show'] != false;
  }

  /// `labelLine.show` defaults to `true`; with `label.show: false` it is necessarily not drawn (see the caller).
  static bool _showLabelLine(SeriesModel model) {
    final labelLine = _asMap(model.raw['labelLine']);
    return labelLine?['show'] != false;
  }

  static double _labelLineLength(SeriesModel model) {
    final length = _asDouble(_asMap(model.raw['labelLine'])?['length']);
    if (length == null || !length.isFinite || length < 0) {
      return defaultLabelLineLength;
    }
    return length;
  }

  /// The leader line's second segment (horizontal segment) length, ECharts default 30px.
  static double _labelLineLength2(SeriesModel model) {
    final length = _asDouble(_asMap(model.raw['labelLine'])?['length2']);
    if (length == null || !length.isFinite || length < 0) return 30;
    return length;
  }

  /// Label text style: theme text style + `label`'s font fields (including fontWeight /
  /// fontStyle / fontFamily, sharing [SeriesLabel.applyLabelStyle] with cartesian series).
  static TextStyle _labelStyle(SeriesContext context) {
    final label = _asMap(context.model.raw['label']);
    return SeriesLabel.applyLabelStyle(context.resolved.textStyle, label);
  }

  /// Label text: `label.formatter` (supporting `{a}/{b}/{c}/{d}`) wins,
  /// otherwise use the data name, falling back to the value when there is no name.
  static String _labelText(
    SeriesModel model, {
    required _PieItem item,
    required String? formatter,
    required double sum,
  }) {
    final name = item.name;
    if (formatter != null) {
      return SeriesLabel.format(
        formatter,
        seriesName: model.name,
        name: name,
        value: _asDisplayValue(item.value),
        percent: _percent(item.value, sum),
      );
    }
    return name ?? SeriesLabel.formatNumber(_asDisplayValue(item.value));
  }

  /// The value inside labels: integer values without `.0` (same rule as [SeriesLabel.formatNumber]).
  static num _asDisplayValue(double value) =>
      value == value.roundToDouble() ? value.round() : value;

  /// Percentages round to `percentPrecision` decimal places, with `formatNumber` dropping `.0`.
  static num _percent(double value, double sum) {
    if (sum <= 0) return 0;
    final percent = value / sum * 100;
    final factor = math.pow(10, percentPrecision).toDouble();
    return (percent * factor).roundToDouble() / factor;
  }

  /// `label.position` categories: outer (default) / inner / center.
  ///
  /// ECharts pie only recognizes `outer` / `outside` / `inner` / `inside` / `center`;
  /// other values are handled as the default outer (without throwing).
  static _PieLabelPlacement _labelPlacement(SeriesModel model) {
    final position = _asMap(model.raw['label'])?['position'];
    if (position is! String) return _PieLabelPlacement.outer;
    return switch (position.trim().toLowerCase()) {
      'center' => _PieLabelPlacement.center,
      'inner' || 'inside' => _PieLabelPlacement.inner,
      _ => _PieLabelPlacement.outer,
    };
  }

  /// Distance from outside labels to the leader line endpoint: `distanceToLabelLine` > `label.distance` > 5.
  static double _labelDistanceToLine(SeriesModel model) {
    final label = _asMap(model.raw['label']);
    final distance = _asDouble(label?['distanceToLabelLine']) ??
        _asDouble(label?['distance']);
    if (distance == null || !distance.isFinite || distance < 0) {
      return defaultLabelGap;
    }
    return distance;
  }

  /// `label.alignTo`: default / unknown values count as `none` (ECharts default).
  static _PieAlignTo _alignTo(Map<String, dynamic>? label) {
    final raw = label?['alignTo'];
    if (raw is! String) return _PieAlignTo.none;
    return switch (raw.trim().toLowerCase()) {
      'labelline' => _PieAlignTo.labelLine,
      'edge' => _PieAlignTo.edge,
      _ => _PieAlignTo.none,
    };
  }

  /// `label.edgeDistance` (px): percentage base is `viewRect.width`; default 25%.
  ///
  /// ECharts `backwardCompat` falls back a default `label.edgeDistance` under
  /// `alignTo: 'edge'` to the old `label.margin` (the official EX-pie-alignTo
  /// third pie still uses `margin: 20`).
  static double _edgeDistance(
    Map<String, dynamic>? label,
    double viewWidth, {
    required _PieAlignTo alignTo,
  }) {
    final parsed = _parsePercent(label?['edgeDistance'], viewWidth);
    if (parsed != null && parsed.isFinite && parsed >= 0) return parsed;
    final margin = _parsePercent(label?['margin'], viewWidth);
    if (alignTo == _PieAlignTo.edge &&
        margin != null &&
        margin.isFinite &&
        margin >= 0) {
      return margin;
    }
    return viewWidth * 0.25;
  }

  /// `label.bleedMargin`: by default 10 / 2 by viewRect size (same rule as ECharts).
  static double _bleedMargin(
    Map<String, dynamic>? label,
    Rect viewRect,
  ) {
    final value = _asDouble(label?['bleedMargin']);
    if (value != null && value.isFinite && value >= 0) return value;
    return math.min(viewRect.width, viewRect.height) > 200 ? 10 : 2;
  }

  /// `label.minMargin`: the minimum vertical spacing between adjacent labels (px), default 0.
  static double _minMargin(Map<String, dynamic>? label) {
    final value = _asDouble(label?['minMargin']);
    if (value == null || !value.isFinite || value < 0) return 0;
    return value;
  }

  /// Truncates labels by available width: plain text rearranges to `prefix...`, rich text hands the width constraint to
  /// [RichTextMeasurer] (truncating token by token, keeping segment styles and line height).
  static void _truncateLabel(
    Element element,
    String text,
    TextStyle style,
    TextMeasurer measurer,
    double maxWidth,
  ) {
    if (!maxWidth.isFinite) return;
    if (element is RichTextElement) {
      if (element.boundingRect.width <= maxWidth + 0.01) return;
      element.spec = element.spec.constrained(maxWidth);
      return;
    }
    if (element is! TextElement) return;
    final width = element.boundingRect.width;
    if (maxWidth >= width - 0.01) return;
    const ellipsis = '...';
    if (maxWidth <= 0) {
      element.spec = TextSpec(text: '', style: style);
      return;
    }
    final ellipsisWidth =
        measurer.measure(TextSpec(text: ellipsis, style: style)).width;
    if (ellipsisWidth > maxWidth) {
      element.spec = TextSpec(text: ellipsis, style: style);
      return;
    }
    var low = 0;
    var high = text.length;
    var best = 0;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      final candidate = '${text.substring(0, mid)}$ellipsis';
      final candidateWidth =
          measurer.measure(TextSpec(text: candidate, style: style)).width;
      if (candidateWidth <= maxWidth) {
        best = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    element.spec =
        TextSpec(text: '${text.substring(0, best)}$ellipsis', style: style);
  }

  /// Outside label layout: position by `alignTo` → truncate → vertical dodging of left/right columns → leader lines.
  ///
  /// Rule reference ECharts `pie/labelLayout.ts#avoidOverlap`:
  /// - initial text anchor: `none` at the second segment endpoint ± `distance`; `labelLine` first aligns to
  ///   the same side's outermost endpoint; `edge` hugs the `viewRect` edge keeping `edgeDistance`.
  /// - plain text truncates by the available width after the `bleedMargin` margin (ECharts default
  ///   `overflow: 'truncate'`).
  /// - vertically, push overlapping labels apart by `minMargin`, then clamp back into `viewRect`; leader line elbows /
  ///   endpoints follow the text center, the start stays on the outer arc.
  static void _layoutOuterLabels({
    required List<_OuterLabel> labels,
    required Rect viewRect,
    required bool truncate,
    required int seriesIndex,
    required List<PathElement> labelElements,
    required List<Element> textElements,
  }) {
    if (labels.isEmpty) return;
    final leftList = <_OuterLabel>[];
    final rightList = <_OuterLabel>[];
    var leftmostX = double.infinity;
    var rightmostX = double.negativeInfinity;
    for (final label in labels) {
      final anchor = switch (label.alignTo) {
        _PieAlignTo.none || _PieAlignTo.labelLine => label.initialLineEndX +
            (label.toRight ? label.labelDistance : -label.labelDistance),
        _PieAlignTo.edge => label.toRight
            ? viewRect.right - label.edgeDistance
            : viewRect.left + label.edgeDistance,
      };
      label.anchorX = anchor;
      if (label.toRight) {
        rightmostX = math.max(rightmostX, anchor);
        rightList.add(label);
      } else {
        leftmostX = math.min(leftmostX, anchor);
        leftList.add(label);
      }
    }
    // alignTo: 'labelLine' unifies same-side text anchors to the outermost leader line endpoint.
    for (final label in labels) {
      if (label.alignTo != _PieAlignTo.labelLine) continue;
      label.anchorX = label.toRight ? rightmostX : leftmostX;
    }
    // Truncation: edge's available width is decided jointly by the initial second segment endpoint and edgeDistance;
    // an explicit `label.width` wins (rich text must also fold padding into the outer box width).
    for (final label in truncate ? labels : const <_OuterLabel>[]) {
      final available = switch (label.alignTo) {
        _PieAlignTo.none => label.toRight
            ? viewRect.right - label.anchorX - label.bleedMargin
            : label.anchorX - viewRect.left - label.bleedMargin,
        _PieAlignTo.labelLine => label.toRight
            ? viewRect.right - rightmostX - label.bleedMargin
            : leftmostX - viewRect.left - label.bleedMargin,
        _PieAlignTo.edge => label.toRight
            ? viewRect.right -
                label.edgeDistance -
                label.initialLineEndX -
                label.labelDistance
            : label.initialLineEndX -
                label.labelDistance -
                viewRect.left -
                label.edgeDistance,
      };
      final fixedWidth = label.fixedWidth;
      final limit = fixedWidth == null
          ? available
          : switch (label.text) {
              RichTextElement element =>
                fixedWidth + element.spec.padding.horizontal,
              _ => fixedWidth,
            };
      _truncateLabel(
        label.text,
        label.originalText,
        label.style,
        label.measurer,
        limit,
      );
    }
    // Left and right columns push apart separately by initial y; minMargin is the minimum spacing between adjacent text blocks.
    for (final column in <List<_OuterLabel>>[leftList, rightList]) {
      if (column.isEmpty) continue;
      column.sort((a, b) => a.elbow.dy.compareTo(b.elbow.dy));
      var previousBottom = double.negativeInfinity;
      for (final label in column) {
        final height = label.text.boundingRect.height;
        var top = label.elbow.dy - height / 2;
        final minimum = previousBottom + label.minMargin;
        if (top < minimum) top = minimum;
        label.textTop = top;
        previousBottom = top + height;
      }
      final last = column.last;
      final overflow =
          last.textTop + last.text.boundingRect.height - (viewRect.bottom - 2);
      if (overflow > 0) {
        for (final label in column) {
          label.textTop -= overflow;
        }
      }
      final topOverflow = viewRect.top + 2 - column.first.textTop;
      if (topOverflow > 0) {
        for (final label in column) {
          label.textTop += topOverflow;
        }
      }
    }
    // Primitive order keeps data order (tests / hit-testing stability depend on it); only positions changed.
    for (final label in labels) {
      final width = label.text.boundingRect.width;
      final height = label.text.boundingRect.height;
      // `none` / `labelLine` anchorX is the text's inner edge; `edge` is the outer edge.
      final targetLeft = switch (label.alignTo) {
        _PieAlignTo.edge =>
          label.toRight ? label.anchorX - width : label.anchorX,
        _ => label.toRight ? label.anchorX : label.anchorX - width,
      };
      switch (label.text) {
        case TextElement text:
          text.offset = Offset(targetLeft, label.textTop);
        case RichTextElement text:
          text.offset = Offset(targetLeft, label.textTop);
      }
      // Rich text does no width truncation; long text still clamps back into viewRect per the old behavior; plain text has already
      // converged to the available width in the `truncate` branch, so the shift here is usually 0.
      final shift = SeriesLabel.clampInto(label.text, viewRect, margin: 2);
      final actualLeft = targetLeft + shift.dx;
      final actualRight = actualLeft + width;
      final centerY = label.textTop + height / 2 + shift.dy;
      final lineEndX = label.toRight
          ? actualLeft - label.labelDistance
          : actualRight + label.labelDistance;
      if (label.showLine) {
        final path = Path()
          ..moveTo(label.lineStart.dx, label.lineStart.dy)
          ..lineTo(label.elbow.dx, centerY);
        // With length2 = 0 (and no edge pushing the endpoint farther), there is no horizontal second segment.
        if ((lineEndX - label.elbow.dx).abs() > 0.01) {
          path.lineTo(lineEndX, centerY);
        }
        labelElements.add(PathElement(
          path: path,
          strokeWidth: 1,
          stroke: Paint()
            ..color = label.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        )
          ..id = seriesItemId(seriesIndex, label.dataIndex)
          ..opacity = label.opacity);
      }
      textElements.add(label.text
        ..id = seriesItemId(seriesIndex, label.dataIndex)
        ..opacity = label.opacity);
    }
  }

  // ---------------------------------------------------------------------------
  // Parsing utilities
  // ---------------------------------------------------------------------------

  /// `'50%'` converts by [total]; numbers are px; illegal values return null.
  static double? _parsePercent(Object? value, double total) {
    if (value is num) {
      final number = value.toDouble();
      return number.isFinite ? number : null;
    }
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.endsWith('%')) {
      final percent =
          double.tryParse(text.substring(0, text.length - 1).trim());
      if (percent == null || !percent.isFinite) return null;
      return percent / 100 * total;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }

  static String? _roseType(Object? value) {
    if (value == 'radius' || value == 'area') return value as String;
    return null;
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

/// One valid data item (`null` / non-finite / non-positive values removed).
class _PieItem {
  const _PieItem({
    required this.dataIndex,
    required this.value,
    required this.name,
  });

  /// The original data index, deciding the palette color-taking position.
  final int dataIndex;

  /// The value already clamped to > 0.
  final double value;

  /// The data item name (`{name, value}` shape), possibly empty.
  final String? name;
}

/// What an outside label needs for the dodging phase: initial geometry and layout parameters.
class _OuterLabel {
  _OuterLabel({
    required this.text,
    required this.originalText,
    required this.lineStart,
    required this.elbow,
    required this.initialLineEndX,
    required this.toRight,
    required this.alignTo,
    required this.labelDistance,
    required this.edgeDistance,
    required this.bleedMargin,
    required this.minMargin,
    required this.fixedWidth,
    required this.color,
    required this.opacity,
    required this.dataIndex,
    required this.showLine,
  });

  final Element text;

  /// The original text before truncation (used when rearranging plain-text labels).
  final String originalText;
  final Offset lineStart;

  /// Leader line elbow: fixed on the outer arc direction at `fullRadius + labelLine.length`.
  final Offset elbow;

  /// The un-dodged second segment's horizontal endpoint x (`elbow.dx ± labelLine.length2`).
  final double initialLineEndX;
  final bool toRight;
  final _PieAlignTo alignTo;
  final double labelDistance;
  final double edgeDistance;
  final double bleedMargin;
  final double minMargin;

  /// An explicit `label.width` (content width); non-null wins over the pie available width.
  final double? fixedWidth;
  final Color color;
  final double opacity;
  final int dataIndex;
  final bool showLine;

  /// The laid-out text anchor (`none` / `labelLine` = the text's inner edge, `edge` = the outer edge).
  double anchorX = 0;

  /// The laid-out text block's top edge.
  double textTop = 0;

  TextStyle get style => switch (text) {
        TextElement e => e.spec.style,
        RichTextElement e => e.spec.baseStyle,
        _ => const TextStyle(),
      };

  TextMeasurer get measurer => switch (text) {
        TextElement e => e.measurer,
        RichTextElement e => e.measurer,
        _ => throw StateError('pie label must be a text element'),
      };
}

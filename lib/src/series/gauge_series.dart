import 'dart:math' as math;
import 'dart:typed_data' show Float64List;
import 'dart:ui'
    show
        BlurStyle,
        Color,
        FontWeight,
        MaskFilter,
        Offset,
        Paint,
        PaintingStyle,
        Path,
        Rect,
        Size,
        TextAlign;

import 'package:flutter/painting.dart' show TextStyle;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../chart/visual_map.dart' show VisualColorResult;
import '../geometry/path_builder.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show ThemeModel, parseColor;
import '../util/debug_warn.dart';
import 'fill_style.dart';
import 'series_label.dart';
import 'symbol.dart';
import 'visual_map_color.dart';

/// The `gauge` series renderer: arc axis line + major ticks / tick values + pointer + value text.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/gauge/GaugeSeries.ts#defaultOption` (`startAngle: 225`, `endAngle: -45`, `radius: '75%'`, `min: 0`, `max: 100`, `axisLine.lineStyle.width: 10`, `splitLine.length: 10`, `axisLabel.distance: 15`, `detail.offsetCenter: [0, '40%']`)
/// - `src/chart/gauge/GaugeView.ts` (angles negated, then `cos/sin` land on screen; radii and offsets of ticks / labels / pointer)
///
/// **Invariants**
/// - Angle semantics match ECharts: `startAngle` / `endAngle` are **option angles** (degrees, 0° = 3 o'clock, counterclockwise positive). Screen point = `center + (cos(-angle), sin(-angle)) * radius` (pixel y axis downward).
/// - Pointer angles strictly follow `start + (value - min) / (max - min) * (end - start)`, with the ratio clamped to `0..1` (ECharts `linearMap(..., true)`).
/// - `radius` percentage base is `min(chartRect.width, chartRect.height) / 2`, `center` percentages convert by canvas width / height respectively; both relative to the whole canvas.
/// - With no data, the arc band and ticks are still drawn (an ECharts gauge is "a pointer with data + static ticks"), just without pointer and value text.
/// - **Each valid data item** gets one pointer + one value text + one title (aligned with `GaugeView`'s `data.each` multi-pointer rule): the `idx`-th item's pointer angle is computed independently from that item's `value`, and colors take the palette by `idx` (ECharts `colorBy: 'data'`). Titles take `data[idx].name`, falling back to the series `name` when missing.
/// - When `min == max`, the pointer lands on `startAngle` and produces no NaN.
///
/// **Known deviations**
/// - The default `splitNumber` matches ECharts (**10**); explicit configs win.
/// - `pointer.icon` supports built-in symbols and `path://` (scale rules aligned with `createSymbol`'s `keepAspect`); `image://` logs one downgrade line and falls back to the ECharts default PointerPath pointer geometry (no synchronous image decoding, avoiding "fake support"). `pointer.showAbove` / `anchor.showAbove` affect draw order inside the group but do not model arbitrary `z2`.
/// - `pointer.itemStyle` supports `color` (including `'auto'`), `borderColor` / `borderWidth`, `shadowColor` / `shadowBlur` / `shadowOffsetX` / `shadowOffsetY` (shadows are simulated with a blurred copy of the same path, `sigma = shadowBlur / 2`, aligned with zrender SVG's `feDropShadow stdDeviation`).
/// - `anchor` defaults to `size` from the ECharts default **6px** (not 10); supports built-in symbols, `path://`, `itemStyle.color/borderColor/borderWidth`. `image://` anchors are skipped with a downgrade log.
/// - `progress` supports `overlap: true/false` (`false` allocates concentric inner tracks per data item), `clip: true/false` (`false` allows going past the start/end angles, drawing at most one full turn), `roundCap` (Sausage round ends, including `axisLine.roundCap`), `itemStyle.color` (including `'auto'` and **linear gradients**). Gradients generate the shader from that progress arc's own bounding box (zrender `createLinearGradient` rule).
/// - Titles default to `+0.2r` below the center (ECharts `title.offsetCenter: [0, '20%']`); value text defaults to `+0.4r`. Multiple data items share the same default offsets, and **without `detail.offsetCenter` configured, multiple texts overlap** (ECharts does the same; multi-pointer scenes need per-item `offsetCenter`).
/// - `detail.rich` / `title.rich` reuse the [RichTextSpec] pipeline: formatter string templates first substitute `{value}`, then split by `{style|text}`; fields undeclared in `rich` inherit the plain text style (ECharts 6 `richInheritPlainLabel: true`).
/// - `splitLine.distance` / `axisTick.distance` / `axisLabel.distance` are read from the option, defaulting to 10 / 10 / 15 respectively; `axisLabel.formatter` supports `{value}` in string templates (functions are already stripped at the JSON / use-case layer).
/// - `axisLabel.rotate` supports numeric degrees, `'radial'`, `'tangential'`; numeric degrees use zrender's counterclockwise angle semantics like ECharts. When `rotate == 0`, replicate ECharts' `align` / `verticalAlign` by tick direction (left/right/top/bottom four sides).
/// - When `splitLine.lineStyle.color` / `axisTick.lineStyle.color` / `axisLabel.color` is `'auto'`, take colors from the `axisLine` color band by that tick's percentage (ECharts `GaugeView#getColor`); `axisLabel.color: 'inherit'` is the same as `'auto'`.
/// - `clockwise: false` flips everything by **swapping the normalized start/end angles** (arc band / ticks / pointer share the same pair of angles), without replicating ECharts `normalizeArcAngles`' "pad to a full circle" behavior under cross-0° combinations; `'radial'` / `'tangential'` rotation angles are computed from this implementation's screen angles, and when arc band geometry matches ECharts the two are exactly equivalent.
/// - Data items with missing / non-finite values are **skipped entirely** (no pointer / value / title drawn); ECharts draws a pointer at a `NaN` angle and empty text.
/// - `progress` animation, `axisLine` gradients / `detail.backgroundColor` and other text boxes are unimplemented.
/// - emphasis is wired in by SP5: pointers and progress arcs participate in hit testing (progress carries `series:{i}:item:{j}`, tooltip / emphasis resolve to the corresponding data item); the arc band / ticks / values / titles / anchors are decoration layers and do not participate in hit testing.
class GaugeSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const GaugeSeriesRenderer();

  /// The default minimum value.
  static const double defaultMin = 0;

  /// The default maximum value.
  static const double defaultMax = 100;

  /// The default start angle (option angle, degrees).
  static const double defaultStartAngle = 225;

  /// The default end angle (option angle, degrees).
  static const double defaultEndAngle = -45;

  /// The default radius percentage (of `min(width, height) / 2`).
  static const double defaultRadiusPercent = 75;

  /// The default major tick interval count (ECharts `GaugeSeries.defaultOption.splitNumber`).
  static const int defaultSplitNumber = 10;

  /// The default axis line width (px).
  static const double defaultAxisLineWidth = 10;

  /// The default progress arc width (px, ECharts `progress.width`).
  static const double defaultProgressWidth = 10;

  /// The default axis line color (ECharts `tokens.color.neutral10`).
  static const Color defaultAxisLineColor = Color(0xFFE8EBF0);

  /// The dark theme default axis line color.
  ///
  /// ECharts `theme/dark.ts` overrides the gauge `axisLine.lineStyle.color` to `tokens.darkColor.neutral05`; that token becomes `#040810` after HSL transformation, matching the dark background (SSR measured `rgba(4,8,16,1)`).
  static const Color defaultDarkAxisLineColor = Color(0xFF040810);

  /// The default pointer length (percentage of radius).
  static const double defaultPointerLengthPercent = 60;

  /// The default pointer base width (px).
  static const double defaultPointerWidth = 6;

  /// The default tick line length (px).
  static const double defaultSplitLineLength = 10;

  /// The default spacing from tick lines to the axis line outer edge (px, ECharts `splitLine.distance`).
  static const double defaultSplitLineDistance = 10;

  /// The default spacing from minor ticks to the axis line outer edge (px, ECharts `axisTick.distance`).
  static const double defaultAxisTickDistance = 10;

  /// The default spacing from tick text to the tick line inner edge (px, ECharts `axisLabel.distance`).
  static const double defaultAxisLabelDistance = 15;

  /// The default tick text font size.
  static const double defaultLabelFontSize = 12;

  /// The default value text font size (ECharts `detail.fontSize: 30`).
  static const double defaultDetailFontSize = 30;

  /// The default anchor size (px, ECharts `anchor.size: 6`).
  static const double defaultAnchorSize = 6;

  /// The anchor default fill color (ECharts `tokens.color.neutral00`).
  static const Color defaultAnchorColor = Color(0xFFFFFFFF);

  /// The minor tick default subdivision count (ECharts `axisTick.splitNumber`).
  static const double defaultAxisTickSplitNumber = 5;

  /// The minor tick default length (px, ECharts `axisTick.length`).
  static const double defaultAxisTickLength = 6;

  /// The minor tick default line width (px).
  static const double defaultAxisTickWidth = 1;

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

    final raw = context.model.raw;
    final min = _asDouble(raw['min']) ?? defaultMin;
    final max = _asDouble(raw['max']) ?? defaultMax;
    final radius = _radius(context);
    if (radius == null) return group;

    final center = _center(context);
    final startAngle = _asDouble(raw['startAngle']) ?? defaultStartAngle;
    final endAngle = _asDouble(raw['endAngle']) ?? defaultEndAngle;
    final clockwise = raw['clockwise'] != false;
    // Arc band / ticks / pointer share the same pair of normalized angles: with `clockwise: false`, swap the start/end angles uniformly — flipping any one place alone would put the arc band on the other side of the ticks.
    final angles = normalizedAngles(
      startAngle: startAngle,
      endAngle: endAngle,
      clockwise: clockwise,
    );

    final axisLine = _asMap(raw['axisLine']);
    final axisLineWidth = _positiveOr(
      _asDouble(_asMap(axisLine?['lineStyle'])?['width']),
      defaultAxisLineWidth,
    );
    final axisColors = _axisColors(context, axisLine);

    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;
    final decorationBlur = context.emphasisBlursDecorations;
    final staticOpacity =
        decorationBlur ? (config?.blurOpacityAt(1, progress) ?? 1.0) : 1.0;
    if (axisLine?['show'] != false) {
      _addAll(
        group,
        _withOpacity(
          _axisBand(
            center: center,
            radius: radius,
            startAngle: angles.start,
            endAngle: angles.end,
            width: axisLineWidth,
            colors: axisColors,
            roundCap: axisLine?['roundCap'] == true,
          ),
          staticOpacity,
        ),
      );
    }

    final splitNumber = _splitNumber(raw);
    _addAll(
      group,
      _withOpacity(
        _ticks(
          context: context,
          center: center,
          radius: radius,
          min: min,
          max: max,
          startAngle: angles.start,
          endAngle: angles.end,
          splitNumber: splitNumber,
          axisLineWidth: axisLineWidth,
          axisColors: axisColors,
        ),
        staticOpacity,
      ),
    );

    final pointerOption = _asMap(raw['pointer']);
    final showPointer = pointerOption?['show'] != false;
    final pointerShowAbove = pointerOption?['showAbove'] != false;
    final anchorOption = _asMap(raw['anchor']);
    final showAnchor = anchorOption?['show'] == true;
    final anchorShowAbove = anchorOption?['showAbove'] == true;

    final items = _values(context.model);
    final visual = SeriesVisualMap.parse(context);
    final span = max - min;
    // The pointer base color is computed early: `detail.color: 'inherit'` shares a host color with the pointer (an ECharts gauge's host = pointer / axisLine auto color, with visualMap participating).
    final pointerColors = <int, Color>{};
    for (final item in items) {
      final visualColor = visual?.colorAtDataIndex(context, item.dataIndex);
      final color = visualColor?.color ?? _colorFor(context, item.dataIndex);
      final fraction = span == 0 || !span.isFinite
          ? 0.0
          : ((item.value - min) / span).clamp(0.0, 1.0);
      pointerColors[item.dataIndex] = _pointerColor(
        context: context,
        dataIndex: item.dataIndex,
        axisColors: axisColors,
        fraction: fraction,
        fallback: color,
        visualColor: visualColor,
      );
    }

    void addTexts() {
      for (final item in items) {
        _addAll(
          group,
          _withOpacity(
            _detail(
              context,
              center,
              radius,
              item.value,
              item.dataIndex,
              inheritColor: pointerColors[item.dataIndex],
            ),
            staticOpacity,
          ),
        );
      }
      for (final item in items) {
        _addAll(
          group,
          _withOpacity(
            _title(context, center, radius, item.dataIndex),
            staticOpacity,
          ),
        );
      }
    }

    // ECharts `_renderTitleAndDetail`'s z2 depends on `pointer.showAbove`: default true → drawn after the pointer (on top of the text); false → after the text.
    if (pointerShowAbove) addTexts();
    if (showAnchor && !anchorShowAbove) {
      _addAll(
        group,
        _withOpacity(
          _anchor(context, center, radius, anchorOption),
          staticOpacity,
        ),
      );
    }

    for (final item in items) {
      final pointerAngle = angleForValue(
        value: item.value,
        min: min,
        max: max,
        startAngle: startAngle,
        endAngle: endAngle,
        clockwise: clockwise,
      );
      final itemPointer =
          _mergedOption(context.model, item.dataIndex, 'pointer');
      final length = _nonNegativeOr(
        _parsePercent(itemPointer?['length'], radius),
        radius * defaultPointerLengthPercent / 100,
      );
      final width = _nonNegativeOr(
        _parsePercent(itemPointer?['width'], radius),
        defaultPointerWidth,
      );
      final offset = _offsetCenter(itemPointer?['offsetCenter'], radius);
      final pointerIcon = pointerOption?['icon'];
      final keepAspect = itemPointer?['keepAspect'] == true;
      // ECharts `pointer.setStyle(itemModel.getModel(['pointer','itemStyle']).getItemStyle())`: normal-state stroke / shadow come from itemStyle, and emphasis only overrides the borderColor / borderWidth it explicitly declares.
      final pointerStyle = _asMap(itemPointer?['itemStyle']);
      final normalBorderColor = parseColor(pointerStyle?['borderColor']);
      // ECharts pointer stroke is the zrender Path default lineWidth: with only borderColor configured, draw at 1px; without borderColor, keep no stroke; an explicit borderWidth wins.
      final normalBorderWidth = _nonNegativeOr(
        _asDouble(pointerStyle?['borderWidth']),
        normalBorderColor == null ? 0 : 1,
      );
      final shadowColor = parseColor(pointerStyle?['shadowColor']);
      final shadowBlur = _nonNegativeOr(
        _asDouble(pointerStyle?['shadowBlur']),
        0,
      );
      final shadowOffset = Offset(
        _asDouble(pointerStyle?['shadowOffsetX']) ?? 0,
        _asDouble(pointerStyle?['shadowOffsetY']) ?? 0,
      );

      final state = context.emphasisStateFor(item.dataIndex);
      final emph = state == EmphasisState.emphasis ? config : null;
      final visualColor = visual?.colorAtDataIndex(context, item.dataIndex);
      final pointerBase = pointerColors[item.dataIndex]!;
      final drawColor =
          emph == null ? pointerBase : emph.fillAt(pointerBase, progress);
      final visualOpacity = visualColor?.opacity ?? 1.0;
      final opacity = (state == EmphasisState.blur
              ? (config?.blurOpacityAt(1, progress) ?? 1.0)
              : (emph?.opacityAt(1, progress) ?? 1.0)) *
          visualOpacity;

      if (showPointer) {
        final pointerGroup = GroupElement(
          id: seriesItemId(context.seriesIndex, item.dataIndex),
        );
        final pointerElements = _pointer(
          center: center,
          angle: pointerAngle,
          width: width,
          length: length,
          offsetCenter: offset,
          icon: pointerIcon is String ? pointerIcon : null,
          keepAspect: keepAspect,
          color: drawColor,
          strokeColor: emph?.borderColor == null
              ? normalBorderColor
              : Color.lerp(
                  const Color(0x00000000),
                  emph!.borderColor!,
                  progress,
                ),
          strokeWidth: emph == null
              ? normalBorderWidth
              : emph.borderWidthAt(normalBorderWidth, progress),
          shadowColor: shadowColor,
          shadowBlur: shadowBlur,
          shadowOffset: shadowOffset,
        );
        for (final element in pointerElements) {
          element.opacity = opacity;
        }
        _addAll(pointerGroup, pointerElements);
        if (pointerGroup.children.isNotEmpty) group.add(pointerGroup);
      }

      // Even when the pointer is hidden, still register a SeriesPoint: the progress arc (if any) is a data item primitive, and tooltip / emphasis need to find this item by dataIndex.
      final tip = _pointerTip(
        center: center,
        angle: pointerAngle,
        length: length,
        offsetCenter: offset,
      );
      if (tip == null) continue;
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: item.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(item.dataIndex),
        value: item.value,
        pixel: tip,
        color: pointerBase,
      ));
    }

    // ECharts default `progress.show: false`; only an explicit true draws the progress arc.
    final progressOption = _asMap(raw['progress']);
    if (progressOption?['show'] == true) {
      final roundCap = progressOption?['roundCap'] == true;
      final overlap = progressOption?['overlap'] != false;
      final clip = progressOption?['clip'] != false;
      final progressWidth = _nonNegativeOr(
        _asDouble(progressOption?['width']),
        defaultProgressWidth,
      );
      final dataCount = context.model.data.length;
      final ringWidth =
          dataCount > 0 ? axisLineWidth / dataCount : progressWidth;
      final entries =
          <({int order, double z2, List<Element> elements, double opacity})>[];
      for (final item in items) {
        final ratio =
            span == 0 || !span.isFinite ? 0.0 : (item.value - min) / span;
        final drawRatio = clip ? ratio.clamp(0.0, 1.0) : ratio;
        final valueAngle =
            angles.start + drawRatio * (angles.end - angles.start);
        final fraction = ratio.clamp(0.0, 1.0);
        final outer = overlap ? radius : radius - item.dataIndex * ringWidth;
        final inner = overlap
            ? radius - progressWidth
            : radius - (item.dataIndex + 1) * ringWidth;
        final progressVisual =
            visual?.colorAtDataIndex(context, item.dataIndex);
        final progressElements = _progressArc(
          center: center,
          inner: inner,
          outer: outer,
          startAngle: angles.start,
          endAngle: valueAngle,
          roundCap: roundCap,
          fill: _progressFill(
            context,
            item.dataIndex,
            axisColors,
            fraction,
            progressVisual,
          ),
          chartRect: chart,
        );
        // ECharts `_renderPointer` calls `setCommonECData` on progress: progress carries dataIndex and can participate in tooltip / emphasis.
        for (final element in progressElements) {
          element.id = seriesItemId(context.seriesIndex, item.dataIndex);
        }
        // With `overlap: true`, ECharts uses `linearMap(value, [min, max], [100, 0], true)` as z2: low values draw later (on top of high-value progress arcs). Reorder ascending here so multi-pointer stacking order matches.
        final z2 = overlap
            ? 100 *
                (1 -
                    ((item.value - min) / (span == 0 ? 1 : span))
                        .clamp(0.0, 1.0))
            : 0.0;
        entries.add((
          order: entries.length,
          z2: z2.toDouble(),
          elements: progressElements,
          opacity: staticOpacity * (progressVisual?.opacity ?? 1.0),
        ));
      }
      entries.sort((a, b) {
        final byZ = a.z2.compareTo(b.z2);
        return byZ != 0 ? byZ : a.order.compareTo(b.order);
      });
      for (final entry in entries) {
        _addAll(
          group,
          _withOpacity(
            entry.elements,
            entry.opacity,
            hitTestEnabled: true,
          ),
        );
      }
    }

    if (!pointerShowAbove) addTexts();
    if (showAnchor && anchorShowAbove) {
      _addAll(
        group,
        _withOpacity(
          _anchor(context, center, radius, anchorOption),
          staticOpacity,
        ),
      );
    }
    return group;
  }

  /// Value → pointer option angle (degrees); the ratio clamps to `0..1`.
  ///
  /// 50% (default `0..100`, `225 → -45`) gives 90°, i.e. the pointer points straight up. With `clockwise: false`, the start/end angles are swapped first, so pointer and arc band / ticks share the direction.
  static double angleForValue({
    required num value,
    num min = defaultMin,
    num max = defaultMax,
    double startAngle = defaultStartAngle,
    double endAngle = defaultEndAngle,
    bool clockwise = true,
  }) {
    final angles = normalizedAngles(
      startAngle: startAngle,
      endAngle: endAngle,
      clockwise: clockwise,
    );
    final span = max.toDouble() - min.toDouble();
    if (span == 0 || !span.isFinite) return angles.start;
    final ratio = ((value.toDouble() - min.toDouble()) / span).clamp(0.0, 1.0);
    return angles.start + ratio * (angles.end - angles.start);
  }

  /// The normalized start/end angles: `clockwise: false` swaps the start/end angles.
  ///
  /// **Single source**: the arc band, major ticks, and pointer all compute geometry from this method's result, so `clockwise` only flips the whole circle — never "arc band and ticks each going their own way".
  static ({double start, double end}) normalizedAngles({
    required double startAngle,
    required double endAngle,
    required bool clockwise,
  }) {
    return clockwise
        ? (start: startAngle, end: endAngle)
        : (start: endAngle, end: startAngle);
  }

  /// Option angle (degrees) → screen unit vector.
  static Offset unitVector(double angleDegrees) {
    final radians = -angleDegrees * math.pi / 180;
    return Offset(math.cos(radians), math.sin(radians));
  }

  // ---------------------------------------------------------------------------
  // Arc band / ticks / pointer
  // ---------------------------------------------------------------------------

  /// Appends a group of primitives to a group (`GroupElement` has only a single `add`).
  static void _addAll(GroupElement group, List<Element> elements) {
    for (final element in elements) {
      group.add(element);
    }
  }

  /// Returns as-is after setting opacity in bulk, for easy `_addAll` chaining.
  ///
  /// [hitTestEnabled] defaults to `false`: ticks / axis band / values / titles are decoration and do not participate in hit testing; progress is a data item primitive (ECharts `setCommonECData`), pass `true`.
  static List<Element> _withOpacity(
    List<Element> elements,
    double opacity, {
    bool hitTestEnabled = false,
  }) {
    for (final element in elements) {
      element.opacity = opacity;
      element.hitTestEnabled = hitTestEnabled;
    }
    return elements;
  }

  /// The ring band with outer radius [radius] and inner radius `radius - width`; colors segmented by percentage.
  ///
  /// [startAngle] / [endAngle] must be [normalizedAngles]'s output: the sweep angle derives directly from it (screen angle = `-option` angle) and no longer reads `clockwise` separately.
  ///
  /// When [roundCap] is `true`, each segment uses Sausage geometry (ECharts `axisLine.roundCap`): each segment's two ends get a semicircle of radius `(outer - inner) / 2`. ECharts likewise draws Sausage **per segment**, so multi-segment color band boundaries each carry a semicircle too (not only at the outer two ends).
  static List<Element> _axisBand({
    required Offset center,
    required double radius,
    required double startAngle,
    required double endAngle,
    required double width,
    required List<({double fraction, Color color})> colors,
    bool roundCap = false,
  }) {
    final inner = radius - width;
    if (inner <= 0) return const <Element>[];
    final sweep = _sweepRadians(startAngle: startAngle, endAngle: endAngle);
    final startRadians = -startAngle * math.pi / 180;

    final elements = <Element>[];
    var from = 0.0;
    for (final stop in colors) {
      final to = stop.fraction.clamp(0.0, 1.0);
      if (to <= from) continue;
      final segmentStart = startRadians + sweep * from;
      final segmentSweep = sweep * (to - from);
      final path = roundCap
          ? _sausagePath(
              center: center,
              inner: inner,
              outer: radius,
              startRadians: segmentStart,
              sweepRadians: segmentSweep,
            )
          : _ringPath(
              center: center,
              inner: inner,
              outer: radius,
              startRadians: segmentStart,
              sweepRadians: segmentSweep,
            );
      if (path.getBounds().isEmpty) continue;
      elements.add(
        PathElement(
          path: path,
          fill: Paint()
            ..color = stop.color
            ..style = PaintingStyle.fill,
        ),
      );
      from = to;
      if (from >= 1) break;
    }
    // After ECharts `sectors.reverse()` and then add: earlier-declared color segments draw last (covering later-declared segments and their round ends at boundaries). Flat-headed color bands with no overlap look unchanged.
    return elements.reversed.toList(growable: false);
  }

  /// Major tick lines + tick values.
  ///
  /// The color `'auto'` (tick lines / minor tick lines / labels) takes colors from the `axisLine` color band by that tick's percentage (ECharts `GaugeView#getColor`), no longer theme gray.
  ///
  /// `axisLabel.rotate` supports numeric angles / `'radial'` / `'tangential'`. Numeric angles are zrender's counterclockwise angles like ECharts; the two keywords convert to "screen angles" by ECharts `_renderTicks`' formula and then to counterclockwise angles.
  static List<Element> _ticks({
    required SeriesContext context,
    required Offset center,
    required double radius,
    required double min,
    required double max,
    required double startAngle,
    required double endAngle,
    required int splitNumber,
    required double axisLineWidth,
    required List<({double fraction, Color color})> axisColors,
  }) {
    final elements = <Element>[];
    final splitLine = _asMap(context.model.raw['splitLine']);
    final showSplitLine = splitLine?['show'] != false;
    final label = _asMap(context.model.raw['axisLabel']);
    final showLabel = label?['show'] != false;
    final tickLength = _positiveOr(
      _asDouble(splitLine?['length']),
      defaultSplitLineLength,
    );
    final labelFontSize = _asDouble(label?['fontSize']) ?? defaultLabelFontSize;
    final labelColorRaw = label?['color'];
    final labelBaseStyle = context.resolved.textStyle.copyWith(
      fontSize: labelFontSize,
      color: parseColor(labelColorRaw) ?? context.theme.axisLabelColor,
    );
    final splitColorRaw = _asMap(splitLine?['lineStyle'])?['color'];
    final tickColor = parseColor(splitColorRaw) ?? context.theme.axisLineColor;
    final tickWidth =
        _positiveOr(_asDouble(_asMap(splitLine?['lineStyle'])?['width']), 3);

    final axisTick = _asMap(context.model.raw['axisTick']);
    final showMinorTick = axisTick?['show'] != false;
    final minorSplitNumber = _positiveOr(
      _asDouble(axisTick?['splitNumber']),
      defaultAxisTickSplitNumber,
    ).round();
    final minorLength = _positiveOr(
      _asDouble(axisTick?['length']),
      defaultAxisTickLength,
    );
    final minorWidth = _positiveOr(
      _asDouble(_asMap(axisTick?['lineStyle'])?['width']),
      defaultAxisTickWidth,
    );
    final minorColorRaw = _asMap(axisTick?['lineStyle'])?['color'];
    final minorColor =
        parseColor(minorColorRaw) ?? context.theme.axisTickMinorColor;

    // Ticks shrink inward from the arc band outer edge; text then gives way inward by tick length and two spacings.
    // ECharts `_renderTicks`: `distance = splitLine.distance + axisLineWidth`, and labels give way from the tick line inner edge by `axisLabel.distance + splitLine.distance`.
    // `distance` allows negatives (ECharts uses it to push labels outside the axis line; EX-gauge-grade has axisLabel.distance = -60); only non-finite values are rejected.
    final splitDistance = _finiteOr(
      _asDouble(splitLine?['distance']),
      defaultSplitLineDistance,
    );
    final labelDistance = _finiteOr(
      _asDouble(label?['distance']),
      defaultAxisLabelDistance,
    );
    final tickDistance = _finiteOr(
      _asDouble(axisTick?['distance']),
      defaultAxisTickDistance,
    );
    final labelFormatter = label?['formatter'];
    final labelRotate = label?['rotate'];
    final outer = radius - axisLineWidth - splitDistance;
    final inner = outer - tickLength;
    final minorOuter = radius - axisLineWidth - tickDistance;
    final minorInner = minorOuter - minorLength;
    final labelRadius = radius - tickLength - (labelDistance + splitDistance);
    if (outer <= 0) return elements;

    // ECharts `normalizeArcAngles` normalizes angle 1 into `[0, 2π)` and then shifts as a whole; the rotation angle formula depends on this absolute screen angle (e.g. `'radial'`'s > 90° flip). Here [startAngle] is the option angle, the screen angle takes the negative, and the sweep direction is `start - end`.
    final screenStart = _mod360(-startAngle);
    final screenSweep = startAngle - endAngle;

    // Minor axisTick ticks fill between major ticks (ECharts default splitNumber 5 → 4 per segment).
    if (showMinorTick && minorSplitNumber > 1 && minorInner > 0) {
      for (var i = 0; i < splitNumber; i++) {
        for (var j = 1; j < minorSplitNumber; j++) {
          final t = (i + j / minorSplitNumber) / splitNumber;
          final angle = startAngle + (endAngle - startAngle) * t;
          final unit = unitVector(angle);
          final builder = PathBuilder()
            ..moveTo(
              center.dx + unit.dx * minorOuter,
              center.dy + unit.dy * minorOuter,
            )
            ..lineTo(
              center.dx + unit.dx * minorInner,
              center.dy + unit.dy * minorInner,
            );
          final color = _isAutoColor(minorColorRaw)
              ? _colorAt(axisColors, t)
              : minorColor;
          elements.add(
            PathElement(
              path: builder.build(),
              strokeWidth: minorWidth,
              stroke: Paint()
                ..color = color
                ..style = PaintingStyle.stroke
                ..strokeWidth = minorWidth,
            ),
          );
        }
      }
    }

    for (var i = 0; i <= splitNumber; i++) {
      final angle = startAngle + (endAngle - startAngle) * i / splitNumber;
      final unit = unitVector(angle);
      final fraction = splitNumber == 0 ? 0.0 : i / splitNumber;
      if (showSplitLine && outer > 0 && inner > 0) {
        final builder = PathBuilder()
          ..moveTo(center.dx + unit.dx * outer, center.dy + unit.dy * outer)
          ..lineTo(center.dx + unit.dx * inner, center.dy + unit.dy * inner);
        final color = _isAutoColor(splitColorRaw)
            ? _colorAt(axisColors, fraction)
            : tickColor;
        elements.add(
          PathElement(
            path: builder.build(),
            strokeWidth: tickWidth,
            stroke: Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = tickWidth,
          ),
        );
      }
      if (!showLabel || labelRadius <= 0) continue;
      final value =
          splitNumber == 0 ? min : min + (max - min) * i / splitNumber;
      final style = _isAutoColor(labelColorRaw)
          ? labelBaseStyle.copyWith(color: _colorAt(axisColors, fraction))
          : labelBaseStyle;
      final screenAngle = screenStart + screenSweep * fraction;
      final rotation = _labelRotation(labelRotate, screenAngle);
      final anchor = Offset(
        center.dx + unit.dx * labelRadius,
        center.dy + unit.dy * labelRadius,
      );
      elements.add(SeriesLabel.build(
        text: _formattedValue(labelFormatter, value),
        anchor: anchor,
        position: 'center',
        style: style,
        measurer: context.measurer,
        // ECharts `_renderTicks`: without rotation, pick alignment by direction so labels do not press onto the arc band; with rotation, use uniform center alignment with the anchor as the rotation axis.
        align: rotation == 0
            ? (unit.dx < -0.4
                ? TextAlign.left
                : (unit.dx > 0.4 ? TextAlign.right : TextAlign.center))
            : TextAlign.center,
        verticalAlign: rotation == 0
            ? (unit.dy < -0.8 ? 'top' : (unit.dy > 0.8 ? 'bottom' : 'middle'))
            : 'middle',
        rotate: rotation,
      ));
    }
    return elements;
  }

  /// Whether `axisLabel.color` / tick line color is `'auto'` (ECharts uses the axisLine color band).
  ///
  /// `axisLabel.color: 'inherit'` takes the same path as `'auto'` in ECharts `createTextStyle` (`inheritColor = autoColor`), so it is handled as auto here too.
  static bool _isAutoColor(Object? raw) {
    if (raw is! String) return false;
    final value = raw.trim().toLowerCase();
    return value == 'auto' || value == 'inherit';
  }

  /// `axisLabel.rotate` → zrender counterclockwise angle (degrees).
  ///
  /// [screenAngle] is that tick's **screen angle** (degrees, y axis downward, clockwise positive), the same rule as `angle` in ECharts `_renderTicks`. ECharts formula:
  /// - `'radial'`: `-angle + 2π`, plus another `π` when greater than `π/2` (keeps text upright);
  /// - `'tangential'`: `-angle - π/2`;
  /// - numbers: used directly as the rotation angle (degrees).
  static double _labelRotation(Object? rotate, double screenAngle) {
    double degrees;
    if (rotate is String) {
      switch (rotate.trim().toLowerCase()) {
        case 'radial':
          degrees = -screenAngle + 360;
          if (degrees > 90) degrees += 180;
        case 'tangential':
          degrees = -screenAngle - 90;
        default:
          return 0;
      }
    } else {
      final value = _asDouble(rotate);
      if (value == null || !value.isFinite) return 0;
      degrees = value;
    }
    // Normalize to (-180, 180]: whole-circle multiples do not affect the final orientation but make test assertions stable.
    var normalized = degrees % 360;
    if (normalized > 180) normalized -= 360;
    if (normalized <= -180) normalized += 360;
    return normalized;
  }

  /// Angles normalize to `[0, 360)`.
  static double _mod360(double degrees) {
    final value = degrees % 360;
    return value < 0 ? value + 360 : value;
  }

  /// The default pointer tip pixel; returns `null` on illegal radius / angle (no NaN produced).
  static Offset? pointerTip({
    required Offset center,
    required double radius,
    required double angle,
  }) {
    return _pointerTip(
      center: center,
      angle: angle,
      length: radius * defaultPointerLengthPercent / 100,
      offsetCenter: Offset.zero,
    );
  }

  /// The pointer tip pixel: the local `(offsetX, offsetY - length)` mapped to screen.
  static Offset? _pointerTip({
    required Offset center,
    required double angle,
    required double length,
    required Offset offsetCenter,
  }) {
    if (!length.isFinite || length <= 0) return null;
    final direction = unitVector(angle);
    final normal = Offset(-direction.dy, direction.dx);
    final tip = center +
        normal * offsetCenter.dx +
        direction * (length - offsetCenter.dy);
    if (!tip.dx.isFinite || !tip.dy.isFinite) return null;
    return tip;
  }

  /// Pointer geometry: the ECharts `PointerPath` default kite shape, or a `pointer.icon` symbol.
  ///
  /// `PointerPath.buildPath` draws in local coordinates (screen y downward, pointer upward): base `(x, y + w * k)`, left wing `(x - w, y)`, tip `(x, y - r)`, right wing `(x + w, y)`, where `k = width >= r / 3 ? 1 : 2`. The element is rotated `-(angle + π/2)` as a whole before landing on the option angle direction; this implementation maps directly by direction / normal and does not depend on zrender's rotation convention.
  ///
  /// `pointer.icon` supports built-in symbols and `path://`: symbol box width `width`, height `length`, with the box bottom midpoint aligned to `offsetCenter` (ECharts `createSymbol`'s `x = offsetX - width / 2, y = offsetY - length`). `image://` does not support synchronous decoding; log one downgrade line, then fall back to the default PointerPath (no fake image pointer).
  ///
  /// Shadows are simulated with a blurred copy of the same path: `MaskFilter.blur`'s sigma takes `shadowBlur / 2`, the same rule as zrender SVG `feDropShadow`'s `stdDeviation`; `shadowOffsetX/Y` is implemented by translating the copy.
  static List<Element> _pointer({
    required Offset center,
    required double angle,
    required double width,
    required double length,
    required Offset offsetCenter,
    required Color color,
    String? icon,
    bool keepAspect = false,
    Color? strokeColor,
    double strokeWidth = 0,
    Color? shadowColor,
    double shadowBlur = 0,
    Offset shadowOffset = Offset.zero,
  }) {
    if (!width.isFinite || !length.isFinite || width <= 0 || length <= 0) {
      return const <Element>[];
    }
    final direction = unitVector(angle);
    final normal = Offset(-direction.dy, direction.dx);
    Offset toScreen(double x, double y) => center + normal * x - direction * y;

    Path defaultPointerPath() {
      final tail = width * (width >= length / 3 ? 1 : 2);
      final base = toScreen(offsetCenter.dx, offsetCenter.dy + tail);
      final left = toScreen(offsetCenter.dx - width, offsetCenter.dy);
      final tip = toScreen(offsetCenter.dx, offsetCenter.dy - length);
      final right = toScreen(offsetCenter.dx + width, offsetCenter.dy);
      return Path()
        ..moveTo(base.dx, base.dy)
        ..lineTo(left.dx, left.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(right.dx, right.dy)
        ..close();
    }

    var iconType = icon?.trim();
    if (iconType == 'none') return const <Element>[];
    if (iconType != null && iconType.startsWith('image://')) {
      debugWarn(
        'gauge pointer.icon "$iconType" is not supported (only built-in '
        'symbols and path://); falling back to the default pointer shape.',
        key: 'gauge.pointer.icon.image',
      );
      iconType = null;
    }

    Path path;
    if (iconType == null || iconType.isEmpty) {
      path = defaultPointerPath();
    } else {
      final local = SymbolPath.build(
        iconType,
        center: Offset(
          offsetCenter.dx,
          offsetCenter.dy - length / 2,
        ),
        size: Size(width, length),
        keepAspect: keepAspect,
      );
      if (local.getBounds().isEmpty) {
        debugWarn(
          'gauge pointer.icon "$iconType" produced an empty path; falling '
          'back to the default pointer shape.',
          key: 'gauge.pointer.icon.empty',
        );
        path = defaultPointerPath();
      } else {
        // Local coordinates → screen: x along the normal, y downward along -direction.
        path = local.transform(Float64List.fromList(<double>[
          normal.dx, normal.dy, 0, 0, //
          -direction.dx, -direction.dy, 0, 0, //
          0, 0, 1, 0, //
          center.dx, center.dy, 0, 1, //
        ]));
      }
    }

    final stroke = strokeColor == null || strokeWidth <= 0
        ? null
        : (Paint()
          ..color = strokeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth);
    final elements = <Element>[];
    if (shadowColor != null && shadowColor.opacity > 0 && shadowBlur > 0) {
      elements.add(PathElement(
        path: shadowOffset == Offset.zero ? path : path.shift(shadowOffset),
        fill: Paint()
          ..color = shadowColor
          ..style = PaintingStyle.fill
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowBlur / 2),
      ));
    }
    elements.add(
      PathElement(
        path: path,
        fill: Paint()
          ..color = color
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: strokeWidth,
      ),
    );
    return elements;
  }

  /// The progress arc: a ring sector / Sausage from the normalized start angle to [endAngle].
  ///
  /// [inner] / [outer] are given by the caller: with `overlap: true`, the same track (width takes `progress.width`); with `overlap: false`, concentric inner tracks per data item (width takes `axisLine.width / data.count()`, aligned with ECharts `createProgress`). A `clip: false` end angle may pass the start/end angles; drawing wraps at most one full turn.
  ///
  /// [roundCap] uses ECharts `Sausage` geometry: each end gets a semicircle of `(outer - inner) / 2`. When the value is `min`, ECharts' Sausage degenerates into a zero-area "there and back" path, which likewise produces no primitive here.
  ///
  /// [fill]'s gradient generates the shader from **this arc segment's own** bounding box (zrender `createLinearGradient` reads `el.getBoundingRect()`), and `chartRect` supplies the canvas coordinates for `global: true` gradient conversion.
  static List<Element> _progressArc({
    required Offset center,
    required double inner,
    required double outer,
    required double startAngle,
    required double endAngle,
    required FillStyle fill,
    required Rect chartRect,
    bool roundCap = false,
  }) {
    if (inner < 0 || outer <= 0 || inner >= outer) {
      return const <Element>[];
    }
    final sweep = _sweepRadians(startAngle: startAngle, endAngle: endAngle);
    if (sweep == 0 || !sweep.isFinite) return const <Element>[];
    const fullCircle = math.pi * 2;
    final startRadians = -startAngle * math.pi / 180;
    final Path path;
    if (roundCap) {
      path = _sausagePath(
        center: center,
        inner: inner,
        outer: outer,
        startRadians: startRadians,
        sweepRadians: sweep,
      );
    } else {
      // A sector beyond a full circle is visually a full circle; avoids platform differences of arcTo on >360°.
      final clamped = sweep.clamp(-fullCircle, fullCircle).toDouble();
      path = _ringPath(
        center: center,
        inner: inner,
        outer: outer,
        startRadians: startRadians,
        sweepRadians: clamped,
      );
    }
    if (path.getBounds().isEmpty) return const <Element>[];
    return <Element>[
      PathElement(
        path: path,
        fill: fill.paint(path.getBounds(), chartRect: chartRect),
      ),
    ];
  }

  /// Pointer color: data item `pointer.itemStyle.color` > series `pointer.itemStyle.color` > visualMap > palette. `'auto'` takes the axisLine color band.
  ///
  /// ECharts `_renderPointer` first `useStyle(data visual)` and then overrides `pointer.itemStyle`, so an explicit pointer color **beats** visualMap; only when unconfigured does it fall back to the data visual color.
  static Color _pointerColor({
    required SeriesContext context,
    required int dataIndex,
    required List<({double fraction, Color color})> axisColors,
    required double fraction,
    required Color fallback,
    required VisualColorResult? visualColor,
  }) {
    final pointer = _mergedOption(context.model, dataIndex, 'pointer');
    final raw = _asMap(pointer?['itemStyle'])?['color'];
    if (raw is String && raw.trim().toLowerCase() == 'auto') {
      return _colorAt(axisColors, fraction);
    }
    final explicit = parseColor(raw);
    if (explicit != null) return explicit;
    return visualColor?.color ?? fallback;
  }

  /// The anchor: ECharts `_renderAnchor`, default `show: false`, `size: 6`, `icon: circle`, `itemStyle.color: neutral00`, `borderColor: theme[0]`, `borderWidth: 0`.
  ///
  /// An `image://` icon cannot be expressed in the pure Path render layer: skip it and log one downgrade line.
  static List<Element> _anchor(
    SeriesContext context,
    Offset center,
    double radius,
    Map<String, dynamic>? anchor,
  ) {
    final icon = (anchor?['icon'] as String?)?.trim() ?? 'circle';
    if (icon.startsWith('image://')) {
      debugWarn(
        'gauge anchor.icon "$icon" is not supported (only built-in symbols '
        'and path://); the anchor is skipped.',
        key: 'gauge.anchor.icon.image',
      );
      return const <Element>[];
    }
    final size = _positiveOr(
      _asDouble(anchor?['size']),
      defaultAnchorSize,
    );
    final offset = _offsetCenter(anchor?['offsetCenter'], radius);
    final itemStyle = _asMap(anchor?['itemStyle']);
    final fillColor = parseColor(itemStyle?['color']) ?? defaultAnchorColor;
    // ECharts `defaultOption.anchor.itemStyle.borderColor` is the literal `tokens.color.theme[0]` evaluated when defaultOption is evaluated, and does not change with option.color / custom theme palettes.
    final borderColor = parseColor(itemStyle?['borderColor']) ??
        ThemeModel.light.colorPalette.first;
    final borderWidth = _nonNegativeOr(
      _asDouble(itemStyle?['borderWidth']),
      0,
    );
    final path = SymbolPath.build(
      icon,
      center: center + offset,
      size: Size(size, size),
      keepAspect: anchor?['keepAspect'] == true,
    );
    if (path.getBounds().isEmpty) return const <Element>[];
    final stroke = borderWidth > 0
        ? (Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = borderWidth)
        : null;
    return <Element>[
      PathElement(
        path: path,
        fill: Paint()
          ..color = fillColor
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: borderWidth,
      ),
    ];
  }

  /// progress fill priority: data item `progress.itemStyle.color` > series `progress.itemStyle.color` > visualMap color > `_colorFor` (data item / series itemStyle, series color, palette). `color: 'auto'` takes the axisLine color band.
  ///
  /// An explicit color may be a solid color or an ECharts linear gradient object (`colorStops`); gradients generate the shader from that progress arc's bounding box. Confirmed by ECharts probe: an explicit `progress.itemStyle.color` overrides visualMap, while the pointer always uses the visualMap color (overriding `itemStyle.color`).
  static FillStyle _progressFill(
    SeriesContext context,
    int dataIndex,
    List<({double fraction, Color color})> axisColors,
    double fraction,
    VisualColorResult? visual,
  ) {
    final item = dataIndex < context.model.data.length
        ? context.model.data[dataIndex]
        : null;
    final itemProgress = item is Map ? _asMap(item['progress']) : null;
    final seriesProgress = _asMap(context.model.raw['progress']);
    final candidates = <Object?>[
      _asMap(itemProgress?['itemStyle'])?['color'],
      _asMap(seriesProgress?['itemStyle'])?['color'],
    ];
    for (final candidate in candidates) {
      if (candidate is String && candidate.trim().toLowerCase() == 'auto') {
        return FillStyle.solid(_colorAt(axisColors, fraction));
      }
      final fill = FillStyle.parse(
        candidate,
        key: 'gauge.progress.itemStyle.color',
      );
      if (fill != null) return fill;
    }
    return FillStyle.solid(visual?.color ?? _colorFor(context, dataIndex));
  }

  /// Takes colors from the axisLine color band by percentage (ECharts `getColor`).
  static Color _colorAt(
    List<({double fraction, Color color})> colors,
    double fraction,
  ) {
    if (colors.isEmpty) return const Color(0x00000000);
    if (fraction <= 0) return colors.first.color;
    for (final stop in colors) {
      if (stop.fraction >= fraction) return stop.color;
    }
    return colors.last.color;
  }

  /// Value text: `detail.offsetCenter` defaults to `[0, '40%']` (below the center).
  ///
  /// A data item's own `detail` overrides the series-level config (ECharts multi-pointer scenes use it to stagger multiple values); the default color is the theme text color (ECharts `tokens.color.primary`, i.e. `ThemeModel.textStyle.color`). `detail.color: 'inherit'` follows [inheritColor] (same source as pointer / axisLine auto colors).
  static List<Element> _detail(
    SeriesContext context,
    Offset center,
    double radius,
    double value,
    int dataIndex, {
    Color? inheritColor,
  }) {
    final detail = _mergedOption(context.model, dataIndex, 'detail');
    if (detail?['show'] == false) return const <Element>[];
    final offsetCenter = detail?['offsetCenter'];
    var dx = 0.0;
    var dy = radius * 0.4;
    if (offsetCenter is List && offsetCenter.length >= 2) {
      dx = _parsePercent(offsetCenter[0], radius) ?? 0;
      dy = _parsePercent(offsetCenter[1], radius) ?? dy;
    }
    final rawColor = detail?['color'];
    final detailColor = SeriesLabel.isInheritColor(rawColor)
        ? (inheritColor ?? context.theme.textStyle.color)
        : (parseColor(rawColor) ?? context.theme.textStyle.color);
    final text = _detailText(detail, value);
    final anchor = Offset(center.dx + dx, center.dy + dy);
    final style = context.resolved.textStyle.copyWith(
      fontSize: _asDouble(detail?['fontSize']) ?? defaultDetailFontSize,
      fontWeight: FontWeight.bold,
      color: detailColor,
    );
    return _gaugeText(
      context: context,
      option: detail,
      text: text,
      anchor: anchor,
      style: style,
    );
  }

  /// A data item title: `data[idx].name` wins, falling back to the series `name` when missing; empty strings are not drawn.
  ///
  /// Defaults to `+0.2r` below the center (ECharts `title.offsetCenter: [0, '20%']`), with the default color `tokens.color.secondary` (`ThemeModel.axisLabelColor`).
  static List<Element> _title(
    SeriesContext context,
    Offset center,
    double radius,
    int dataIndex,
  ) {
    final name = _itemName(context.model, dataIndex) ?? context.model.name;
    if (name == null || name.isEmpty) return const <Element>[];
    final title = _mergedOption(context.model, dataIndex, 'title');
    if (title?['show'] == false) return const <Element>[];
    final offsetCenter = title?['offsetCenter'];
    var dy = radius * 0.2;
    var dx = 0.0;
    if (offsetCenter is List && offsetCenter.length >= 2) {
      dx = _parsePercent(offsetCenter[0], radius) ?? 0;
      dy = _parsePercent(offsetCenter[1], radius) ?? dy;
    }
    return _gaugeText(
      context: context,
      option: title,
      text: name,
      anchor: Offset(center.dx + dx, center.dy + dy),
      style: context.resolved.textStyle.copyWith(
        fontSize: _asDouble(title?['fontSize']) ?? 16,
        color: parseColor(title?['color']) ?? context.theme.axisLabelColor,
      ),
    );
  }

  /// A single inline text (detail / title): with `rich`, take [RichTextSpec], otherwise plain text.
  ///
  /// The formatter's `{value}` has already been substituted by the caller; `rich`'s `{style|text}` markers are parsed by [RichTextParser]. An explicit `color` is already merged into [style], and `rich` segments without a declared color inherit it (ECharts 6 `richInheritPlainLabel: true`).
  static List<Element> _gaugeText({
    required SeriesContext context,
    required Map<String, dynamic>? option,
    required String text,
    required Offset anchor,
    required TextStyle style,
  }) {
    final rich = SeriesLabel.richSpecOfLabel(
      option,
      text,
      style,
      fallbackAlign: TextAlign.center,
    );
    if (rich != null) {
      return <Element>[
        SeriesLabel.buildRich(
          spec: rich,
          anchor: anchor,
          position: 'center',
          measurer: context.measurer,
          align: TextAlign.center,
        ),
      ];
    }
    return <Element>[
      SeriesLabel.build(
        text: text,
        anchor: anchor,
        position: 'center',
        style: style,
        measurer: context.measurer,
      ),
    ];
  }

  /// The ring band path: outer arc forward + inner arc backward, closed.
  static Path _ringPath({
    required Offset center,
    required double inner,
    required double outer,
    required double startRadians,
    required double sweepRadians,
  }) {
    final outerRect = Rect.fromCircle(center: center, radius: outer);
    final innerRect = Rect.fromCircle(center: center, radius: inner);
    final startInner = Offset(
      center.dx + inner * math.cos(startRadians),
      center.dy + inner * math.sin(startRadians),
    );
    final builder = PathBuilder()
      ..moveTo(startInner.dx, startInner.dy)
      ..arcTo(
          outerRect, startRadians * 180 / math.pi, sweepRadians * 180 / math.pi)
      ..arcTo(
        innerRect,
        (startRadians + sweepRadians) * 180 / math.pi,
        -sweepRadians * 180 / math.pi,
      )
      ..close();
    return builder.build();
  }

  /// The Sausage path (ECharts `src/util/shape/sausage.ts`): a ring sector + semicircles at both ends.
  ///
  /// In screen coordinates (y downward), a positive `sweepRadians` means increasing angle (visually clockwise). The start semicircle runs from the inner arc endpoint around to the outer arc endpoint (away from the sweep direction), and the end semicircle runs from the outer arc endpoint back to the inner arc endpoint; when `|sweep| >= 2π`, ECharts' seam semicircle lies entirely inside the ring band, equivalent to a plain full circle, so draw a full circle directly here (also avoiding the arcTo start=end platform degeneration: Skia discards such 360° arcs).
  static Path _sausagePath({
    required Offset center,
    required double inner,
    required double outer,
    required double startRadians,
    required double sweepRadians,
  }) {
    const fullCircle = math.pi * 2;
    final r0 = math.max(inner, 0.0);
    final r = math.max(outer, 0.0);
    final clockwise = sweepRadians >= 0;
    if (sweepRadians.abs() >= fullCircle) {
      // Full circle: ECharts only keeps the end semicircle at the seam, which lies entirely inside the ring band and looks the same as a plain ring band; draw a full circle directly here to avoid the arcTo start=end platform degeneration.
      if (r0 <= 0) {
        return Path()..addOval(Rect.fromCircle(center: center, radius: r));
      }
      return _ringPath(
        center: center,
        inner: r0,
        outer: r,
        startRadians: startRadians,
        sweepRadians: clockwise ? fullCircle : -fullCircle,
      );
    }
    final dr = (r - r0) * 0.5;
    final ringCenter = r0 + dr;
    final end = startRadians + sweepRadians;
    final start = startRadians;
    final arcSweep = sweepRadians;
    final unitStart = Offset(math.cos(start), math.sin(start));
    final unitEnd = Offset(math.cos(end), math.sin(end));
    final capStart = center + unitStart * ringCenter;
    final capEnd = center + unitEnd * ringCenter;
    final capSweep = clockwise ? math.pi : -math.pi;

    final builder = PathBuilder();
    final innerStart = center + unitStart * r0;
    builder.moveTo(innerStart.dx, innerStart.dy);
    _arcDegrees(builder, capStart, dr, start - math.pi, capSweep);
    _arcDegrees(builder, center, r, start, arcSweep);
    _arcDegrees(builder, capEnd, dr, end - fullCircle, capSweep);
    if (r0 != 0) {
      _arcDegrees(builder, center, r0, end, -arcSweep);
    }
    return builder.build();
  }

  /// Appends one arc segment to [builder] in degrees; skips when the radius is 0 / sweep is 0.
  static void _arcDegrees(
    PathBuilder builder,
    Offset center,
    double radius,
    double startRadians,
    double sweepRadians,
  ) {
    if (radius <= 0 || sweepRadians == 0) return;
    builder.arcTo(
      Rect.fromCircle(center: center, radius: radius),
      startRadians * 180 / math.pi,
      sweepRadians * 180 / math.pi,
    );
  }

  /// The screen sweep angle (radians): `dart:ui` screen angles are `-optionAngle`, so the sweep takes the opposite sign.
  ///
  /// [startAngle] / [endAngle] have already been normalized by [normalizedAngles]; this only converts units — reading `clockwise` again would flip the arc band against the ticks.
  static double _sweepRadians({
    required double startAngle,
    required double endAngle,
  }) {
    return -(endAngle - startAngle) * math.pi / 180;
  }

  // ---------------------------------------------------------------------------
  // Config parsing
  // ---------------------------------------------------------------------------

  /// The center: `center: [x, y]`, numbers in px, `'x%'` converts by canvas width / height.
  static Offset _center(SeriesContext context) {
    final chart = context.chartRect;
    final raw = context.model.raw['center'];
    if (raw is List && raw.length >= 2) {
      final x = _parsePercent(raw[0], chart.width);
      final y = _parsePercent(raw[1], chart.height);
      if (x != null && y != null) {
        return Offset(chart.left + x, chart.top + y);
      }
    }
    return chart.center;
  }

  /// The radius: `'75%'` base is `min(width, height) / 2`; numbers are px.
  static double? _radius(SeriesContext context) {
    final chart = context.chartRect;
    final base = math.min(chart.width, chart.height) / 2;
    final raw = context.model.raw['radius'];
    final radius = raw == null
        ? base * defaultRadiusPercent / 100
        : _parsePercent(raw, base);
    if (radius == null || !radius.isFinite || radius <= 0) return null;
    return radius;
  }

  /// Axis line color segments: `axisLine.lineStyle.color` supports `[[fraction, color], ...]` or a single color; the default uses the gauge axis line color neutral10 (without changing the global splitLineColor).
  static List<({double fraction, Color color})> _axisColors(
    SeriesContext context,
    Map<String, dynamic>? axisLine,
  ) {
    final raw = _asMap(axisLine?['lineStyle'])?['color'];
    final fallback =
        context.theme.isDark ? defaultDarkAxisLineColor : defaultAxisLineColor;
    if (raw is List && raw.isNotEmpty && raw.first is List) {
      final stops = <({double fraction, Color color})>[];
      for (final entry in raw) {
        if (entry is! List || entry.length < 2) continue;
        final fraction = _asDouble(entry[0]);
        final color = parseColor(entry[1]);
        if (fraction == null || color == null) continue;
        stops.add((fraction: fraction, color: color));
      }
      if (stops.isNotEmpty) return stops;
    }
    return <({double fraction, Color color})>[
      (fraction: 1, color: parseColor(raw) ?? fallback),
    ];
  }

  /// `splitNumber`: only integers > 0 take effect, otherwise the default 10 (ECharts default).
  static int _splitNumber(Map<String, dynamic> raw) {
    final value = _asDouble(raw['splitNumber']);
    if (value == null || !value.isFinite || value < 1) {
      return defaultSplitNumber;
    }
    return value.round();
  }

  /// Data item → value; skips when there is no data item / the item's value is non-finite, keeping the original `dataIndex`.
  ///
  /// Each valid item corresponds to one pointer, one value text, and one title (the ECharts multi-pointer rule).
  static List<_GaugeValue> _values(SeriesModel model) {
    final values = <_GaugeValue>[];
    for (var i = 0; i < model.data.length; i++) {
      final raw = model.valueAt(i);
      if (raw == null) continue;
      final number = raw.toDouble();
      if (!number.isFinite) continue;
      values.add(_GaugeValue(dataIndex: i, value: number));
    }
    return values;
  }

  /// The `name` in the data item option; non-strings / empty strings return `null`.
  static String? _itemName(SeriesModel model, int dataIndex) {
    if (dataIndex < 0 || dataIndex >= model.data.length) return null;
    final item = model.data[dataIndex];
    if (item is! Map) return null;
    final name = item['name'];
    if (name is! String || name.isEmpty) return null;
    return name;
  }

  /// The merged sub-config (`pointer` / `detail` / `title`): data-item level overrides series level.
  ///
  /// What ECharts reads with `data.getItemModel(idx).getModel('detail')` is the merged "data item > series" result; here keys are overridden one by one, and unconfigured keys keep the series level.
  static Map<String, dynamic>? _mergedOption(
    SeriesModel model,
    int dataIndex,
    String key,
  ) {
    final series = _asMap(model.raw[key]);
    Map<String, dynamic>? item;
    if (dataIndex >= 0 && dataIndex < model.data.length) {
      final data = model.data[dataIndex];
      if (data is Map) item = _asMap(data[key]);
    }
    if (item == null) return series;
    if (series == null) return item;
    return <String, dynamic>{...series, ...item};
  }

  /// Pointer color: data item `itemStyle.color` > series `itemStyle.color` > series `color` > palette.
  ///
  /// Palette indexes: `colorBy: 'series'` uses `seriesIndex`, everything else (gauge's default per-item coloring) uses `dataIndex` — **without stacking `seriesIndex + dataIndex`**, or the second pointer would skip one color slot.
  static Color _colorFor(SeriesContext context, int dataIndex) {
    final raw = context.model.raw;
    final item = dataIndex < context.model.data.length
        ? context.model.data[dataIndex]
        : null;
    final itemStyle = item is Map ? _asMap(item['itemStyle']) : null;
    final itemColor = parseColor(itemStyle?['color']);
    if (itemColor != null) return itemColor;
    final explicit = parseColor(_asMap(raw['itemStyle'])?['color']) ??
        parseColor(raw['color']);
    if (explicit != null) return explicit;
    // colorBy:'series' uses the global palette slot; the default per-item scope is allocated uniformly by the shared resolver (same-name reuse, explicit colors take no slot), so legend colors and pointer colors match.
    return context.dataColors?.colorForData(context.seriesIndex, dataIndex) ??
        context.resolved.colorAt(_paletteIndex(context, dataIndex));
  }

  /// Palette index: `colorBy: 'series'` → seriesIndex, otherwise → dataIndex.
  static int _paletteIndex(SeriesContext context, int dataIndex) =>
      context.model.raw['colorBy'] == 'series'
          ? context.paletteSlot
          : dataIndex;

  /// Value text: `detail.formatter` supports `{value}`; defaults to integer formatting.
  static String _detailText(Map<String, dynamic>? detail, double value) {
    return _formattedValue(detail?['formatter'], value);
  }

  /// ECharts `formatLabel`: a string formatter is used as a template as a whole, with `{value}` replaced by the rounded value text (without a placeholder, the template is output as-is); the default uses the value text. Formatter functions are already stripped at the JSON / use-case layer, so only strings are consumed here.
  static String _formattedValue(Object? formatter, double value) {
    final text = SeriesLabel.formatNumber(_round(value));
    if (formatter is String) {
      return formatter.replaceAll('{value}', text);
    }
    return text;
  }

  /// `offsetCenter: [x, y]` → pixel offset; each array item supports numbers / percentages (base is the radius [total]). Missing / illegal components count as 0 (ECharts default `[0, 0]`).
  static Offset _offsetCenter(Object? raw, double total) {
    if (raw is! List || raw.length < 2) return Offset.zero;
    return Offset(
      _parsePercent(raw[0], total) ?? 0,
      _parsePercent(raw[1], total) ?? 0,
    );
  }

  /// Tick values round to 6 decimal places, removing float accumulation error.
  static num _round(double value) {
    final rounded = double.parse(value.toStringAsFixed(6));
    return rounded == rounded.roundToDouble() ? rounded.round() : rounded;
  }

  /// `'50%'` converts by [total]; numbers are px; illegal values return `null`.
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

  static double _positiveOr(double? value, double fallback) =>
      value != null && value.isFinite && value >= 0 ? value : fallback;

  /// Synonymous with [_positiveOr]; the name stresses that non-negative configs like `width` allow 0.
  static double _nonNegativeOr(double? value, double fallback) =>
      _positiveOr(value, fallback);

  /// Any finite number (including negatives); `distance` allows negatives to push ticks / labels outward.
  static double _finiteOr(double? value, double fallback) =>
      value != null && value.isFinite ? value : fallback;
}

/// One valid data item: the raw `dataIndex` + main value.
class _GaugeValue {
  const _GaugeValue({required this.dataIndex, required this.value});

  /// The raw index in `model.data` (pointer colors and data-item-level configs address by it).
  final int dataIndex;

  /// The main value (guaranteed finite).
  final double value;
}

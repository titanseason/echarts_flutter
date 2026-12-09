import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect, Size;

import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'bar_grid.dart';
import 'bar_series.dart' show BarSeriesRenderer;
import 'fill_style.dart';
import 'mark.dart';
import 'series_label.dart';
import 'symbol.dart';

/// The `pictorialBar` series renderer: fills bars with symbols (single / repeated / clipped).
///
/// Reference implementation (ECharts 5.5 `src/chart/bar/PictorialBarView.ts`):
/// - `prepareBarLength`: `symbolBoundingData` → pixel length; by default a single symbol uses the bar length,
///   repeated uses the distance from the **plot area edge to the 0 baseline**.
/// - `prepareSymbolSize`: `symbolSize`'s category component converts by **bar width**, the numeric component converts by
///   bar width when repeating, by `|boundingLength|` when not repeating; default `['100%', '100%']`.
/// - `prepareLayoutInfo`: `symbolMargin` (default `'15%'`, trailing `!` supported) decides repeat
///   count and spacing; `symbolPosition` / `symbolOffset` decide where the whole glyph group lands.
/// - `createOrUpdateClip`: with `symbolClip: true`, clips repeated glyphs to the bar length along the value axis.
///
/// **Invariants**
/// - The bar grid shares [BarGrid] with `bar`: category bandwidth, column width / offset, stack baseline, horizontal /
///   vertical rectangle rules are fully identical; `pictorialBar` lays out by ECharts' **same-type grouping**
///   (columns only with other `pictorialBar`s), default `barGap: '-100%'` (overlapping).
/// - One data item = one `SeriesPoint` (not one per repeated glyph), anchored at the value
///   endpoint center; tooltip / emphasis / id use the same rule as `bar`.
/// - `''` / `'-'` / `null` / non-finite values **skip only that data item**, without affecting other items in the same series.
/// - A non-category base axis (two value axes) explicitly throws [UnsupportedError]: without category bandwidth the bar
///   width cannot be derived, exactly the same rule as `bar`.
/// - `path://` goes through [SymbolPath]'s aspect-preserving contain scaling; `image://` is explicitly unsupported (one
///   debug log and skip that item), never silently drawn as a square.
///
/// **Known deviations**
/// - Animation / easing (`animationDelay`, `symbolRepeatDirection`'s per-frame order) are unimplemented;
///   `symbolRepeatDirection` has no effect on the final picture of **identical** glyphs, so it is not modeled separately.
/// - `symbolRotate`, `symbolPatternSize`, `emphasis.scale` / background slot /
///   `borderRadius` / `barMinWidth` / `large` are unimplemented, logging one debug line when configured.
/// - `itemStyle.color` supports ECharts linear gradients: `global:false` generates per **each repeated
///   glyph's own bounding box** (zrender generates `getBoundingRect()` per Path);
///   `markPoint` / `markLine` / `markArea` are wired in, with column offsets from the same source as bar centers.
/// - Stacking: ECharts 5.5's `PictorialBarSeries` nulls out `stack` (no stacking);
///   this implementation supports `stack` per `bar`'s stacking rule (a subset enhancement, including `stackBase`), but
///   stack keys are isolated by type (`SeriesModel.stackKey` prefixes pictorialBar), accumulating only with
///   other `pictorialBar`s, never summing across types with same-named `bar`s.
/// - `path://` is aspect-preserving contain (ECharts stretches to fill); see
///   `SUPPORT.md` for the detailed percentage semantics.
class PictorialBarSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const PictorialBarSeriesRenderer();

  /// Default symbol: `PictorialBarSeries.defaultOption.symbol = 'circle'`.
  static const String defaultSymbol = 'circle';

  /// Default `symbolMargin`: `PictorialBarView`'s `retrieve(..., '15%')`.
  static const String defaultSymbolMargin = '15%';

  /// Default `symbolSize`: `PictorialBarView`'s `['100%', '100%']`.
  static const String defaultSymbolSize = '100%';

  /// The glyph count cap for a single data item.
  ///
  /// ECharts sets no cap, so `symbolRepeat: 100000` would directly create a hundred thousand primitives; the render layer
  /// builds synchronously per frame, so cap by the existing `animationThreshold` rule here,
  /// logging one de-dupe line when exceeded (not silently), so one frame never draws hundreds of thousands of Paths.
  static const int maxRepeatTimes = 1000;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final coord = context.cartesian;
    if (coord == null) return group;

    // pictorialBar must have a category base axis: dual value axes have no category bandwidth (ECharts would derive it from
    // adjacent point spacing, which this implementation does not support), failing explicitly with the same rule as bar.
    if (coord.xAxis.type != AxisType.category &&
        coord.yAxis.type != AxisType.category) {
      throw UnsupportedError(
        'PictorialBarSeriesRenderer needs one category base axis; both value '
        'axes (x=${coord.xAxis.type}, y=${coord.yAxis.type}) are not supported '
        '(ECharts derives the band from data gaps, this renderer does not).',
      );
    }

    _warnUnsupported(context);

    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;
    final markColor = _markColor(context);
    // markArea draws before the bars (ECharts' mark* share the layer with data primitives, areas below).
    final areas = MarkBuilder.buildSeriesAreas(
      context: context,
      coord: coord,
      color: markColor,
    );
    if (areas != null) {
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          areas,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(areas);
    }

    final horizontal = BarGrid.isHorizontal(coord);
    final bandWidth = BarGrid.bandWidth(
      context,
      coord,
      horizontal,
      seriesTypes: BarGrid.pictorialBarTypes,
    );
    if (bandWidth == null || bandWidth <= 0) return group;

    final column = BarGrid.columnLayout(
      context,
      bandWidth,
      horizontal,
      seriesTypes: BarGrid.pictorialBarTypes,
      gapDefault: BarGrid.defaultPictorialBarGapRatio,
    );
    if (column.width <= 0) return group;

    // ECharts pictorialBar defaults to `clip: false` (many examples draw no axes, so glyphs need to overflow
    // the plot area); with an explicit `clip: true`, clip the whole series to `plotRect`. Marks and labels
    // are sibling unclipped nodes and are not clipped with the glyphs.
    final drawGroup = GroupElement();
    if (context.model.raw['clip'] == true) {
      drawGroup.clipRect = context.plotRect;
    }
    group.add(drawGroup);

    final values = context.model.numericValues;
    final raw = context.model.raw;

    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      if (value == null || !value.isFinite) continue;

      final item = _itemMap(context.model.data[i]);
      if (item?['symbolRotate'] != null) {
        debugWarn(
          'pictorialBar does not implement symbolRotate (series or data item); '
          'glyphs are drawn upright.',
          key: 'pictorialBar.symbolRotate',
        );
      }
      if (_asMap(item?['itemStyle'])?['borderRadius'] != null) {
        debugWarn(
          'pictorialBar glyphs are symbols, itemStyle.borderRadius does not '
          'apply; the value was ignored.',
          key: 'pictorialBar.borderRadius',
        );
      }
      final start = BarGrid.stackStart(context, i);
      final end = start + value;

      final categoryCenter = horizontal
          ? coord.yToPixel(i) + column.centerOffset
          : coord.xToPixel(i) + column.centerOffset;
      final categoryStart = categoryCenter - column.width / 2;

      final basePx = horizontal ? coord.xToPixel(start) : coord.yToPixel(start);
      final endPx = horizontal ? coord.xToPixel(end) : coord.yToPixel(end);
      final zeroPx = horizontal ? coord.xToPixel(0) : coord.yToPixel(0);
      final barLength = endPx - basePx;

      final repeat =
          _RepeatMode.of(item?['symbolRepeat'] ?? raw['symbolRepeat']);
      final clip = (item?['symbolClip'] ?? raw['symbolClip']) == true;
      final boundingLength = _boundingLength(
        context: context,
        coord: coord,
        horizontal: horizontal,
        spec: item?['symbolBoundingData'] ?? raw['symbolBoundingData'],
        barLength: barLength,
        zeroPx: zeroPx,
        repeat: repeat.enabled,
      );
      // ECharts `pxSign = boundingLength > 0 ? 1 : -1`: the pixel direction decides which side glyphs
      // expand toward (y axis downward is positive, so vertical positive bars are usually -1).
      final pxSign = boundingLength > 0 ? 1.0 : -1.0;

      final itemStyle = _asMap(item?['itemStyle']);
      final seriesStyle = _asMap(raw['itemStyle']);
      // Compute the base color / tooltip color first: even when a glyph cannot be drawn (image:// / degenerate size),
      // the data item still needs an interaction point, so tooltips must not lose items "because they cannot be drawn".
      final baseFill = _fillFor(context, i, itemStyle);
      final anchor = horizontal
          ? Offset(endPx, categoryCenter)
          : Offset(categoryCenter, endPx);
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: i,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(i),
        value: value,
        pixel: anchor,
        color: baseFill.color,
      ));

      final symbolType = _symbolType(item, raw);
      if (symbolType.startsWith('image://')) {
        debugWarn(
          'pictorialBar does not support image:// symbols; the data item was '
          'skipped (use a built-in symbol or path://).',
          key: 'pictorialBar.imageSymbol',
        );
        continue;
      }

      final symbolSize = _symbolSize(
        spec: item?['symbolSize'] ?? raw['symbolSize'],
        horizontal: horizontal,
        categorySize: column.width,
        boundingLength: boundingLength,
        repeat: repeat.enabled,
      );
      if (symbolSize == null) continue;
      final glyphWidth = symbolSize.width;
      final glyphHeight = symbolSize.height;

      final borderWidth =
          _borderWidth(itemStyle) ?? _borderWidth(seriesStyle) ?? 0.0;
      final valueGlyphLength = horizontal ? glyphWidth : glyphHeight;
      final unitLength = math.max(valueGlyphLength + borderWidth, 0.0);

      final plan = _RepeatPlan.resolve(
        repeat: repeat,
        boundingLength: boundingLength,
        cutLength: barLength,
        unitLength: unitLength,
        marginSpec:
            item?['symbolMargin'] ?? raw['symbolMargin'] ?? defaultSymbolMargin,
        marginBase: valueGlyphLength,
      );
      if (plan == null) continue;

      final position = _symbolPosition(item, raw);
      final sizeFix = pxSign * plan.pathLength / 2;
      final pathPositionValue = switch (position) {
        'end' => boundingLength - sizeFix,
        'center' => boundingLength / 2,
        _ => sizeFix,
      };
      final symbolOffset = _symbolOffset(
        item?['symbolOffset'] ?? raw['symbolOffset'],
        glyphWidth,
        glyphHeight,
      );

      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final FillStyle fillStyle;
      if (emph == null) {
        fillStyle = baseFill;
      } else {
        fillStyle = baseFill.mapColors(
          (Color stop) => emph.fillAt(stop, progress),
        );
      }
      final baseOpacity =
          _opacityOf(itemStyle) ?? _opacityOf(seriesStyle) ?? 1.0;
      final opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(baseOpacity, progress) ?? baseOpacity);
      final strokeColor = emph?.borderColor ??
          parseColor(itemStyle?['borderColor']) ??
          parseColor(seriesStyle?['borderColor']);
      final drawBorderWidth = emph == null
          ? borderWidth
          : emph.borderWidthAt(borderWidth, progress);
      final stroke = strokeColor != null && drawBorderWidth > 0
          ? (Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke)
          : null;

      final centers = <Offset>[];
      if (!repeat.enabled) {
        centers.add(_glyphCenter(
          horizontal: horizontal,
          categoryStart: categoryStart,
          categorySize: column.width,
          basePx: basePx,
          value: pathPositionValue,
          offset: symbolOffset,
        ));
      } else {
        for (var index = 0; index < plan.repeatTimes; index++) {
          final along = plan.unit * (index - plan.repeatTimes / 2 + 0.5) +
              pathPositionValue;
          centers.add(_glyphCenter(
            horizontal: horizontal,
            categoryStart: categoryStart,
            categorySize: column.width,
            basePx: basePx,
            value: along,
            offset: symbolOffset,
          ));
        }
      }

      Rect? glyphBounds;
      final glyphs = <({Path path, Rect bounds})>[];
      for (final center in centers) {
        final path = SymbolPath.build(
          symbolType,
          center: center,
          size: Size(glyphWidth, glyphHeight),
        );
        final bounds = path.getBounds();
        if (bounds.isEmpty) continue;
        glyphBounds =
            glyphBounds == null ? bounds : glyphBounds.expandToInclude(bounds);
        glyphs.add((path: path, bounds: bounds));
      }

      Rect? clipRect;
      if (clip) {
        clipRect = _clipRect(
          context: context,
          horizontal: horizontal,
          basePx: basePx,
          endPx: endPx,
        );
        // Zero-length bar + symbolClip: clipping makes it necessarily invisible, so draw no glyph (tooltip still registered).
        if (clipRect == null) {
          glyphs.clear();
          glyphBounds = null;
        }
      }

      if (glyphs.isNotEmpty) {
        final itemGroup =
            GroupElement(id: seriesItemId(context.seriesIndex, i));
        if (clipRect != null) itemGroup.clipRect = clipRect;
        for (final glyph in glyphs) {
          // ECharts makes each repeated glyph an independent Path, and zrender generates the gradient from **that Path's own**
          // bounding box; here likewise build a Paint per glyph, without reusing the whole bar's shader.
          itemGroup.add(
            PathElement(
              path: glyph.path,
              fill: fillStyle.paint(
                glyph.bounds,
                chartRect: context.chartRect,
              ),
              stroke: stroke,
              strokeWidth: drawBorderWidth,
            )..opacity = opacity,
          );
        }
        drawGroup.add(itemGroup);
      }

      final label = _labelOf(
        context,
        i,
        glyphBounds,
        categoryStart,
        column.width,
        basePx,
        horizontal,
        baseFill.color,
      );
      if (label != null) {
        if (state == EmphasisState.blur) {
          label.opacity = config?.blurOpacityAt(1, progress) ?? 1.0;
        }
        label.id = seriesItemId(context.seriesIndex, i);
        // Labels are not clipped with the data item: they can still be hovered when positioned outside the bar (same as bar).
        group.add(label);
      }
    }

    // markLine / markPoint are siblings of labels, unaffected by pictorialBar's clip; column offsets
    // come from `MarkBuilder._MarkContext.barCategoryOffset`, computed from pictorialBar's
    // `barGap: '-100%'` column layout, from the same source as bar centers.
    final marks = MarkBuilder.buildSeriesMarks(
      context: context,
      coord: coord,
      color: markColor,
    );
    if (marks != null) {
      marks.hitTestEnabled = false;
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          marks,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(marks);
    }

    return group;
  }

  /// One glyph's center: walk [value] pixels from [basePx] along the value axis, centered on the category axis.
  static Offset _glyphCenter({
    required bool horizontal,
    required double categoryStart,
    required double categorySize,
    required double basePx,
    required double value,
    required Offset offset,
  }) {
    final category = categoryStart + categorySize / 2;
    if (horizontal) {
      return Offset(basePx + value + offset.dx, category + offset.dy);
    }
    return Offset(category + offset.dx, basePx + value + offset.dy);
  }

  /// `symbolClip`'s clip rectangle: value axis `base..end`, category axis the whole canvas.
  ///
  /// ECharts `clipShape` only clips the value axis (the category axis takes the canvas width); here the category axis uses
  /// `chartRect`, keeping the "not truncated by the category band" semantics without letting glyphs draw outside the canvas.
  /// A zero-length bar returns `null` (necessarily invisible after clipping).
  static Rect? _clipRect({
    required SeriesContext context,
    required bool horizontal,
    required double basePx,
    required double endPx,
  }) {
    final from = math.min(basePx, endPx);
    final to = math.max(basePx, endPx);
    if (to - from <= 1e-9) return null;
    final chart = context.chartRect;
    if (horizontal) {
      return Rect.fromLTRB(from, chart.top, to, chart.bottom);
    }
    return Rect.fromLTRB(chart.left, from, chart.right, to);
  }

  /// `symbolBoundingData` → signed pixel length (relative to the 0 baseline).
  ///
  /// - numbers: map directly by the value axis;
  /// - `[a, b]`: take the end consistent with the bar pixel direction (ECharts `pxSignIdx` rule);
  /// - percentage strings: convert by the **value axis data span** (`min + p% * (max - min)`);
  /// - default: when repeating, use the plot area edge to the 0 baseline, otherwise the bar length itself.
  static double _boundingLength({
    required SeriesContext context,
    required CartesainCoord coord,
    required bool horizontal,
    required Object? spec,
    required double barLength,
    required double zeroPx,
    required bool repeat,
  }) {
    final sign = barLength > 0 ? 1.0 : -1.0;
    if (spec is List && spec.length >= 2) {
      final first = _signedLength(coord, horizontal, spec[0], zeroPx);
      final second = _signedLength(coord, horizontal, spec[1], zeroPx);
      if (first == null || second == null) return barLength;
      return sign > 0 ? math.max(first, second) : math.min(first, second);
    }
    if (spec != null) {
      return _signedLength(coord, horizontal, spec, zeroPx) ?? barLength;
    }
    if (!repeat) return barLength;
    // ECharts `opt.coordSysExtent[valueDim.index][pxSignIdx] - zeroPx`.
    final plot = context.plotRect;
    final edge = horizontal
        ? (sign > 0 ? plot.right : plot.left)
        : (sign > 0 ? plot.bottom : plot.top);
    return edge - zeroPx;
  }

  /// One bounding value (number / percentage) → signed pixel length; illegal input returns `null`.
  static double? _signedLength(
    CartesainCoord coord,
    bool horizontal,
    Object? spec,
    double zeroPx,
  ) {
    final scale = horizontal ? coord.xScale : coord.yScale;
    double? value;
    if (spec is num) {
      value = spec.toDouble();
    } else if (spec is String) {
      final text = spec.trim();
      if (text.endsWith('%')) {
        final percent = double.tryParse(
          text.substring(0, text.length - 1).trim(),
        );
        if (percent != null && percent.isFinite) {
          value = scale.min + percent / 100 * (scale.max - scale.min);
        }
      } else {
        value = double.tryParse(text);
      }
    }
    if (value == null || !value.isFinite) return null;
    final pixel = horizontal ? coord.xToPixel(value) : coord.yToPixel(value);
    if (!pixel.isFinite) return null;
    return pixel - zeroPx;
  }

  /// `symbolSize` normalized to pixel width and height; illegal / degenerate sizes return `null`.
  ///
  /// `symbolSize[i]`'s index is always the **axis dimension** (0 = x / width, 1 = y / height):
  /// - category dimensions convert by bar width [categorySize];
  /// - numeric dimensions convert by bar width under `symbolRepeat`, otherwise by `|boundingLength|`.
  static Size? _symbolSize({
    required Object? spec,
    required bool horizontal,
    required double categorySize,
    required double boundingLength,
    required bool repeat,
  }) {
    final values = <Object?>[null, null];
    if (spec is List) {
      if (spec.isNotEmpty) values[0] = spec[0];
      if (spec.length > 1) values[1] = spec[1];
    } else if (spec != null) {
      values[0] = spec;
      values[1] = spec;
    }
    final valueDim = horizontal ? 0 : 1;
    final categoryBase = categorySize;
    final valueBase = repeat ? categorySize : boundingLength.abs();
    final parsed = <double>[0, 0];
    for (var dim = 0; dim < 2; dim++) {
      final raw = values[dim] ?? defaultSymbolSize;
      final resolved = BarGrid.parsePercent(
        raw,
        dim == valueDim ? valueBase : categoryBase,
      );
      parsed[dim] = (resolved ?? 0).abs();
    }
    if (parsed[0] <= 0 || parsed[1] <= 0) return null;
    return Size(parsed[0], parsed[1]);
  }

  /// `symbolOffset` normalization: `[x, y]`, percentages relative to the **glyph's own width / height**.
  ///
  /// Aligns with zrender `normalizeSymbolOffset`:
  /// - numbers / strings (e.g. `-20`, `'10%'`) apply to both dimensions;
  /// - `[x]` reuses [x] for the second dimension (docs: "defaults to alignment on the x-axis");
  /// - each component converts its percentage by its own base (x by width, y by height).
  static Offset _symbolOffset(Object? spec, double width, double height) {
    if (spec == null) return Offset.zero;
    final Object? xSpec;
    final Object? ySpec;
    if (spec is List) {
      if (spec.isEmpty) return Offset.zero;
      xSpec = spec[0];
      ySpec = spec.length > 1 ? spec[1] : spec[0];
    } else {
      xSpec = spec;
      ySpec = spec;
    }
    return Offset(
      _offsetComponent(xSpec, width),
      _offsetComponent(ySpec, height),
    );
  }

  static double _offsetComponent(Object? value, double base) =>
      BarGrid.parsePercent(value, base) ?? 0;

  /// Label anchor rectangle: the union of the bar rectangle and the repeated glyph group (ECharts `barRectShape`).
  ///
  /// Simplified implementation: based on the bar rectangle, `top` / `bottom` / `left` / `right` still take points
  /// from the bar edges; when the glyph group overflows the bar, [itemBounds] covers it so labels do not press onto glyphs.
  static Element? _labelOf(
    SeriesContext context,
    int dataIndex,
    Rect? itemBounds,
    double categoryStart,
    double categorySize,
    double basePx,
    bool horizontal,
    Color backgroundColor,
  ) {
    final position = SeriesLabel.positionOf(
      context,
      fallback: 'inside',
      dataIndex: dataIndex,
    );
    // Bar rectangle: one band on the category axis, baseline to baseline on the value axis (the glyph group's union falls back to it).
    final barRect = horizontal
        ? Rect.fromLTRB(
            basePx, categoryStart, basePx, categoryStart + categorySize)
        : Rect.fromLTRB(
            categoryStart, basePx, categoryStart + categorySize, basePx);
    final anchorRect =
        itemBounds == null || itemBounds.isEmpty ? barRect : itemBounds;
    return SeriesLabel.buildForDataPoint(
      context: context,
      dataIndex: dataIndex,
      anchor: BarSeriesRenderer.labelAnchor(anchorRect, position),
      fallbackPosition: 'inside',
      hostColor: backgroundColor,
    );
  }

  /// Per-item base color: data item `itemStyle.color` > series `itemStyle.color` >
  /// series `color` > palette (`colorBy: 'data'` by dataIndex).
  ///
  /// `itemStyle.color` supports ECharts linear gradient objects; the returned [FillStyle] has each
  /// glyph generate its shader from its own bounding box (zrender rule). For solid / radial /
  /// conic fallbacks, `gradient == null`, with visual behavior matching the old implementation.
  static FillStyle _fillFor(
    SeriesContext context,
    int dataIndex,
    Map<String, dynamic>? itemStyle,
  ) {
    final raw = context.model.raw;
    final explicit = FillStyle.parse(
          itemStyle?['color'],
          key: 'pictorialBar.itemStyle.color',
        ) ??
        FillStyle.parse(
          _asMap(raw['itemStyle'])?['color'],
          key: 'pictorialBar.seriesItemStyle.color',
        ) ??
        FillStyle.parse(raw['color'], key: 'pictorialBar.color');
    if (explicit != null) return explicit;
    if (raw['colorBy'] == 'data') {
      return FillStyle.solid(
        context.dataColors?.colorForData(context.seriesIndex, dataIndex) ??
            context.resolved.colorAt(dataIndex),
      );
    }
    return FillStyle.solid(context.resolved.colorAt(context.paletteSlot));
  }

  /// markLine / markPoint / markArea series color: gradients take the first color (ECharts
  /// `convertToColorString`); unconfigured falls back to the palette slot.
  static Color _markColor(SeriesContext context) {
    final raw = context.model.raw;
    final explicit = FillStyle.parse(
          _asMap(raw['itemStyle'])?['color'],
          key: 'pictorialBar.seriesItemStyle.color',
        ) ??
        FillStyle.parse(raw['color'], key: 'pictorialBar.color');
    return explicit?.color ?? context.resolved.colorAt(context.paletteSlot);
  }

  /// `itemStyle.opacity`; missing / illegal returns `null` (the upper layer defaults to 1).
  static double? _opacityOf(Map<String, dynamic>? itemStyle) {
    final value = itemStyle?['opacity'];
    if (value is num && value.isFinite) {
      return value.toDouble().clamp(0.0, 1.0).toDouble();
    }
    return null;
  }

  /// `itemStyle.borderWidth`; missing returns `null` (distinguishing "unconfigured" from "explicit 0").
  static double? _borderWidth(Map<String, dynamic>? itemStyle) {
    final value = itemStyle?['borderWidth'];
    if (value is num && value.isFinite && value >= 0) {
      return value.toDouble();
    }
    return null;
  }

  static String _symbolType(
    Map<String, dynamic>? item,
    Map<String, dynamic> raw,
  ) {
    final itemSymbol = item?['symbol'];
    if (itemSymbol is String && itemSymbol.trim().isNotEmpty) {
      return itemSymbol.trim();
    }
    final seriesSymbol = raw['symbol'];
    if (seriesSymbol is String && seriesSymbol.trim().isNotEmpty) {
      return seriesSymbol.trim();
    }
    return defaultSymbol;
  }

  /// `symbolPosition`: an explicit value wins, default `start` (ECharts view layer `|| 'start'`).
  static String _symbolPosition(
    Map<String, dynamic>? item,
    Map<String, dynamic> raw,
  ) {
    final value = item?['symbolPosition'] ?? raw['symbolPosition'];
    if (value is String) {
      final text = value.trim().toLowerCase();
      if (text == 'start' || text == 'end' || text == 'center') return text;
    }
    return 'start';
  }

  /// Known unimplemented fields beyond per-data-item `symbolRepeat` / `symbolClip`.
  static void _warnUnsupported(SeriesContext context) {
    final raw = context.model.raw;
    if (raw['showBackground'] == true) {
      debugWarn(
        'pictorialBar does not implement showBackground / backgroundStyle; the '
        'background bar was skipped.',
        key: 'pictorialBar.background',
      );
    }
    if (_asMap(raw['itemStyle'])?['borderRadius'] != null) {
      debugWarn(
        'pictorialBar glyphs are symbols, itemStyle.borderRadius does not '
        'apply; the value was ignored.',
        key: 'pictorialBar.borderRadius',
      );
    }
    if (raw['symbolRotate'] != null) {
      debugWarn(
        'pictorialBar does not implement symbolRotate; glyphs are drawn '
        'upright.',
        key: 'pictorialBar.symbolRotate',
      );
    }
    if (raw['symbolMargin'] is List) {
      debugWarn(
        'pictorialBar does not implement array symbolMargin ([start, end]); '
        'the margin was treated as 0.',
        key: 'pictorialBar.symbolMarginArray',
      );
    }
    if (raw['large'] == true) {
      debugWarn(
        'pictorialBar does not implement large mode; items are drawn one by '
        'one.',
        key: 'pictorialBar.large',
      );
    }
    if (raw['barMinWidth'] != null || raw['barMinHeight'] != null) {
      debugWarn(
        'pictorialBar does not implement barMinWidth / barMinHeight; zero / '
        'tiny values may draw no glyph.',
        key: 'pictorialBar.barMin',
      );
    }
    final emphasis = _asMap(raw['emphasis']);
    if (emphasis?['scale'] == true) {
      debugWarn(
        'pictorialBar does not implement emphasis.scale; hover only changes '
        'fill / opacity / border.',
        key: 'pictorialBar.emphasisScale',
      );
    }
  }

  /// A `{value: ...}`-shaped data item Map; scalars return `null`.
  static Map<String, dynamic>? _itemMap(Object? item) {
    if (item is! Map) return null;
    return item is Map<String, dynamic>
        ? item
        : Map<String, dynamic>.from(item);
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }
}

/// The `symbolRepeat` normalization result: `false` / `true` / fixed count / `'fixed'`.
class _RepeatMode {
  const _RepeatMode({required this.enabled, this.fixed = false, this.times});

  factory _RepeatMode.of(Object? value) {
    if (value == true) return const _RepeatMode(enabled: true);
    if (value is num) {
      final times = value.toInt();
      if (times > 0) {
        return _RepeatMode(enabled: true, times: times);
      }
      return const _RepeatMode(enabled: false);
    }
    if (value == 'fixed') {
      return const _RepeatMode(enabled: true, fixed: true);
    }
    return const _RepeatMode(enabled: false);
  }

  /// Whether to draw repeatedly.
  final bool enabled;

  /// `symbolRepeat: 'fixed'`: compute the count from `symbolBoundingData` without clipping by bar length.
  final bool fixed;

  /// Explicit count (numeric form); `null` means automatic.
  final int? times;
}

/// The layout result of repeated glyphs.
class _RepeatPlan {
  const _RepeatPlan({
    required this.repeatTimes,
    required this.unit,
    required this.pathLength,
  });

  /// Repeat count; `0` means handle as a single glyph (ECharts `repeatTimes || 0`).
  final int repeatTimes;

  /// Adjacent glyph center distance (including margins on both sides).
  final double unit;

  /// The whole glyph group's total length along the value axis.
  final double pathLength;

  /// Parses by ECharts `prepareLayoutInfo`'s formula; degenerate geometry returns `null`.
  static _RepeatPlan? resolve({
    required _RepeatMode repeat,
    required double boundingLength,
    required double cutLength,
    required double unitLength,
    required Object? marginSpec,
    required double marginBase,
  }) {
    if (!repeat.enabled) {
      if (unitLength <= 0 || !unitLength.isFinite) return null;
      return _RepeatPlan(
        repeatTimes: 1,
        unit: unitLength,
        pathLength: unitLength,
      );
    }
    if (unitLength <= 0 || !unitLength.isFinite) return null;

    var marginSpecText = marginSpec;
    var hasEndGap = false;
    if (marginSpecText is String) {
      final text = marginSpecText.trim();
      if (text.endsWith('!')) {
        hasEndGap = true;
        marginSpecText = text.substring(0, text.length - 1);
      }
    }
    var margin = BarGrid.parsePercent(marginSpecText, marginBase) ?? 0.0;

    final absBounding = boundingLength.abs();
    var unitWithMargin = math.max(unitLength + margin * 2, 0.0);
    if (unitWithMargin <= 0) return null;
    var endFix = hasEndGap ? 0.0 : margin * 2;

    final explicitTimes = repeat.times;
    var repeatTimes =
        explicitTimes ?? _toIntTimes((absBounding + endFix) / unitWithMargin);

    // Recompute the margin by the actual usable length, so every glyph lands fully inside the bounds.
    final marginDiff = absBounding - repeatTimes * unitLength;
    margin = marginDiff /
        2 /
        (hasEndGap ? math.max(repeatTimes, 1) : math.max(repeatTimes - 1, 1));
    unitWithMargin = unitLength + margin * 2;
    endFix = hasEndGap ? 0.0 : margin * 2;

    // `true` (automatic) recomputes the count by **bar length**; numbers / 'fixed' keep the bounding count.
    if (explicitTimes == null && !repeat.fixed) {
      final absCut = cutLength.abs();
      repeatTimes =
          absCut <= 0 ? 0 : _toIntTimes((absCut + endFix) / unitWithMargin);
    }

    if (repeatTimes > PictorialBarSeriesRenderer.maxRepeatTimes) {
      debugWarn(
        'pictorialBar symbolRepeat resolves to $repeatTimes glyphs for one '
        'data item; capped at '
        '${PictorialBarSeriesRenderer.maxRepeatTimes} to keep a frame bounded.',
        key: 'pictorialBar.repeatCap',
      );
      repeatTimes = PictorialBarSeriesRenderer.maxRepeatTimes;
    }

    final pathLength = repeatTimes * unitWithMargin - endFix;
    if (!pathLength.isFinite || repeatTimes < 0) return null;
    return _RepeatPlan(
      repeatTimes: repeatTimes,
      unit: unitWithMargin,
      pathLength: pathLength,
    );
  }

  /// ECharts `toIntTimes`: round when close to an integer, otherwise round up.
  ///
  /// Non-finite input (an `Infinity` from extreme degenerate sizes) is handled directly as the cap, avoiding
  /// `Infinity.ceil()` throwing and breaking the whole frame.
  static int _toIntTimes(double times) {
    if (!times.isFinite) return PictorialBarSeriesRenderer.maxRepeatTimes;
    final rounded = times.roundToDouble();
    if ((times - rounded).abs() < 1e-4) return rounded.toInt();
    return times.ceil();
  }
}

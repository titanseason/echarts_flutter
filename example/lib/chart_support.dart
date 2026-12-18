import 'dart:ui' show Size;

import 'package:echarts_flutter/echarts_flutter.dart';

/// Decide whether an option can be fully consumed by the current SP6-A1 renderer.
///
/// Returns `null` when it can be handed to [EChartsChart] to draw directly; a non-empty string is the reason it is
/// not supported (used to fall back to a placeholder card in the gallery instead of showing the user a blank canvas).
///
/// **Implementation approach**: no static field allowlist — instead, **actually trial-run** parsing + building once. The reason is that
/// failure points are spread across parsing (unknown series types), the axis model (too many categories), and assembly
/// (multi-axis / multi-grid); a static check would inevitably miss some (LINE-13 fails in the axis model, not in parsing).
/// The trial run uses a throwaway scene at a fixed 360×240 size and takes milliseconds; callers should compute it once when the page loads
/// and cache it, never inside `build`.
String? chartUnsupportedReason(Map<String, dynamic> option,
    {bool english = false}) {
  final ChartScene scene = ChartScene();
  try {
    final ChartModel model = ChartModel.parse(option);
    ChartBuilder(
      model: model,
      theme: ThemeModel.light,
      optionOverrides: option,
      grid: option['grid'],
    ).buildInto(scene, const Size(360, 240));
    return null;
  } on UnsupportedSeriesException catch (error) {
    return english
        ? 'Unsupported series type: ${error.type}'
        : '不支持的 series 类型：${error.type}';
  } on UnsupportedError catch (error) {
    return _firstLine('${error.message}');
  } on ArgumentError catch (error) {
    return _firstLine('${error.message}');
  } finally {
    // The trial-run scene is never painted; discard it after use.
    scene.dispose();
  }
}

/// Only the first line of the exception text is kept: the full message usually carries a long context that won't fit in a card.
String _firstLine(String message) {
  final int index = message.indexOf('\n');
  return index < 0 ? message : message.substring(0, index);
}

/// Option fields the renderer is known to silently ignore that also affect the visuals.
///
/// Unlike [chartUnsupportedReason], this doesn't decide "whether it can be drawn" — it lists "what will be missing when drawn".
/// Auto-onboarded cases must write these gaps into their degradation notes and must not claim equivalence with the official
/// option. An empty list means no known gap was hit, not that every field was verified.
List<String> optionRenderGaps(Map<String, dynamic> option) {
  final List<String> gaps = <String>[];
  void add(String value) {
    if (!gaps.contains(value)) gaps.add(value);
  }

  final List<Map<String, dynamic>> series = _mapList(option['series']);
  final List<Map<String, dynamic>> visualMaps = _mapList(option['visualMap']);

  // ECharts draws one controller per visible visualMap; bar / scatter / heatmap already
  // support drawing each map, each range, and multi-channel stacking. Other series (line / radar /
  // parallel / gauge / funnel / boxplot / candlestick) still only consume the first map — a real
  // "multi-map consumption range" gap; `show:false` only affects controller drawing, not
  // the series' visual channels, so the consumption range is judged against all maps here.
  final List<Map<String, dynamic>> visibleVisualMaps = visualMaps
      .where((Map<String, dynamic> item) => item['show'] != false)
      .toList(growable: false);
  // When all are `show:false`, no controller is drawn at all (the official line-gradient two-grid case
  // is exactly this shape), and the consumption gap mixed with "multi-grid cannot build" carries no information,
  // so it is only disclosed when at least one map is visible.
  if (visibleVisualMaps.isNotEmpty &&
      visualMaps.length > 1 &&
      visualMaps.any(
        (Map<String, dynamic> visualMap) =>
            _visualMapTargetsUnsupportedMultiMap(visualMap, series),
      )) {
    add('visualMap 多 map 消费未实现（非 bar / scatter / heatmap 只消费第一条）');
  }
  // Multiple controllers have no ECharts box layout measurement / auto-avoidance: explicit coordinates each take effect,
  // and controllers without a configured position share the default position and may overlap. Only disclosed when there really are multiple visible continuous controllers
  // with at least one lacking a position (AQI's two both have left/top, so it's unaffected).
  final List<Map<String, dynamic>> visibleContinuousMaps = visibleVisualMaps
      .where((Map<String, dynamic> item) => !isPiecewiseVisualMapOption(item))
      .toList(growable: false);
  if (visibleContinuousMaps.length > 1 &&
      visibleContinuousMaps.any(
        (Map<String, dynamic> item) =>
            item['left'] == null &&
            item['right'] == null &&
            item['top'] == null &&
            item['bottom'] == null,
      )) {
    add('visualMap 多控制器布局未实现精确 box 自动避让（缺省位置可能重叠）');
  }
  // radar / parallel still only consume the first continuous map (single channel); multi-map stacking is not wired up.
  final int radarParallelMaps = visibleVisualMaps.isEmpty
      ? 0
      : visualMaps
          .where((Map<String, dynamic> visualMap) => _visualMapTargetsAnyType(
                visualMap,
                series,
                const <String>{'radar', 'parallel'},
              ))
          .length;
  if (radarParallelMaps > 1) {
    add('radar/parallel 多 visualMap 只消费第一条（其余忽略）');
  }

  // Calendar labels: an explicit nameMap has the highest priority; a string locale other than en / cn / zh*
  // falls back to English (explicit arrays and the host Locale are unaffected) — a perceivable copy degradation.
  for (final Map<String, dynamic> calendar in _mapList(option['calendar'])) {
    for (final String key in <String>['dayLabel', 'monthLabel']) {
      final Object? label = calendar[key];
      if (label is! Map) continue;
      final Object? nameMap = label['nameMap'];
      if (nameMap is String && !_isBuiltinNameMapLocale(nameMap)) {
        add('calendar nameMap 非 en/cn/zh* 回退英文（显式数组 / Locale 不受影响）');
      }
    }
  }

  for (final Map<String, dynamic> visualMap in visualMaps) {
    final Object? inRange = visualMap['inRange'];
    if (inRange is Map) {
      if (inRange['symbolSize'] != null &&
          _visualChannelUnconsumed(
            visualMap,
            series,
            (Map<String, dynamic> item) => _scatterConsumesContinuous(item),
          )) {
        add('visualMap.inRange.symbolSize 未实现（气泡尺寸不随值变化）');
      }
      if (inRange['colorLightness'] != null &&
          _visualChannelUnconsumed(
            visualMap,
            series,
            (Map<String, dynamic> item) => _scatterConsumesContinuous(item),
          )) {
        add('visualMap.inRange.colorLightness 未实现');
      }
    }
    if (!isPiecewiseVisualMapOption(visualMap) || visualMap['show'] == false) {
      continue;
    }
    final Object? pieces = visualMap['pieces'];
    final bool hasPieces = pieces is List && pieces.isNotEmpty;
    // The line / scatter piecewise renderer only consumes explicit pieces; without pieces,
    // splitNumber bucketing is only implemented for heatmap / calendar, disclosed here as-is.
    if (!hasPieces &&
        _visualMapTargetsAnyType(
          visualMap,
          series,
          const <String>{'line', 'scatter'},
        )) {
      add('line/scatter 分段 visualMap.splitNumber 未实现（按系列色）');
    }
    // radar / parallel only consume continuous visualMaps; piecewise (including explicit pieces) still renders in
    // series colors.
    if (_visualMapTargetsAnyType(
      visualMap,
      series,
      const <String>{'radar', 'parallel'},
    )) {
      add('radar/parallel 分段 visualMap 未实现（按系列色）');
    }
    // bar / pie piecewise colors are not implemented yet (see VisualMapCapabilities); continuous colors are implemented.
    if (_visualMapTargetsAnyType(
      visualMap,
      series,
      const <String>{'bar', 'pie'},
    )) {
      add('bar/pie 分段 visualMap 未实现（按系列色）');
    }
    // The piecewise legend is drawn (including splitNumber bucketing), but click-to-filter, categories, and
    // custom text are still not consumed.
    if (visualMap['selectedMode'] != false) {
      add('分段 visualMap 点击筛选未实现（图例仅展示，点击不改变图表）');
    }
    if (visualMap['categories'] is List) {
      add('visualMap.categories 未实现（分段图例按数值分段）');
    }
    if (visualMap['text'] is List && (visualMap['text'] as List).isNotEmpty) {
      add('分段 visualMap.text 未实现（图例不绘制自定义文本）');
    }
  }

  // dataZoom's x / y initial windows and interactive zoom both support start/end and
  // startValue/endValue (axis 0). A y category axis filters
  // yAxis.data and bound series under the default / weakFilter; only filterMode:'none' / 'empty' need "only change
  // the axis window, do not drop data", and the current category-axis model has no window offset, so it must be disclosed as-is.
  // Interactive zoom doesn't affect the first-frame comparison, so it is not written into the rendering gaps.
  final List<Map<String, dynamic>> yCategoryWindows =
      _mapList(option['dataZoom'])
          .where((Map<String, dynamic> zoom) =>
              _targetsYAxis0(zoom) &&
              (zoom['start'] != null ||
                  zoom['end'] != null ||
                  zoom['startValue'] != null ||
                  zoom['endValue'] != null))
          .toList(growable: false);
  if (yCategoryWindows.isNotEmpty && _axisType(option['yAxis']) == 'category') {
    final bool noneMode = yCategoryWindows.any((Map<String, dynamic> zoom) {
      final Object? mode = zoom['filterMode'];
      return mode == 'none' || mode == 'empty';
    });
    if (noneMode) {
      add("dataZoom y 轴类目窗口 filterMode:'none'/'empty' 未实现（保持原样）");
    }
  }
  // A horizontal slider only maps to x axis 0; a slider with a y target cannot draw / drag y.
  final List<Map<String, dynamic>> ySliders =
      _mapList(option['dataZoom']).where((Map<String, dynamic> zoom) {
    final Object? type = zoom['type'];
    return (type == null || type == 'slider') &&
        zoom['show'] != false &&
        _targetsYAxis0(zoom);
  }).toList(growable: false);
  if (ySliders.any((Map<String, dynamic> zoom) => !_targetsXAxis0(zoom))) {
    add('dataZoom y 轴 slider 未实现（只绘制 x 轴水平轨道）');
  } else if (ySliders.isNotEmpty) {
    add('dataZoom slider 的 y 轴目标未实现（拖动只更新 x 轴）');
  }

  // Continuous controllers only have a vertical bar; the continuous controller of calendar heatmaps still skips it (the piecewise
  // horizontal legend is implemented and no longer reports a gap). The color mapping itself is unaffected.
  final bool calendarControllerGap = option['calendar'] != null &&
      visualMaps.any((Map<String, dynamic> item) =>
          item['show'] != false && !isPiecewiseVisualMapOption(item));
  if (calendarControllerGap) {
    add('calendar 连续型 visualMap 控制器未绘制（颜色映射生效）');
  }

  final List<Map<String, dynamic>> axes = <Map<String, dynamic>>[
    ..._mapList(option['xAxis']),
    ..._mapList(option['yAxis']),
    ..._mapList(option['radiusAxis']),
  ];
  if (axes.any((Map<String, dynamic> axis) =>
      axis['breaks'] != null || axis['breakArea'] != null)) {
    add('axis.breaks / breakArea 未实现（轴连续）');
  }
  for (final Map<String, dynamic> axis in axes) {
    final Object? minorTick = axis['minorTick'];
    if (minorTick is Map && minorTick['show'] != false) {
      add('axis.minorTick 未实现');
    }
    final Object? minorSplitLine = axis['minorSplitLine'];
    if (minorSplitLine is Map && minorSplitLine['show'] != false) {
      add('axis.minorSplitLine 未实现');
    }
    final Object? axisTick = axis['axisTick'];
    if (axisTick is Map) {
      if (axisTick['alignWithLabel'] == true) {
        add('axisTick.alignWithLabel 未实现（刻度在边界）');
      }
      // ECharts' axisTick.interval only takes effect on category axes; in this implementation ticks and
      // axisLabel share the same thinning index, so an explicit axisTick.interval is ignored.
      if (axisTick['show'] != false &&
          axisTick['interval'] != null &&
          _isCategoryAxisOption(axis)) {
        add('axisTick.interval 未实现（显式 interval 被忽略，刻度跟随 axisLabel.interval）');
      }
    }
    final Object? axisLabel = axis['axisLabel'];
    if (axisLabel is Map &&
        axisLabel['rich'] is Map &&
        (axisLabel['rich'] as Map).isNotEmpty) {
      add('axisLabel.rich 未实现（富文本/图标按纯文本）');
    }
    if (axisLabel is Map) {
      // Function formatters are already stripped from JSON cases; when passing a Dart option directly,
      // the renderer only consumes `{value}` string templates, and function formatters fall through to the raw value.
      if (axisLabel['formatter'] is Function) {
        add('axisLabel.formatter 函数形式未实现（按数值直出）');
      }
      _addRichGaps(axisLabel, add);
    }
    final Object? splitLine = axis['splitLine'];
    if (splitLine is Map) {
      if (splitLine['show'] != false &&
          splitLine['interval'] != null &&
          _isCategoryAxisOption(axis)) {
        add('splitLine.interval 未实现（显式 interval 被忽略，网格线跟随 axisLabel.interval）');
      }
      if (splitLine['lineStyle'] is Map &&
          (splitLine['lineStyle'] as Map)['type'] == 'dashed') {
        add('虚线 splitLine 未实现（按实线）');
      }
    }
    // Log-axis ticks are derived automatically from splitNumber; ECharts' minInterval /
    // maxInterval only apply to value / time, and this implementation only wires up LinearScale,
    // ignoring log / time. value is implemented; the other two stay disclosed.
    if ((axis['type'] == 'log' || axis['type'] == 'time') &&
        (axis['minInterval'] != null || axis['maxInterval'] != null)) {
      add('${axis['type']} 轴 minInterval/maxInterval 未实现（按 splitNumber 自动刻度）');
    }
  }

  // Multiple radars / shape:'circle' / splitNumber / array-form splitLine colors are all
  // drawn per radar component; what remains is data-item-level legend interaction and explicit ticks.
  final List<Map<String, dynamic>> radars = _mapList(option['radar']);
  final Map<String, dynamic>? radarLegend = _visibleLegend(option);
  if (radarLegend != null &&
      _legendTargetsRadarDataItems(radarLegend, series)) {
    // A radar legend item is a data item name: clicking it hides the corresponding polygon in ECharts, but this implementation only
    // toggles the legend's greyed-out state.
    add('radar 数据项图例点击隐藏未实现（点击只改灰显）');
    if (radarLegend['selectedMode'] == 'single') {
      add("legend.selectedMode:'single' 数据项级单选只灰显（不隐藏其它数据项）");
    }
  }
  for (final Map<String, dynamic> radar in radars) {
    for (final String key in <String>['axisLabel', 'axisTick']) {
      final Object? axisConfig = radar[key];
      // ECharts' radar.axisLabel / axisTick are off by default; with an explicit show:true,
      // tick values / minor ticks need drawing, and this implementation draws neither.
      if (axisConfig is Map && axisConfig['show'] == true) {
        add('radar.$key 显式开启未实现（缺省关闭，开启也不绘制）');
      }
    }
  }

  for (final Map<String, dynamic> item in series) {
    final String? type = item['type'] is String ? item['type'] as String : null;
    final Object? symbolRotate = item['symbolRotate'];
    if (symbolRotate is num && symbolRotate != 0) {
      add('symbolRotate 未实现（symbol 方向固定）');
    }
    final Object? itemStyle = item['itemStyle'];
    if (itemStyle is Map && itemStyle['color'] is Map) {
      final Object? color = itemStyle['color'];
      if (_consumesLinearFillGradient(type)) {
        if (!_isLinearGradient(color)) {
          final Map<dynamic, dynamic> colorMap = color as Map<dynamic, dynamic>;
          final Object? gradientType = colorMap['type'];
          if (gradientType == 'radial' ||
              gradientType == 'conic' ||
              colorMap['image'] != null) {
            add('itemStyle.color 仅支持线性渐变（radial/conic/pattern 回退首色）');
          } else {
            add('itemStyle.color 渐变未实现（回退纯色）');
          }
        }
      } else {
        add('itemStyle.color 渐变未实现（回退纯色）');
      }
    }
    final Object? emphasis = item['emphasis'];
    if (emphasis is Map && emphasis['itemStyle'] is Map) {
      final Map<dynamic, dynamic> emphasisStyle =
          emphasis['itemStyle'] as Map<dynamic, dynamic>;
      if (<String>[
        'shadowColor',
        'shadowBlur',
        'shadowOffsetX',
        'shadowOffsetY',
      ].any((String key) => emphasisStyle[key] != null)) {
        add('emphasis.itemStyle.shadow* 未实现');
      }
    }
    final Object? label = item['label'];
    if (label is Map) {
      _addRichGaps(label, add);
    }
    if (type == 'bar' && _dataHasUnsupportedBarItemStyle(item['data'])) {
      add('数据项级 itemStyle 仅支持 color / borderRadius');
    }
    if (type == 'pie') {
      if (item['endAngle'] != null) {
        add('pie endAngle 未实现（startAngle 生效，半圆按整圆绘制）');
      }
      if (item['padAngle'] != null) {
        add('pie padAngle 未实现（扇区无间隙）');
      }
      if (itemStyle is Map && itemStyle['borderRadius'] != null) {
        add('pie 扇区圆角未实现');
      }
      if (_dataHasKey(item['data'], 'label')) {
        add('pie 数据项级 label/rich 未实现');
      }
      final Object? labelLine = item['labelLine'];
      if (labelLine is Map && labelLine['maxSurfaceAngle'] != null) {
        add('pie labelLine.maxSurfaceAngle 未实现（显式忽略，引导线保持直线两段）');
      }
    }
    if (type == 'gauge') {
      // splitNumber / pointer geometry / pointer.itemStyle.color|border|shadow /
      // anchor / progress geometry with roundCap / axisLine.roundCap /
      // detail/title rich / axisLabel.rotate / tick color:'auto' are wired up;
      // no longer reported as gaps; what remains is image:// icons, non-linear progress gradients, axisLine
      // gradient objects, and valueAnimation.
      final Object? pointer = item['pointer'];
      if (pointer is Map) {
        final Object? icon = pointer['icon'];
        if (icon is String && icon.startsWith('image://')) {
          add('gauge pointer.icon:image:// 未实现（回退缺省指针几何）');
        }
      }
      final Object? anchor = item['anchor'];
      if (anchor is Map) {
        final Object? icon = anchor['icon'];
        if (icon is String && icon.startsWith('image://')) {
          add('gauge anchor.icon:image:// 未实现（锚点跳过）');
        }
      }
      final Object? progress = item['progress'];
      if (progress is Map) {
        final Object? progressStyle = progress['itemStyle'];
        final Object? progressColor =
            progressStyle is Map ? progressStyle['color'] : null;
        if (_isNonLinearPaint(progressColor)) {
          add('gauge progress 渐变仅支持线性（radial/conic/image 回退首色）');
        }
      }
      final Object? axisLine = item['axisLine'];
      if (axisLine is Map) {
        final Object? lineStyle = axisLine['lineStyle'];
        final Object? axisColor = lineStyle is Map ? lineStyle['color'] : null;
        // The array form [[fraction, color], ...] is implemented; gradient objects have no color-band semantics,
        // so they currently fall back to the theme axis-line color.
        if (axisColor is Map) {
          add('gauge axisLine 渐变对象未实现（用主题色）');
        }
      }
      final Object? detail = item['detail'];
      if (detail is Map && detail['valueAnimation'] == true) {
        add('gauge detail.valueAnimation 未实现（数值直出）');
      }
      final Object? title = item['title'];
      if (title is Map) {
        if (title['valueAnimation'] == true) {
          add('gauge title.valueAnimation 未实现（标题直出）');
        }
        // `title.rich` already consumes `{style|text}` markers inside data item names; a standalone
        // formatter template (such as `{name}`) is still not wired up.
        if (title['formatter'] != null) {
          add('gauge title.formatter 未实现（按数据项名称）');
        }
      }
    }
    if (type == 'radar') {
      if (_dataHasKey(item['data'], 'label')) {
        add('radar 数据项级 label 未实现');
      }
    }
    if (type == 'scatter' && item['colorBy'] == 'data') {
      add('scatter colorBy:data 未实现（按系列色）');
    }
    if (type == 'funnel' && label is Map && label['position'] == 'left') {
      add('funnel label.position:left 未实现（按右侧）');
    }
  }

  // Continuous visualMap color channels are disclosed as-is per `VisualMapCapabilities`:
  // - bar (cartesian / polar), heatmap, scatter (cartesian / matrix), radar,
  //   parallel, gauge, funnel, boxplot, candlestick, line have consumed colors;
  // - line gradients along the x / y axis dimensions; non-coordinate dimensions (dataset extra columns) color symbols item by item
  //   while lines / areas fall back to series colors; polar lines are explicitly skipped;
  // - pie / chord and other unregistered types stay disclosed;
  // - calendar / polar scatter still use series colors.
  // Filter by seriesIndex/seriesId so a visualMap that only targets a heatmap is not
  // falsely reported against other series.
  final List<Map<String, dynamic>> continuousVisualMaps = visualMaps
      .where((Map<String, dynamic> item) => !isPiecewiseVisualMapOption(item))
      .toList();
  for (var index = 0; index < series.length; index += 1) {
    final Map<String, dynamic> item = series[index];
    final Object? type = item['type'];
    if (type is! String) continue;
    final bool unconsumed = switch (type) {
      'pie' => true,
      'scatter' => !_scatterConsumesContinuous(item),
      'line' => item['coordinateSystem'] == 'polar',
      _ => !VisualMapCapabilities.of(type).continuousColor,
    };
    if (!unconsumed) continue;
    if (continuousVisualMaps.any(
      (Map<String, dynamic> visualMap) =>
          _visualMapTargetsSeries(visualMap, item, index),
    )) {
      add('series 连续 visualMap 颜色映射未实现（按调色板着色）');
      break;
    }
  }

  return gaps;
}

/// Whether a calendar `nameMap` string is a built-in usable locale.
///
/// Consistent with `CalendarModel` parsing: `cn` / `zh*` use the Chinese language pack, `en*` use English;
/// only other locales fall back to English and cause a perceivable degradation.
bool _isBuiltinNameMapLocale(String value) {
  final String locale = value.trim().toLowerCase();
  return locale == 'cn' ||
      locale.startsWith('zh') ||
      locale == 'en' ||
      locale.startsWith('en');
}

/// Series that have consumed `itemStyle.color` linear gradients (same rule at the data-item level).
bool _consumesLinearFillGradient(String? type) =>
    type == 'bar' || type == 'pictorialBar';

/// Whether an ECharts color object is an implemented linear gradient (`type` defaults to linear).
///
/// Only objects with usable `colorStops` count as consumed; a linear object with empty `colorStops`
/// also falls back to a solid color in the renderer, so the gap must stay disclosed.
bool _isLinearGradient(Object? color) {
  if (color is! Map) return false;
  if (color['image'] != null) return false;
  final Object? type = color['type'];
  if (type != null && type != 'linear') return false;
  final Object? stops = color['colorStops'];
  return stops is List &&
      stops.any((Object? item) => item is Map && item['color'] != null);
}

/// The parts of a color object this implementation cannot draw: radial / conic / image patterns.
///
/// Linear objects (including degenerate forms missing `colorStops`) fall back to the first color /
/// solid color via [FillStyle], judged separately at each call site; this only covers "the type itself is unsupported".
bool _isNonLinearPaint(Object? color) {
  if (color is! Map) return false;
  if (color['image'] != null) return true;
  final Object? type = color['type'];
  return type != null && type != 'linear';
}

/// Whether an axis is a category axis (ECharts `type || (data ? 'category' : 'value')`).
bool _isCategoryAxisOption(Map<String, dynamic> axis) {
  final Object? type = axis['type'];
  if (type is String) return type == 'category';
  return axis['data'] is List;
}

/// Whether a visualMap item is piecewise (equivalent to ECharts' `typeDefaulter`).
///
/// The `Component.registerSubTypeDefaulter('visualMap', ...)` rule:
/// non-empty `categories` → piecewise; `pieces` with elements or `splitNumber > 0` →
/// piecewise; `calculable: true` forces continuous; an explicit `type` wins.
/// The official `line-sections` omits `type` and expresses piecewise with `pieces` directly; only checking
/// `type == 'piecewise'` would misjudge it as continuous and report a false gap.
bool isPiecewiseVisualMapOption(Map<String, dynamic> map) {
  final Object? type = map['type'];
  if (type == 'piecewise') return true;
  if (type != null) return false;
  if (map['calculable'] == true) return false;
  if (map['categories'] is List) return true;
  final Object? pieces = map['pieces'];
  if (pieces is List) return pieces.isNotEmpty;
  final Object? splitNumber = map['splitNumber'];
  return splitNumber is num && splitNumber > 0;
}

/// Cartesian / matrix scatter has consumed the continuous visualMap color and symbolSize channels.
///
/// The allowlist matches the actual branches in `scatter_series.dart`: `cartesian2d` (default) and
/// `matrix`. `polar` / `calendar` only have piecewise coloring (calendar) or are explicitly unimplemented
/// (polar); `geo` / `singleAxis` have no visualMap consumers and cannot count as consumed.
bool _scatterConsumesContinuous(Map<String, dynamic> series) {
  if (series['type'] != 'scatter') return false;
  final Object? system = series['coordinateSystem'];
  return system == null || system == 'cartesian2d' || system == 'matrix';
}

/// Whether a visualMap hits any series in [types].
bool _visualMapTargetsAnyType(
  Map<String, dynamic> visualMap,
  List<Map<String, dynamic>> series,
  Set<String> types,
) {
  for (var index = 0; index < series.length; index++) {
    final Object? type = series[index]['type'];
    if (type is! String || !types.contains(type)) continue;
    if (_visualMapTargetsSeries(visualMap, series[index], index)) return true;
  }
  return false;
}

/// Series types wired for drawing each visualMap / each range.
///
/// Consistent with `VisualMapCapabilities`' multi-map consumption range: bar / scatter / heatmap
/// renderers apply each map (color / opacity / symbolSize / colorLightness); other
/// types still only consume the first one.
const Set<String> _multiVisualMapSeriesTypes = <String>{
  'bar',
  'scatter',
  'heatmap',
};

/// Whether this visualMap hits a "multi-map not wired up" series.
bool _visualMapTargetsUnsupportedMultiMap(
  Map<String, dynamic> visualMap,
  List<Map<String, dynamic>> series,
) {
  for (var index = 0; index < series.length; index++) {
    if (!_visualMapTargetsSeries(visualMap, series[index], index)) continue;
    final Object? type = series[index]['type'];
    if (type is! String || !_multiVisualMapSeriesTypes.contains(type)) {
      return true;
    }
  }
  return false;
}

/// The first visible legend config; returns `null` when unconfigured or `show:false`.
///
/// ECharts allows legend as a single object or an array; this implementation only draws the first visible item, and gaps are
/// judged by the same rule.
Map<String, dynamic>? _visibleLegend(Map<String, dynamic> option) {
  for (final Map<String, dynamic> legend in _mapList(option['legend'])) {
    if (legend['show'] == false) continue;
    return legend;
  }
  return null;
}

/// Whether a legend item comes from a radar data item name (rather than a series name).
///
/// With an explicit `legend.data`, only entries matching radar data item names are considered; by default ECharts
/// generates a legend item for each named radar data item.
bool _legendTargetsRadarDataItems(
  Map<String, dynamic> legend,
  List<Map<String, dynamic>> series,
) {
  final Set<String> names = <String>{};
  for (final Map<String, dynamic> item in series) {
    if (item['type'] != 'radar') continue;
    final Object? data = item['data'];
    if (data is! List) continue;
    for (final Object? row in data) {
      if (row is! Map) continue;
      final Object? name = row['name'];
      if (name is String && name.isNotEmpty) names.add(name);
    }
  }
  if (names.isEmpty) return false;
  final Object? legendData = legend['data'];
  if (legendData is List) {
    return legendData.any(
      (Object? value) => value is String && names.contains(value),
    );
  }
  return true;
}

/// Whether a visual channel still has an "unconsumed" target series.
///
/// When a visualMap omits seriesIndex/seriesId it applies to all series: as long as one target series
/// doesn't consume the channel, the gap stays disclosed. [consumed] judges whether a single series is implemented.
/// The gap is kept when series is empty (the config exists but no series consumes it).
bool _visualChannelUnconsumed(
  Map<String, dynamic> visualMap,
  List<Map<String, dynamic>> series,
  bool Function(Map<String, dynamic> series) consumed,
) {
  if (series.isEmpty) return true;
  for (var index = 0; index < series.length; index++) {
    final item = series[index];
    if (!_visualMapTargetsSeries(visualMap, item, index)) continue;
    if (!consumed(item)) return true;
  }
  return false;
}

void _addRichGaps(Map<dynamic, dynamic> label, void Function(String) add) {
  for (final String key in <String>[
    'borderColor',
    'borderWidth',
    'shadowColor',
    'shadowBlur',
    'shadowOffsetX',
    'shadowOffsetY',
    'textBorderColor',
    'textBorderWidth',
  ]) {
    if (label[key] != null) add('label.$key 未实现');
  }
  final Object? rich = label['rich'];
  if (rich is! Map) return;
  for (final Object? style in rich.values) {
    if (style is! Map) continue;
    if (style['width'] != null || style['height'] != null) {
      add('rich width/height 固定段盒未实现');
    }
    if (style['verticalAlign'] != null) {
      add('rich verticalAlign 未实现');
    }
    if (style['align'] == 'justify') {
      add("rich align:'justify' 未实现");
    }
    if (style['borderColor'] != null || style['borderWidth'] != null) {
      add('rich 段边框未实现');
    }
    if (style['shadowColor'] != null ||
        style['shadowBlur'] != null ||
        style['shadowOffsetX'] != null ||
        style['shadowOffsetY'] != null) {
      add('rich 阴影未实现');
    }
    if (style['backgroundColor'] is Map) {
      add('rich 背景图片/对象未实现');
    }
  }
}

/// Whether a visualMap applies to this series.
///
/// Without `seriesIndex` / `seriesId` it applies to all series; when both exist, ECharts
/// prefers looking up by `seriesIndex` (VisualMapModel.getTargetSeriesIndices).
bool _visualMapTargetsSeries(
  Map<String, dynamic> visualMap,
  Map<String, dynamic> series,
  int index,
) {
  final Object? rawIndex = visualMap['seriesIndex'];
  if (rawIndex != null) {
    if (rawIndex == 'all') return true;
    final List<Object?> indices =
        rawIndex is List ? rawIndex : <Object?>[rawIndex];
    return indices.any((Object? value) {
      final num? parsed = value is num
          ? value
          : value is String
              ? num.tryParse(value.trim())
              : null;
      return parsed != null && parsed.toInt() == index;
    });
  }
  final Object? rawId = visualMap['seriesId'];
  if (rawId != null) {
    final List<Object?> ids = rawId is List ? rawId : <Object?>[rawId];
    final Object? seriesId = series['id'];
    return seriesId != null &&
        ids.any((Object? value) => value != null && '$value' == '$seriesId');
  }
  return true;
}

bool _dataHasKey(Object? data, String key) {
  if (data is! List) return false;
  for (final Object? item in data) {
    if (item is Map && item[key] != null) return true;
  }
  return false;
}

/// Bar data-item-level itemStyle only implements `color` / `borderRadius`.
bool _dataHasUnsupportedBarItemStyle(Object? data) {
  if (data is! List) return false;
  const Set<String> supported = <String>{'color', 'borderRadius'};
  for (final Object? item in data) {
    if (item is! Map) continue;
    final Object? style = item['itemStyle'];
    if (style is! Map) continue;
    if (style.keys.any((Object? key) => !supported.contains(key))) {
      return true;
    }
  }
  return false;
}

/// Whether dataZoom targets y axis 0 (explicit yAxisIndex or orient vertical).
bool _targetsYAxis0(Map<String, dynamic> zoom) {
  if (_targetsAxis0(zoom, 'yAxisIndex')) return true;
  return zoom['yAxisIndex'] == null &&
      zoom['xAxisIndex'] == null &&
      zoom['orient'] == 'vertical';
}

/// Whether dataZoom's `xAxisIndex` explicitly includes x axis 0.
bool _targetsXAxis0(Map<String, dynamic> zoom) =>
    _targetsAxis0(zoom, 'xAxisIndex');

bool _targetsAxis0(Map<String, dynamic> zoom, String key) {
  final Object? raw = zoom[key];
  if (raw == null) return false;
  final List<Object?> values = raw is List ? raw : <Object?>[raw];
  for (final Object? value in values) {
    if (value is num && value == 0) return true;
    if (value is String && value.trim() == '0') return true;
  }
  return false;
}

/// The type of axis 0; defaults to `value` (the ECharts axis type default).
String _axisType(Object? rawAxis) {
  final List<Map<String, dynamic>> axes = _mapList(rawAxis);
  if (axes.isEmpty) return 'value';
  final Object? type = axes.first['type'];
  return type is String && type.isNotEmpty ? type : 'value';
}

List<Map<String, dynamic>> _mapList(Object? value) {
  if (value is Map) {
    return <Map<String, dynamic>>[Map<String, dynamic>.from(value)];
  }
  if (value is List) {
    return value
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .toList(growable: false);
  }
  return const <Map<String, dynamic>>[];
}

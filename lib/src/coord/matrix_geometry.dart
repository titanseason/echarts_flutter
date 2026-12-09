import 'dart:ui' show Offset, Paint, PaintingStyle, Path;

import 'package:flutter/painting.dart' show FontWeight;

import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show ThemeModel, parseColor;
import 'matrix_coord.dart';

/// `MatrixCoord` + `ThemeModel` → the element tree of matrix headers / grid lines.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/matrix/MatrixView.ts#render` (outer frame / background / dividers)
/// - `src/component/matrix/MatrixView.ts#renderDimensionCells` (header cell
///   background + labels + tooltip)
/// - `src/component/matrix/MatrixView.ts#createBodyAndCornerCells` (data-cell grid)
///
/// **Invariants**
/// - Paint order is fixed: data-cell grid → x / y header cells → data dividers → outer frame;
///   consistent with ECharts' z2 (body 25 < dimension 50 < divider 98 < border 99).
/// - Header cells default to `itemStyle.color: 'none'` (no fill), `borderWidth: 1`,
///   with `borderColor` from the theme's `splitLineColor`; `matrix.backgroundStyle` controls the outer frame's
///   fill / stroke, defaulting `borderColor` to the theme's `axisLineColor`.
/// - x / y leaf headers stretch by `MatrixCoord`'s span to the data area's edges; non-leaves only occupy
///   their own layer. Labels are centered in their own cells.
/// - Only `label.show / color / fontSize / formatter` (string templates) and
///   `itemStyle.color / borderColor / borderWidth` are consumed; `rich` / rotation / shadows are outside
///   the subset (already logged at parse time).
/// - The returned group has not had `update()` called; the caller refreshes it uniformly.
class MatrixGeometryBuilder {
  /// Creates the builder.
  const MatrixGeometryBuilder({
    required this.coord,
    required this.theme,
    required this.measurer,
  });

  /// The laid-out matrix coordinate.
  final MatrixCoord coord;

  /// Source of colors / text styles.
  final ThemeModel theme;

  /// Text measurement entry point.
  final TextMeasurer measurer;

  /// Builds the elements of the whole matrix component.
  GroupElement build() {
    final group = GroupElement();
    _addBodyGrid(group);
    _addDimensionCells(group, coord.x);
    _addDimensionCells(group, coord.y);
    _addDividerLines(group);
    _addOuterBorder(group);
    return group;
  }

  /// Data-area grid: one stroked rectangle per leaf cell (no fill).
  ///
  /// ECharts' body defaults to an `itemStyle` of `color: 'none'` + a 1px light border;
  /// heatmap / scatter elements above cover these cells. Empty data cells keep their borders, so the hollow triangular regions of the related matrix
  /// examples display correctly.
  void _addBodyGrid(GroupElement group) {
    final body = _styleOf(coord.model.raw['body']);
    final color = parseColor(body.borderColor) ?? theme.splitLineColor;
    final width = _widthOr(body.borderWidth, 1);
    final fill = _fillOf(body.color);
    for (var row = 0; row < coord.rowCount; row++) {
      for (var column = 0; column < coord.columnCount; column++) {
        final rect = coord.cellRectAt(column, row);
        if (rect == null) continue;
        if (fill == null && width <= 0) continue;
        group.add(PathElement(
          path: Path()..addRect(rect),
          fill: fill,
          stroke: Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = width,
          strokeWidth: width,
        ));
      }
    }
  }

  /// All cells of one dimension: background fill + border + centered label.
  void _addDimensionCells(GroupElement group, MatrixDimensionModel dim) {
    if (!dim.show) return;
    final style = _styleOf(dim.raw);
    final fill = _fillOf(style.color);
    final borderColor = parseColor(style.borderColor) ?? theme.splitLineColor;
    final borderWidth = _widthOr(style.borderWidth, 1);
    final label = dim.label;
    final showLabel = label?['show'] != false;
    final labelStyle = theme.textStyle.copyWith(
      color: parseColor(label?['color']) ?? theme.textStyle.color,
      fontSize: _asDouble(label?['fontSize']) ?? theme.textStyle.fontSize,
    );
    for (final cell in dim.cells) {
      final cellLabel = _asMap(cell.raw['label']);
      final cellLabelStyle = cellLabel == null
          ? labelStyle
          : labelStyle.copyWith(
              color: parseColor(cellLabel['color']) ?? labelStyle.color,
              fontSize: _asDouble(cellLabel['fontSize']) ?? labelStyle.fontSize,
              fontWeight:
                  _fontWeight(cellLabel['fontWeight']) ?? labelStyle.fontWeight,
            );
      final rect =
          dim.dim == 'x' ? coord.xHeaderRect(cell) : coord.yHeaderRect(cell);
      if (rect == null) continue;
      if (fill != null || borderWidth > 0) {
        group.add(PathElement(
          path: Path()..addRect(rect),
          fill: fill,
          stroke: borderWidth > 0
              ? (Paint()
                ..color = borderColor
                ..style = PaintingStyle.stroke
                ..strokeWidth = borderWidth)
              : null,
          strokeWidth: borderWidth,
        ));
      }
      if (!showLabel) continue;
      final text = _labelText(dim, cell);
      if (text.isEmpty) continue;
      // x-header columns are usually only 20px wide (16 MBTI types), so labels must wrap by cell width,
      // or 4 letters would squeeze horizontally onto neighboring columns.
      final spec = TextSpec(
        text: text,
        style: cellLabelStyle,
        maxWidth: dim.dim == 'x' ? rect.width : null,
      );
      final size = measurer.measure(spec);
      group.add(TextElement(
        id: 'matrixLabel',
        measurer: measurer,
        spec: spec,
        offset: Offset(
          rect.center.dx - size.width / 2,
          rect.center.dy - size.height / 2,
        ),
      ));
    }
  }

  /// Divider lines on the data area's top / left boundaries, separating headers from the data area.
  void _addDividerLines(GroupElement group) {
    final body = coord.bodyRect;
    if (coord.xHeaderLevels > 0) {
      _addDivider(
        group,
        coord.x.raw['dividerLineStyle'],
        Path()
          ..moveTo(coord.rect.left, body.top)
          ..lineTo(coord.rect.right, body.top),
      );
    }
    if (coord.yHeaderLevels > 0) {
      _addDivider(
        group,
        coord.y.raw['dividerLineStyle'],
        Path()
          ..moveTo(body.left, coord.rect.top)
          ..lineTo(body.left, coord.rect.bottom),
      );
    }
  }

  /// A divider line between headers and the data area (`matrix.x/y.dividerLineStyle`).
  ///
  /// `dividerLineStyle` is a **lineStyle** (ECharts `LineStyleOption`); its width field is
  /// `width`, not `itemStyle`'s `borderWidth`; an explicit `borderWidth` is also accepted,
  /// so lines are not silently dropped when callers write widths in cell style.
  void _addDivider(GroupElement group, Object? raw, Path path) {
    final divider = _styleOf(raw);
    final color = parseColor(divider.color) ?? theme.axisLineColor;
    final map = _asMap(raw);
    final width = _widthOr(map?['width'] ?? divider.borderWidth, 1);
    if (width <= 0) return;
    group.add(PathElement(
      path: path,
      stroke: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
      strokeWidth: width,
    ));
  }

  /// Outer frame (`backgroundStyle`); by default stroked only, not filled.
  void _addOuterBorder(GroupElement group) {
    final style = _styleOf(coord.model.raw['backgroundStyle']);
    final fill = _fillOf(style.color);
    final borderColor = parseColor(style.borderColor) ?? theme.axisLineColor;
    final width = _widthOr(style.borderWidth, 1);
    if (fill == null && width <= 0) return;
    group.add(PathElement(
      path: Path()..addRect(coord.rect),
      fill: fill,
      stroke: Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
      strokeWidth: width,
    ));
  }

  /// Header labels: the `label.formatter` string template takes priority; otherwise the raw value is shown.
  ///
  /// Only `{value}` / `{name}` / `{c}` are replaced (all pointing at the cell text); ECharts'
  /// callback formatter and `{coord}` are outside the subset (already logged for callbacks at parse time).
  static String _labelText(MatrixDimensionModel dim, MatrixDimCell cell) {
    final value = cell.value ?? '';
    final template = dim.formatter;
    if (template == null) return value;
    return template
        .replaceAll('{value}', value)
        .replaceAll('{name}', value)
        .replaceAll('{c}', value);
  }

  /// Cell style: a shallow merge of `label` / `itemStyle` / the top-level `dividerLineStyle`.
  ///
  /// The returned record unifies `itemStyle` with `borderColor` / `borderWidth` written directly at the root
  /// into one set of fields, so callers do not have to distinguish the source.
  ({Object? color, Object? borderColor, Object? borderWidth}) _styleOf(
    Object? raw,
  ) {
    final map = _asMap(raw) ?? const <String, dynamic>{};
    final itemStyle = _asMap(map['itemStyle']) ?? const <String, dynamic>{};
    final color = map['color'] ?? itemStyle['color'];
    final borderColor = map['borderColor'] ?? itemStyle['borderColor'];
    final borderWidth = map['borderWidth'] ?? itemStyle['borderWidth'];
    return (color: color, borderColor: borderColor, borderWidth: borderWidth);
  }

  /// Fill branch: `'none'` / unconfigured / illegal colors → no fill.
  static Paint? _fillOf(Object? value) {
    if (value == 'none') return null;
    final color = parseColor(value);
    if (color == null || color.alpha == 0) return null;
    return Paint()
      ..color = color
      ..style = PaintingStyle.fill;
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static FontWeight? _fontWeight(Object? value) {
    if (value is num) {
      final index = ((value.toDouble() / 100).round() - 1).clamp(0, 8);
      return FontWeight.values[index];
    }
    if (value is! String) return null;
    switch (value) {
      case 'normal':
        return FontWeight.normal;
      case 'bold':
        return FontWeight.bold;
      case 'bolder':
        return FontWeight.w700;
      case 'lighter':
        return FontWeight.w300;
    }
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  /// Line width: use [fallback] when unconfigured; an explicit `0` means no stroke, negative / non-finite values count as 0.
  static double _widthOr(Object? value, double fallback) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite) return fallback;
    return number < 0 ? 0 : number;
  }
}

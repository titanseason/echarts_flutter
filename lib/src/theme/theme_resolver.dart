import 'dart:ui' show Color, FontWeight;

import 'package:flutter/painting.dart' show TextStyle;

import 'theme_model.dart';

/// Read-only theme after priority merging, for direct use by [ChartScene] and each series.
///
/// All fields are `final` and can be shared across objects, just like [ThemeModel].
class ResolvedTheme {
  const ResolvedTheme({
    required this.backgroundColor,
    required this.colorPalette,
    required this.textStyle,
    required this.axisLineColor,
    required this.axisLabelColor,
    required this.axisTickMinorColor,
    required this.splitLineColor,
    required this.tooltipBackground,
    required this.tooltipTextColor,
    required this.tooltipBorderColor,
  });

  final Color backgroundColor;

  /// Series color palette, with at least one entry (any parse failure falls back to [ThemeModel.light]).
  final List<Color> colorPalette;

  /// Default gradient colors for continuous visualMap (ECharts `gradientColor`).
  List<Color> get gradientColor => visualMapGradientColor(colorPalette);

  final TextStyle textStyle;

  final Color axisLineColor;

  final Color axisLabelColor;

  final Color axisTickMinorColor;

  final Color splitLineColor;

  final Color tooltipBackground;

  final Color tooltipTextColor;

  final Color tooltipBorderColor;

  /// Gets a series color by index, wrapping with modulo when out of range; any integer index is safe.
  Color colorAt(int index) {
    final palette = colorPalette;
    if (palette.isEmpty) return ThemeModel.light.colorPalette.first;
    final normalized = index % palette.length;
    return palette[normalized < 0 ? normalized + palette.length : normalized];
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ResolvedTheme &&
        other.backgroundColor == backgroundColor &&
        _samePalette(other.colorPalette, colorPalette) &&
        other.textStyle == textStyle &&
        other.axisLineColor == axisLineColor &&
        other.axisLabelColor == axisLabelColor &&
        other.axisTickMinorColor == axisTickMinorColor &&
        other.splitLineColor == splitLineColor &&
        other.tooltipBackground == tooltipBackground &&
        other.tooltipTextColor == tooltipTextColor &&
        other.tooltipBorderColor == tooltipBorderColor;
  }

  @override
  int get hashCode => Object.hash(
        backgroundColor,
        Object.hashAll(colorPalette),
        textStyle,
        axisLineColor,
        axisLabelColor,
        axisTickMinorColor,
        splitLineColor,
        tooltipBackground,
        tooltipTextColor,
        tooltipBorderColor,
      );

  @override
  String toString() => 'ResolvedTheme(backgroundColor: $backgroundColor, '
      'colorPalette: $colorPalette, textStyle: $textStyle, '
      'axisLineColor: $axisLineColor, axisLabelColor: $axisLabelColor, '
      'axisTickMinorColor: $axisTickMinorColor, '
      'splitLineColor: $splitLineColor, tooltipBackground: $tooltipBackground, '
      'tooltipTextColor: $tooltipTextColor, '
      'tooltipBorderColor: $tooltipBorderColor)';
}

/// In the priority order `seriesOverrides > optionOverrides > theme > ThemeModel.light`,
/// the values are merged into a [ResolvedTheme].
///
/// When a color string cannot be parsed, it falls back to a lower-priority value (ultimately [ThemeModel.light]),
/// rather than black, so invalid input never turns the whole theme black.
ResolvedTheme resolveTheme({
  ThemeModel? theme,
  Map<String, dynamic>? optionOverrides,
  Map<String, dynamic>? seriesOverrides,
}) {
  final base = theme ?? ThemeModel.light;
  final option = optionOverrides ?? const <String, dynamic>{};
  final series = seriesOverrides ?? const <String, dynamic>{};

  return ResolvedTheme(
    backgroundColor: _resolveColor(
      series['backgroundColor'],
      option['backgroundColor'],
      base.backgroundColor,
    ),
    colorPalette: _resolvePalette(
      series['color'],
      option['color'],
      base.colorPalette,
    ),
    textStyle: _resolveTextStyle(
      series['textStyle'],
      option['textStyle'],
      base.textStyle,
    ),
    axisLineColor: _resolveColor(
      series['axisLineColor'],
      option['axisLineColor'],
      base.axisLineColor,
    ),
    axisLabelColor: _resolveColor(
      series['axisLabelColor'],
      option['axisLabelColor'],
      base.axisLabelColor,
    ),
    axisTickMinorColor: _resolveColor(
      series['axisTickMinorColor'],
      option['axisTickMinorColor'],
      base.axisTickMinorColor,
    ),
    splitLineColor: _resolveColor(
      series['splitLineColor'],
      option['splitLineColor'],
      base.splitLineColor,
    ),
    tooltipBackground: _resolveColor(
      series['tooltipBackground'],
      option['tooltipBackground'],
      base.tooltipBackground,
    ),
    tooltipTextColor: _resolveColor(
      series['tooltipTextColor'],
      option['tooltipTextColor'],
      base.tooltipTextColor,
    ),
    tooltipBorderColor: _resolveColor(
      series['tooltipBorderColor'],
      option['tooltipBorderColor'],
      base.tooltipBorderColor,
    ),
  );
}

Color _resolveColor(Object? high, Object? middle, Color fallback) {
  return parseColor(high) ?? parseColor(middle) ?? fallback;
}

/// Palettes use "whole-palette override" semantics: when any entry of a higher-priority palette parses, the whole palette is adopted;
/// when all entries are invalid, it falls back to the next priority.
List<Color> _resolvePalette(
    Object? high, Object? middle, List<Color> fallback) {
  final highPalette = _toPalette(high);
  if (highPalette != null) return highPalette;
  final middlePalette = _toPalette(middle);
  if (middlePalette != null) return middlePalette;
  return fallback;
}

List<Color>? _toPalette(Object? raw) {
  if (raw is String) {
    final single = parseColor(raw);
    return single == null ? null : List<Color>.unmodifiable(<Color>[single]);
  }
  if (raw is List) {
    final colors = <Color>[];
    for (final item in raw) {
      final color = parseColor(item);
      if (color != null) colors.add(color);
    }
    if (colors.isNotEmpty) return List<Color>.unmodifiable(colors);
  }
  return null;
}

/// Text styles merge field by field: fields that parse override, fields that do not keep the lower-priority value.
TextStyle _resolveTextStyle(
  Object? high,
  Object? middle,
  TextStyle fallback,
) {
  var result = _applyTextStyle(middle, fallback);
  result = _applyTextStyle(high, result);
  return result;
}

TextStyle _applyTextStyle(Object? raw, TextStyle fallback) {
  if (raw is! Map) return fallback;
  final color = parseColor(raw['color']);
  final fontSize = _toDouble(raw['fontSize']);
  final fontWeight = _toFontWeight(raw['fontWeight']);
  final fontFamily =
      raw['fontFamily'] is String ? raw['fontFamily'] as String : null;
  return fallback.copyWith(
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    fontFamily: fontFamily,
  );
}

double? _toDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

FontWeight? _toFontWeight(Object? value) {
  if (value is FontWeight) return value;
  if (value is num) {
    final step = (value ~/ 100).clamp(1, 9).toInt();
    return FontWeight.values[step - 1];
  }
  if (value is String) {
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
    final numeric = int.tryParse(value);
    if (numeric != null) return _toFontWeight(numeric);
  }
  return null;
}

bool _samePalette(List<Color> a, List<Color> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

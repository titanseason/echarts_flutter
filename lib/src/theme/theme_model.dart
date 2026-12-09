import 'dart:ui' show Brightness, Color, FontWeight;

import 'package:flutter/painting.dart' show HSLColor, TextStyle;

/// Default gradient colors for continuous visualMap (ECharts `gradientColor`).
///
/// ECharts `globalDefault.gradientColor = [modifyHSL(theme[0], 0.9), theme[0]]`:
/// The default palette `#5070DD` maps to `[#D4DCF7, #5070DD]`. Calendar heatmaps use this
/// low-saturation gradient instead of the categorical palette.
List<Color> visualMapGradientColor(List<Color> palette) {
  if (palette.isEmpty) return const <Color>[];
  final base = palette.first;
  return List<Color>.unmodifiable(<Color>[
    HSLColor.fromColor(base).withLightness(0.9).toColor(),
    base,
  ]);
}

/// Parses an ECharts color notation into a [Color]; returns null when unrecognized.
///
/// Supports `#rgb`, `#rrggbb`, `rgb(r,g,b)`, `rgba(r,g,b,a)` (components 0-255,
/// alpha 0-1), as well as values that are already a [Color]. Returns null rather than black,
/// giving the caller a chance to fall back to a lower-priority value.
Color? parseColor(Object? value) {
  if (value is Color) return value;
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty) return null;

  if (text.startsWith('#')) {
    final hex = text.substring(1);
    if (hex.length == 3) {
      final expanded = hex.split('').map((c) => '$c$c').join();
      final rgb = int.tryParse(expanded, radix: 16);
      return rgb == null ? null : Color(0xFF000000 | rgb);
    }
    if (hex.length == 6) {
      final rgb = int.tryParse(hex, radix: 16);
      return rgb == null ? null : Color(0xFF000000 | rgb);
    }
    return null;
  }

  final named = _namedColors[text.toLowerCase()];
  if (named != null) return named;

  final match = _rgbPattern.firstMatch(text);
  if (match == null) return null;
  final r = _channel(match.group(1));
  final g = _channel(match.group(2));
  final b = _channel(match.group(3));
  if (r == null || g == null || b == null) return null;
  final alphaText = match.group(4);
  final alpha = alphaText == null ? 1.0 : double.tryParse(alphaText);
  if (alpha == null || alpha < 0 || alpha > 1) return null;
  return Color.fromARGB((alpha * 255).round(), r, g, b);
}

/// Subset of common CSS color names (ECharts / zrender support the full CSS names).
///
/// Official examples use `green` / `red` / `transparent` heavily; silently
/// falling back to series colors would make piecewise mapping look "misconfigured". Only high-frequency names are included here;
/// other names are still treated as invalid colors (callers fall back field by field on parse failure).
const Map<String, Color> _namedColors = <String, Color>{
  'transparent': Color(0x00000000),
  'black': Color(0xFF000000),
  'white': Color(0xFFFFFFFF),
  'red': Color(0xFFFF0000),
  'green': Color(0xFF008000),
  'blue': Color(0xFF0000FF),
  'yellow': Color(0xFFFFFF00),
  'orange': Color(0xFFFFA500),
  'purple': Color(0xFF800080),
  'gray': Color(0xFF808080),
  'grey': Color(0xFF808080),
  'silver': Color(0xFFC0C0C0),
  'maroon': Color(0xFF800000),
  'olive': Color(0xFF808000),
  'lime': Color(0xFF00FF00),
  'aqua': Color(0xFF00FFFF),
  'cyan': Color(0xFF00FFFF),
  'teal': Color(0xFF008080),
  'navy': Color(0xFF000080),
  'fuchsia': Color(0xFFFF00FF),
  'magenta': Color(0xFFFF00FF),
  'pink': Color(0xFFFFC0CB),
  'brown': Color(0xFFA52A2A),
  'gold': Color(0xFFFFD700),
  'lightgray': Color(0xFFD3D3D3),
  'lightgrey': Color(0xFFD3D3D3),
  'darkgray': Color(0xFFA9A9A9),
  'darkgrey': Color(0xFFA9A9A9),
};

final RegExp _rgbPattern = RegExp(
  r'^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*'
  r'(?:,\s*([0-9]*\.?[0-9]+)\s*)?\)$',
  caseSensitive: false,
);

int? _channel(String? text) {
  if (text == null) return null;
  final value = int.tryParse(text);
  if (value == null || value < 0 || value > 255) return null;
  return value;
}

/// Static configuration for the theme variants (light / dark).
///
/// All fields are `final` and immutable after construction, so they can be shared across render objects without defensive copies.
/// Field values match the ECharts default theme.
class ThemeModel {
  const ThemeModel({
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
    this.brightness = Brightness.light,
  });

  /// ECharts 6.1 default light theme (tokens.color).
  static const ThemeModel light = ThemeModel(
    backgroundColor: Color(0xFFFFFFFF),
    colorPalette: <Color>[
      Color(0xFF5070DD),
      Color(0xFFB6D634),
      Color(0xFF505372),
      Color(0xFFFF994D),
      Color(0xFF0CA8DF),
      Color(0xFFFFD10A),
      Color(0xFFFB628B),
      Color(0xFF785DB0),
      Color(0xFF3FBE95),
    ],
    textStyle: TextStyle(color: Color(0xFF3C3C41), fontSize: 12),
    axisLineColor: Color(0xFF54555A),
    axisLabelColor: Color(0xFF54555A),
    axisTickMinorColor: Color(0xFF6D6E73),
    splitLineColor: Color(0xFFDBDEE4),
    tooltipBackground: Color(0xFFFFFFFF),
    tooltipTextColor: Color(0xFF6D6E73),
    tooltipBorderColor: Color(0xFFB7B9BE),
  );

  /// ECharts 6.1 default dark theme (tokens.darkColor).
  ///
  /// The 6.1 dark theme reuses the same series palette; backgrounds and neutrals are
  /// recomputed from the light tokens by `tokens.darkColor`.
  static const ThemeModel dark = ThemeModel(
    backgroundColor: Color(0xFF040810),
    colorPalette: <Color>[
      Color(0xFF5070DD),
      Color(0xFFB6D634),
      Color(0xFF505372),
      Color(0xFFFF994D),
      Color(0xFF0CA8DF),
      Color(0xFFFFD10A),
      Color(0xFFFB628B),
      Color(0xFF785DB0),
      Color(0xFF3FBE95),
    ],
    textStyle: TextStyle(color: Color(0xFFCBCBCE), fontSize: 12),
    axisLineColor: Color(0xFFCBCBCE),
    axisLabelColor: Color(0xFFCBCBCE),
    axisTickMinorColor: Color(0xFFB3B4B7),
    splitLineColor: Color(0xFF282C34),
    tooltipBackground: Color(0xFF3A3E44),
    tooltipTextColor: Color(0xFFB3B4B7),
    tooltipBorderColor: Color(0xFF5B5E64),
    brightness: Brightness.dark,
  );

  /// Selects a theme by system brightness, for direct use with `MediaQuery.platformBrightnessOf(context)`.
  static ThemeModel ofBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  final Color backgroundColor;

  /// Series color palette, cycled by index.
  final List<Color> colorPalette;

  /// Default gradient colors for continuous visualMap (ECharts `gradientColor`).
  List<Color> get gradientColor => visualMapGradientColor(colorPalette);

  final TextStyle textStyle;

  final Color axisLineColor;

  /// Axis tick label color.
  ///
  /// ECharts 6.1 shares it with the axis line: `tokens.color.axisLabel = neutral70`.
  final Color axisLabelColor;

  /// Gauge minor tick color (6.1 `tokens.color.axisTickMinor`).
  final Color axisTickMinorColor;

  final Color splitLineColor;

  final Color tooltipBackground;

  /// Tooltip body text color (6.1: `tokens.color.tertiary`).
  final Color tooltipTextColor;

  /// Tooltip default border color (6.1: `tokens.color.border`).
  final Color tooltipBorderColor;

  /// Theme brightness (affects paired neutral tokens in calendar and similar components).
  final Brightness brightness;

  /// Whether this is the dark theme.
  bool get isDark => brightness == Brightness.dark;

  /// Default color of radar indicator axes (spokes).
  ///
  /// ECharts `RadarModel.defaultOption.axisLine.lineStyle.color` takes
  /// `tokens.color.neutral20`: light `#CFD2D7`, dark `#3A3E44`. It is not the same token as
  /// `splitLine` (rings)'s `axisSplitLine`, so the two must not share
  /// [splitLineColor].
  Color get radarAxisLineColor =>
      isDark ? const Color(0xFF3A3E44) : const Color(0xFFCFD2D7);

  /// Default alternating fill colors for radar `splitArea` (band 0 / band 1).
  ///
  /// In ECharts, light is `backgroundTint` / `backgroundTransparent`, and the dark theme
  /// maps to `rgba(16,20,30,0.5)` / `rgba(0,0,0,0)`. The array has length 2, and renderers cycle with
  /// `(bandIndex) % length`.
  List<Color> get radarSplitAreaColors => isDark
      ? const <Color>[Color(0x8010141E), Color(0x00000000)]
      : const <Color>[Color(0x80EAEDF5), Color(0x00FFFFFF)];

  /// Builds a theme from an ECharts-style map; fields that are missing or unparseable fall back to [light].
  static ThemeModel fromMap(Map<String, dynamic> map) {
    final backgroundColor =
        parseColor(map['backgroundColor']) ?? light.backgroundColor;
    final declared = map['brightness'];
    final brightness = switch (declared) {
      'dark' => Brightness.dark,
      'light' => Brightness.light,
      _ => backgroundColor.computeLuminance() < 0.5
          ? Brightness.dark
          : Brightness.light,
    };
    return ThemeModel(
      backgroundColor: backgroundColor,
      brightness: brightness,
      colorPalette: _paletteOr(map['color'], light.colorPalette),
      textStyle: _textStyleOr(map['textStyle'], light.textStyle),
      axisLineColor: parseColor(map['axisLineColor']) ?? light.axisLineColor,
      axisLabelColor: parseColor(map['axisLabelColor']) ?? light.axisLabelColor,
      axisTickMinorColor:
          parseColor(map['axisTickMinorColor']) ?? light.axisTickMinorColor,
      splitLineColor: parseColor(map['splitLineColor']) ?? light.splitLineColor,
      tooltipBackground:
          parseColor(map['tooltipBackground']) ?? light.tooltipBackground,
      tooltipTextColor:
          parseColor(map['tooltipTextColor']) ?? light.tooltipTextColor,
      tooltipBorderColor:
          parseColor(map['tooltipBorderColor']) ?? light.tooltipBorderColor,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ThemeModel &&
        other.backgroundColor == backgroundColor &&
        _samePalette(other.colorPalette, colorPalette) &&
        other.textStyle == textStyle &&
        other.axisLineColor == axisLineColor &&
        other.axisLabelColor == axisLabelColor &&
        other.axisTickMinorColor == axisTickMinorColor &&
        other.splitLineColor == splitLineColor &&
        other.tooltipBackground == tooltipBackground &&
        other.tooltipTextColor == tooltipTextColor &&
        other.tooltipBorderColor == tooltipBorderColor &&
        other.brightness == brightness;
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
        brightness,
      );

  @override
  String toString() => 'ThemeModel(backgroundColor: $backgroundColor, '
      'colorPalette: $colorPalette, textStyle: $textStyle, '
      'axisLineColor: $axisLineColor, axisLabelColor: $axisLabelColor, '
      'axisTickMinorColor: $axisTickMinorColor, '
      'splitLineColor: $splitLineColor, tooltipBackground: $tooltipBackground, '
      'tooltipTextColor: $tooltipTextColor, '
      'tooltipBorderColor: $tooltipBorderColor, brightness: $brightness)';
}

/// Paired neutral tokens for the calendar component.
///
/// [itemBorderColor] / [yearLabelColor] must switch to a different set for light vs. dark themes:
/// writing the light values straight into `CalendarModel` would produce bright-white grids and gray text in the dark theme.
class CalendarThemeTokens {
  /// Creates the tokens.
  const CalendarThemeTokens({
    required this.itemBorderColor,
    required this.yearLabelColor,
  });

  /// Light theme: neutral10 / neutral50.
  static const CalendarThemeTokens light = CalendarThemeTokens(
    itemBorderColor: Color(0xFFE8EBF0),
    yearLabelColor: Color(0xFF86878C),
  );

  /// Dark theme: dark neutral10 / dark neutral label.
  static const CalendarThemeTokens dark = CalendarThemeTokens(
    itemBorderColor: Color(0xFF3A3E44),
    yearLabelColor: Color(0xFFCBCBCE),
  );

  /// Gets the tokens for the theme's brightness.
  static CalendarThemeTokens of(ThemeModel theme) =>
      theme.isDark ? dark : light;

  /// Default border color for day cells.
  final Color itemBorderColor;

  /// Default text color for year labels.
  final Color yearLabelColor;
}

/// Reads a color palette from a map: accepts a `List` (parsed item by item, invalid items dropped) or a single `String`.
///
/// Returns [fallback] when nothing parses, never degrading to a default empty palette.
List<Color> _paletteOr(Object? raw, List<Color> fallback) {
  if (raw is String) {
    final single = parseColor(raw);
    return single == null
        ? fallback
        : List<Color>.unmodifiable(<Color>[single]);
  }
  if (raw is List) {
    final colors = <Color>[];
    for (final item in raw) {
      final color = parseColor(item);
      if (color != null) colors.add(color);
    }
    if (colors.isNotEmpty) return List<Color>.unmodifiable(colors);
  }
  return fallback;
}

/// Reads a text style from a map, supporting `color` / `fontSize` / `fontWeight` / `fontFamily`.
TextStyle _textStyleOr(Object? raw, TextStyle fallback) {
  if (raw is! Map) return fallback;
  final color = parseColor(raw['color']) ?? fallback.color;
  final fontSize = _toDouble(raw['fontSize']) ?? fallback.fontSize;
  return fallback.copyWith(
    color: color,
    fontSize: fontSize,
    fontWeight: _toFontWeight(raw['fontWeight']) ?? fallback.fontWeight,
    fontFamily: raw['fontFamily'] is String
        ? raw['fontFamily'] as String
        : fallback.fontFamily,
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

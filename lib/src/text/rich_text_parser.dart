import 'dart:ui' show Color, TextAlign;

import 'package:flutter/painting.dart'
    show BorderRadius, EdgeInsets, FontStyle, FontWeight, Radius, TextStyle;

import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'rich_text_spec.dart';

/// Parser for the `label.rich` subset.
///
/// Only the data labels of four series types are supported: `line` / `bar` / `pie` / `scatter`.
/// Rich text in axis labels, tooltips, and legends does not go through here and is out of scope.
///
/// Supported rich fields: `color` / `fontSize` / `fontWeight` / `fontStyle` /
/// `lineHeight` / `padding` / `backgroundColor` / `borderRadius` / `align`
/// (`fontFamily` is also accepted.) `width` / `height` / `verticalAlign` /
/// `rotate` / background images / borders are not parsed; see `SUPPORT.md`.
class RichTextParser {
  const RichTextParser._();

  /// Same as zrender `STYLE_REG`: only `{alphanumeric_|text}` is recognized.
  static final RegExp _stylePattern = RegExp(r'\{([a-zA-Z0-9_]+)\|([^}]*)\}');

  /// Parses a formatter result into a sequence of styled spans.
  ///
  /// [baseStyle] is the base style parsed from `label`; fields not declared in rich inherit from it
  /// (matching ECharts 6's `richInheritPlainLabel: true` default).
  /// Style names not defined in `rich` are drawn with the base style instead of dropping the text (ECharts'
  /// `style.rich[name] || {}` also falls back to the base style).
  static RichTextSpec parse({
    required String text,
    required TextStyle baseStyle,
    Map<String, dynamic>? rich,
    double? lineHeight,
    TextAlign? textAlign,
    EdgeInsets padding = EdgeInsets.zero,
    Color? backgroundColor,
    BorderRadius borderRadius = BorderRadius.zero,
    double? maxWidth,
    String ellipsis = RichTextSpec.defaultEllipsis,
  }) {
    final styles = _normalizeRich(rich);
    for (final raw in styles.values) {
      _warnUnsupportedKeys(raw);
    }
    final spans = <RichTextSpan>[];
    var cursor = 0;
    for (final match in _stylePattern.allMatches(text)) {
      if (match.start > cursor) {
        _addSpan(
          spans,
          text.substring(cursor, match.start),
          baseStyle,
          null,
        );
      }
      final name = match.group(1)!;
      final content = match.group(2) ?? '';
      final raw = styles[name];
      final style = raw == null ? baseStyle : _styleOf(baseStyle, raw);
      _addSpan(spans, content, style, raw);
      cursor = match.end;
    }
    if (cursor < text.length) {
      _addSpan(spans, text.substring(cursor), baseStyle, null);
    }
    return RichTextSpec(
      spans: List<RichTextSpan>.unmodifiable(spans),
      baseStyle: baseStyle,
      lineHeight: lineHeight,
      textAlign: textAlign ?? TextAlign.left,
      padding: padding,
      backgroundColor: backgroundColor,
      borderRadius: borderRadius,
      maxWidth: maxWidth,
      ellipsis: ellipsis,
    );
  }

  /// Parses `padding`: a number, `[v, h]`, `[t, h, b]`, or `[t, r, b, l]`.
  ///
  /// Negative values are treated as 0; invalid values fall back to [EdgeInsets.zero].
  static EdgeInsets parsePadding(Object? value) {
    if (value is num) {
      final all = _nonNegative(value.toDouble());
      return EdgeInsets.all(all);
    }
    if (value is! List || value.isEmpty) return EdgeInsets.zero;
    final values = <double>[];
    for (final item in value) {
      final number = _asDouble(item);
      values.add(number == null ? 0 : _nonNegative(number));
    }
    return switch (values.length) {
      1 => EdgeInsets.all(values[0]),
      2 => EdgeInsets.symmetric(vertical: values[0], horizontal: values[1]),
      3 => EdgeInsets.fromLTRB(values[0], values[1], values[2], values[1]),
      _ => EdgeInsets.fromLTRB(
          values[0],
          values[1],
          values[2],
          values[3],
        ),
    };
  }

  /// Parses `borderRadius`: a number, `[all]`, `[tlBr, trBl]`,
  /// `[tl, trBl, br]`, `[tl, tr, br, bl]`.
  static BorderRadius parseBorderRadius(Object? value) {
    if (value is num) {
      return BorderRadius.all(Radius.circular(_nonNegative(value.toDouble())));
    }
    if (value is! List || value.isEmpty) return BorderRadius.zero;
    final radii = <double>[];
    for (final item in value) {
      final number = _asDouble(item);
      radii.add(number == null ? 0 : _nonNegative(number));
    }
    Radius radius(int index) => Radius.circular(radii[index]);
    return switch (radii.length) {
      1 => BorderRadius.all(radius(0)),
      2 => BorderRadius.only(
          topLeft: radius(0),
          bottomRight: radius(0),
          topRight: radius(1),
          bottomLeft: radius(1),
        ),
      3 => BorderRadius.only(
          topLeft: radius(0),
          topRight: radius(1),
          bottomLeft: radius(1),
          bottomRight: radius(2),
        ),
      _ => BorderRadius.only(
          topLeft: radius(0),
          topRight: radius(1),
          bottomRight: radius(2),
          bottomLeft: radius(3),
        ),
    };
  }

  /// Parses `align`; unknown values return null (falls back to block alignment).
  static TextAlign? parseTextAlign(Object? value) {
    if (value is! String) return null;
    return switch (value.trim().toLowerCase()) {
      'left' || 'start' => TextAlign.left,
      'center' || 'middle' => TextAlign.center,
      'right' || 'end' => TextAlign.right,
      'justify' => TextAlign.justify,
      _ => null,
    };
  }

  /// Parses `fontSize`: a number, `'12px'`, or `'1rem'` (with a 16px root font size).
  static double? parseFontSize(Object? value) {
    if (value is num) return _positive(value);
    if (value is! String) return null;
    var text = value.trim().toLowerCase();
    if (text.isEmpty) return null;
    var scale = 1.0;
    if (text.endsWith('px')) {
      text = text.substring(0, text.length - 2).trim();
    } else if (text.endsWith('rem')) {
      text = text.substring(0, text.length - 3).trim();
      scale = 16;
    }
    final number = double.tryParse(text);
    if (number == null || !number.isFinite || number < 0) return null;
    return number * scale;
  }

  /// Parses `fontFamily`; an empty string is treated as unset.
  static String? parseFontFamily(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }

  /// Parses `fontWeight`: `normal` / `bold` / `bolder` / `lighter` / 100..900.
  static FontWeight? parseFontWeight(Object? value) {
    if (value is num) {
      if (!value.isFinite) return null;
      final index = (value / 100).round().clamp(1, 9);
      return FontWeight.values[index - 1];
    }
    if (value is! String) return null;
    final text = value.trim().toLowerCase();
    final numeric = int.tryParse(text);
    if (numeric != null) {
      final index = (numeric / 100).round().clamp(1, 9);
      return FontWeight.values[index - 1];
    }
    return switch (text) {
      'normal' => FontWeight.normal,
      'bold' => FontWeight.bold,
      'bolder' => FontWeight.w700,
      'lighter' => FontWeight.w300,
      _ => null,
    };
  }

  /// Parses `fontStyle`: `normal` / `italic` / `oblique`.
  static FontStyle? parseFontStyle(Object? value) {
    if (value is! String) return null;
    return switch (value.trim().toLowerCase()) {
      'normal' => FontStyle.normal,
      'italic' || 'oblique' => FontStyle.italic,
      _ => null,
    };
  }

  // ---------------------------------------------------------------------------

  static Map<String, Map<String, dynamic>> _normalizeRich(
    Map<String, dynamic>? rich,
  ) {
    if (rich == null || rich.isEmpty) {
      return const <String, Map<String, dynamic>>{};
    }
    final result = <String, Map<String, dynamic>>{};
    for (final entry in rich.entries) {
      final value = entry.value;
      if (value is Map<String, dynamic>) {
        result[entry.key] = value;
      } else if (value is Map) {
        result[entry.key] = Map<String, dynamic>.from(value);
      }
    }
    return result;
  }

  static void _addSpan(
    List<RichTextSpan> spans,
    String text,
    TextStyle style,
    Map<String, dynamic>? raw,
  ) {
    final padding = parsePadding(raw?['padding']);
    final background = parseBackground(raw?['backgroundColor']);
    final borderRadius = parseBorderRadius(raw?['borderRadius']);
    final lineHeight = _positive(raw?['lineHeight']);
    final align = parseTextAlign(raw?['align']);
    // Empty text is worth keeping only when it carries a background / padding (ECharts' line holder box).
    if (text.isEmpty &&
        background == null &&
        padding == EdgeInsets.zero &&
        raw == null) {
      return;
    }
    spans.add(RichTextSpan(
      text: text,
      style: style,
      lineHeight: lineHeight,
      padding: padding,
      backgroundColor: background,
      borderRadius: borderRadius,
      align: align,
      isLineHolder: raw != null,
    ));
  }

  /// Parses `backgroundColor`; image / object forms are explicitly unsupported and only warned about once.
  ///
  /// Also used by top-level `label.backgroundColor`, so neither place silently degrades.
  static Color? parseBackground(Object? value) {
    if (value is Map) {
      debugWarn(
        'rich background image / object form is not supported, fell back to transparent',
        key: 'rich.backgroundMap',
      );
      return null;
    }
    return parseColor(value);
  }

  /// Rich fields that are explicitly unsupported but common in official options.
  ///
  /// Only logs at debug level (deduplicated by field name) without interrupting parsing; silent in release builds.
  static const Set<String> _unsupportedRichKeys = <String>{
    'width',
    'height',
    'verticalAlign',
    'rotate',
    'borderColor',
    'borderWidth',
  };

  static bool _isUnsupportedRichKey(String key) =>
      _unsupportedRichKeys.contains(key) ||
      key.startsWith('shadow') ||
      key.startsWith('textBorder') ||
      key.startsWith('textShadow');

  static void _warnUnsupportedKeys(Map<String, dynamic>? raw) {
    if (raw == null || raw.isEmpty) return;
    for (final key in raw.keys) {
      if (!_isUnsupportedRichKey(key)) continue;
      debugWarn(
        'rich field "$key" is not supported, ignored',
        key: 'rich.unsupported.$key',
      );
    }
  }

  static TextStyle _styleOf(TextStyle base, Map<String, dynamic> raw) {
    final family = parseFontFamily(raw['fontFamily']);
    return base.copyWith(
      color: parseColor(raw['color']) ?? base.color,
      fontSize: parseFontSize(raw['fontSize']) ?? base.fontSize,
      fontWeight: parseFontWeight(raw['fontWeight']) ?? base.fontWeight,
      fontStyle: parseFontStyle(raw['fontStyle']) ?? base.fontStyle,
      fontFamily: family ?? base.fontFamily,
    );
  }

  static double? _positive(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite || number < 0) return null;
    return number;
  }

  static double _nonNegative(double value) =>
      !value.isFinite || value < 0 ? 0 : value;

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size;

import 'package:flutter/painting.dart' show FontWeight, TextStyle;

import '../render/group_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';

/// Chart title component (ECharts `title`).
///
/// Reference: `.refs/echarts/src/component/title/install.ts`:
/// - Defaults: `left: 0` / `top: 0` / `padding: 5` / `itemGap: 10`;
/// - Main title defaults to 18px, bold, `#464646`; subtitle to 12px, `#6E7079`;
/// - `left` accepts numbers, percentages, `left` / `center` / `right`;
/// - `top` accepts numbers, percentages, `top` / `middle` / `bottom`.
///
/// Currently only consumes `text` / `subtext` / `left` / `top` /
/// `textStyle` / `subtextStyle` / `itemGap` / `padding`; `backgroundColor` /
/// borders / `target` etc. are not supported (silently ignored).
GroupElement buildTitle({
  required Map<String, dynamic> option,
  required Size chartSize,
  required ThemeModel theme,
  required TextMeasurer measurer,
}) {
  final raw = option['title'];
  final Map<String, dynamic>? map = raw is Map
      ? Map<String, dynamic>.from(raw)
      : raw is List && raw.isNotEmpty && raw.first is Map
          ? Map<String, dynamic>.from(raw.first as Map)
          : null;
  final group = GroupElement(id: 'title')..hitTestEnabled = false;
  if (map == null || map['show'] == false) return group;

  final text = _asText(map['text']);
  final subtext = _asText(map['subtext']);
  if (text.isEmpty && subtext.isEmpty) return group;

  final padding = _nonNegative(map['padding']) ?? 5;
  final itemGap = _nonNegative(map['itemGap']) ?? 10;
  final dark = theme.backgroundColor.computeLuminance() < 0.5;
  final textStyle = _resolveTextStyle(
    map['textStyle'],
    theme.textStyle.copyWith(
      color: dark ? const Color(0xFFDFDFE1) : const Color(0xFF3C3C41),
      fontSize: 18,
      fontWeight: FontWeight.bold,
    ),
  );
  final subtextStyle = _resolveTextStyle(
    map['subtextStyle'],
    theme.textStyle.copyWith(
      color: dark ? const Color(0xFF98999D) : const Color(0xFF86878C),
      fontSize: 12,
      fontWeight: FontWeight.normal,
    ),
  );

  final textSize = text.isEmpty
      ? Size.zero
      : measurer.measure(
          TextSpec(text: text, style: textStyle),
        );
  final subtextSize = subtext.isEmpty
      ? Size.zero
      : measurer.measure(
          TextSpec(text: subtext, style: subtextStyle),
        );
  final contentWidth = math.max(textSize.width, subtextSize.width);
  final contentHeight =
      textSize.height + (subtext.isEmpty ? 0 : itemGap + subtextSize.height);
  final boxWidth = contentWidth + padding * 2;
  final boxHeight = contentHeight + padding * 2;

  // ECharts 6.1 defaults: left: 'center' / top: 15.
  final left = _position(
    map['left'] ?? 'center',
    chartSize.width,
    boxWidth,
    start: 'left',
    center: 'center',
    end: 'right',
  );
  final top = _position(
    map['top'] ?? 15,
    chartSize.height,
    boxHeight,
    start: 'top',
    center: 'middle',
    end: 'bottom',
  );

  final align = _alignOf(map['left'] ?? 'center');
  double lineX(double lineWidth) {
    final inner = boxWidth - padding * 2;
    return switch (align) {
      _TitleAlign.center => left + padding + (inner - lineWidth) / 2,
      _TitleAlign.right => left + padding + inner - lineWidth,
      _TitleAlign.left => left + padding,
    };
  }

  if (text.isNotEmpty) {
    group.add(TextElement(
      id: 'title-text',
      measurer: measurer,
      spec: TextSpec(text: text, style: textStyle),
      offset: Offset(lineX(textSize.width), top + padding),
    ));
  }
  if (subtext.isNotEmpty) {
    group.add(TextElement(
      id: 'title-subtext',
      measurer: measurer,
      spec: TextSpec(text: subtext, style: subtextStyle),
      offset: Offset(
        lineX(subtextSize.width),
        top + padding + textSize.height + itemGap,
      ),
    ));
  }
  return group;
}

enum _TitleAlign { left, center, right }

_TitleAlign _alignOf(Object? value) {
  if (value is String) {
    switch (value.trim()) {
      case 'center':
        return _TitleAlign.center;
      case 'right':
        return _TitleAlign.right;
    }
  }
  return _TitleAlign.left;
}

/// Resolves `left` / `top`: numbers are used directly; percentages are
/// converted against the canvas size; `start` / `center` / `end` align
/// against the component box; `auto` / null resolve to 0 (the ECharts default).
double _position(
  Object? value,
  double extent,
  double boxExtent, {
  required String start,
  required String center,
  required String end,
}) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final text = value.trim();
    switch (text) {
      case 'left':
      case 'top':
        return 0;
      case 'right':
      case 'bottom':
        return math.max(0, extent - boxExtent);
      case 'center':
      case 'middle':
        return math.max(0, (extent - boxExtent) / 2);
    }
    if (text.endsWith('%')) {
      final pct = double.tryParse(text.substring(0, text.length - 1));
      if (pct != null) return extent * pct / 100;
    }
    final number = double.tryParse(text);
    if (number != null) return number;
  }
  return 0;
}

TextStyle _resolveTextStyle(Object? raw, TextStyle fallback) {
  if (raw is! Map) return fallback;
  final color = parseColor(raw['color']) ?? fallback.color;
  final fontSize = _positive(raw['fontSize']) ?? fallback.fontSize;
  return fallback.copyWith(
    color: color,
    fontSize: fontSize,
    fontWeight: _fontWeight(raw['fontWeight']) ?? fallback.fontWeight,
  );
}

FontWeight? _fontWeight(Object? value) {
  if (value is FontWeight) return value;
  if (value is num) {
    final step = (value ~/ 100).clamp(1, 9).toInt();
    return FontWeight.values[step - 1];
  }
  if (value == 'bold' || value == 'bolder') return FontWeight.bold;
  if (value == 'normal' || value == 'lighter') return FontWeight.normal;
  return null;
}

double? _positive(Object? value) {
  final number = value is num ? value.toDouble() : null;
  if (number == null || !number.isFinite || number <= 0) return null;
  return number;
}

double? _nonNegative(Object? value) {
  final number = value is num ? value.toDouble() : null;
  if (number == null || !number.isFinite || number < 0) return null;
  return number;
}

String _asText(Object? value) => value is String ? value : '';

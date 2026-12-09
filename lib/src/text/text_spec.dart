import 'dart:ui' show TextAlign;

import 'package:flutter/painting.dart' show TextStyle, TextOverflow;

/// Complete input description for one text measurement.
///
/// Immutable value object: `==` / `hashCode` cover every field, so it can be used directly as a cache key or
/// to tell whether a `spec` really changed (avoiding needless repaint notifications).
class TextSpec {
  const TextSpec({
    required this.text,
    required this.style,
    this.maxWidth,
    this.maxLines,
    this.textAlign = TextAlign.left,
    this.overflow = TextOverflow.clip,
  });

  /// Text to measure / paint; may contain `\n`.
  final String text;

  /// Font size, color, weight, and so on.
  final TextStyle style;

  /// Layout constraint width; null means no wrapping (laid out at infinite width).
  final double? maxWidth;

  /// Maximum line count; null means unlimited.
  final int? maxLines;

  final TextAlign textAlign;

  /// How to truncate when exceeding [maxWidth] / [maxLines].
  /// Only [TextOverflow.ellipsis] additionally produces an ellipsis.
  final TextOverflow overflow;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TextSpec &&
        other.text == text &&
        other.style == style &&
        other.maxWidth == maxWidth &&
        other.maxLines == maxLines &&
        other.textAlign == textAlign &&
        other.overflow == overflow;
  }

  @override
  int get hashCode =>
      Object.hash(text, style, maxWidth, maxLines, textAlign, overflow);

  @override
  String toString() => 'TextSpec(text: $text, maxWidth: $maxWidth, '
      'maxLines: $maxLines, textAlign: $textAlign, overflow: $overflow)';
}

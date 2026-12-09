import 'dart:ui' show Size, TextAlign, TextDirection;

import 'package:flutter/painting.dart'
    show TextOverflow, TextPainter, TextSpan, TextStyle;

import '../util/lru_cache.dart';
import 'text_spec.dart';

/// Key for the measurement cache.
///
/// Every size-affecting input takes part in the comparison: text, style, constraint width, max lines,
/// alignment, and truncation mode (`ellipsis` changes the final width / height).
/// Styles use full equality, with `hashCode` in the hash, to avoid false hits when "the style hashes match but
/// the font sizes differ".
class _MeasureKey {
  const _MeasureKey(
    this.text,
    this.style,
    this.maxWidth,
    this.maxLines,
    this.textAlign,
    this.overflow,
  );

  factory _MeasureKey.of(TextSpec spec) => _MeasureKey(
        spec.text,
        spec.style,
        spec.maxWidth,
        spec.maxLines,
        spec.textAlign,
        spec.overflow,
      );

  final String text;
  final TextStyle style;
  final double? maxWidth;
  final int? maxLines;
  final TextAlign textAlign;
  final TextOverflow overflow;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _MeasureKey &&
        other.text == text &&
        other.style == style &&
        other.maxWidth == maxWidth &&
        other.maxLines == maxLines &&
        other.textAlign == textAlign &&
        other.overflow == overflow;
  }

  @override
  int get hashCode => Object.hash(
      text, style.hashCode, maxWidth, maxLines, textAlign, overflow);
}

/// The only text-measurement entry point.
///
/// Every text size in the project (axis labels, data labels, legend items) must go through here;
/// no other place may construct a [TextPainter] on its own, or layout semantics will diverge.
///
/// Measurement results are cached by [_MeasureKey] (LRU). Empty text returns [Size.zero] directly,
/// without writing to the cache or counting toward [hits] / [misses].
class TextMeasurer {
  TextMeasurer({int cacheCapacity = 2000})
      : _cache = LruCache<_MeasureKey, Size>(cacheCapacity);

  final LruCache<_MeasureKey, Size> _cache;

  /// Lays out the given text and returns its size. On a cache hit, no [TextPainter] is created.
  ///
  /// On a miss, the internally created painter is [TextPainter.dispose]d right after the size is taken,
  /// so no native `ui.Paragraph` leaks to the caller.
  Size measure(TextSpec spec) {
    if (spec.text.isEmpty) return Size.zero;
    final key = _MeasureKey.of(spec);
    final cached = _cache.get(key);
    if (cached != null) return cached;
    final painter = layout(spec);
    final size = painter.size;
    painter.dispose();
    _cache.put(key, size);
    return size;
  }

  /// Lays out [spec] and returns a [TextPainter] for painting.
  ///
  /// **Ownership belongs to the caller**: every call creates a new painter (no pooling across specs);
  /// the caller must `dispose()` it after use. This class never reclaims a returned painter
  /// or reuses its native resources.
  ///
  /// Direction is fixed to [TextDirection.ltr]: text in ECharts configs has no RTL semantics.
  TextPainter layout(TextSpec spec) {
    final painter = TextPainter(
      text: TextSpan(text: spec.text, style: spec.style),
      textDirection: TextDirection.ltr,
      textAlign: spec.textAlign,
      maxLines: spec.maxLines,
      ellipsis: spec.overflow == TextOverflow.ellipsis ? '\u2026' : null,
    );
    painter.layout(maxWidth: spec.maxWidth ?? double.infinity);
    return painter;
  }

  /// Clears cache entries (keeps the cumulative counters).
  void clear() => _cache.clear();

  /// Cumulative cache hit count.
  int get hits => _cache.hits;

  /// Cumulative cache miss count.
  int get misses => _cache.misses;
}

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size, TextAlign;

import 'package:flutter/painting.dart' show EdgeInsets, TextStyle;

import 'rich_text_spec.dart';
import 'text_measurer.dart';
import 'text_spec.dart';

/// One laid-out rich-text token.
///
/// Coordinates are all relative to the **top-left of the whole rich-text outer box** (including `label.padding`),
/// in the same coordinate system as [RichTextLayout.size].
class RichTextTokenLayout {
  const RichTextTokenLayout({
    required this.span,
    required this.text,
    required this.box,
    required this.textOffset,
    required this.textSize,
  });

  final RichTextSpan span;

  /// Single-line text; never contains `\n`.
  final String text;

  /// Token box (including in-span padding); the background is drawn against this rectangle.
  final Rect box;

  /// Top-left of the text; used directly as the offset for `TextPainter.paint`.
  final Offset textOffset;

  /// Measured size of the text itself (excluding padding).
  final Size textSize;
}

/// One laid-out line of rich text.
class RichTextLineLayout {
  const RichTextLineLayout({
    required this.tokens,
    required this.width,
    required this.height,
    required this.top,
  });

  final List<RichTextTokenLayout> tokens;

  /// Content width of the line (sum of token box widths, excluding the block padding).
  final double width;

  /// Line height (the maximum token lineHeight).
  final double height;

  /// Y of the line top relative to the top-left of the block's outer box.
  final double top;
}

/// Rich-text layout result.
class RichTextLayout {
  const RichTextLayout({
    required this.size,
    required this.lines,
    required this.contentWidth,
    required this.contentHeight,
    required this.padding,
  });

  /// Outer-box size (content + [padding]).
  final Size size;

  final List<RichTextLineLayout> lines;

  /// Content width (the widest line).
  final double contentWidth;

  /// Content height (sum of line heights).
  final double contentHeight;

  final EdgeInsets padding;

  bool get isEmpty => size.isEmpty;

  /// Actual paint area: the union of the block rectangle and all token boxes.
  ///
  /// When `lineHeight` is smaller than the token box height (or the in-span padding is large), text / background may
  /// overflow [size]; positioning still uses [size] (matching ECharts' lineHeight semantics),
  /// but bounding boxes / dirty regions / hit tests must use this rectangle, or the overflowing part will never be repainted.
  Rect get paintBounds {
    Rect? bounds;
    if (!size.isEmpty) bounds = Offset.zero & size;
    for (final line in lines) {
      for (final token in line.tokens) {
        bounds = bounds == null ? token.box : bounds.expandToInclude(token.box);
      }
    }
    return bounds ?? Rect.zero;
  }
}

/// Rich-text measurement / layout engine.
///
/// Division of labor with [TextMeasurer]: this class handles "splitting lines, measuring spans one by one, and positioning within lines";
/// each token's actual glyph width / height still comes only from [TextMeasurer].
class RichTextMeasurer {
  const RichTextMeasurer();

  /// Lays out and measures on demand.
  RichTextLayout layout(RichTextSpec spec, TextMeasurer measurer) {
    if (spec.spans.isEmpty) {
      return const RichTextLayout(
        size: Size.zero,
        lines: <RichTextLineLayout>[],
        contentWidth: 0,
        contentHeight: 0,
        padding: EdgeInsets.zero,
      );
    }

    final padding = spec.padding;
    final probeHeights = <TextStyle, double>{};
    double probeHeight(TextStyle style) {
      return probeHeights.putIfAbsent(
        style,
        () => measurer.measure(TextSpec(text: ' ', style: style)).height,
      );
    }

    final pendingLines = _splitLines(spec);
    final metricLines = <List<_TokenMetrics>>[];
    for (final line in pendingLines) {
      final metrics = <_TokenMetrics>[];
      for (final pending in line) {
        final span = pending.span;
        final textSize = pending.text.isEmpty
            ? Size(0, probeHeight(span.style))
            : measurer.measure(TextSpec(text: pending.text, style: span.style));
        final boxWidth = textSize.width + span.padding.horizontal;
        final boxHeight = textSize.height + span.padding.vertical;
        metrics.add(_TokenMetrics(
          span: span,
          text: pending.text,
          textSize: textSize,
          boxWidth: boxWidth,
          boxHeight: boxHeight,
          lineHeight: span.lineHeight ?? spec.lineHeight ?? boxHeight,
        ));
      }
      metricLines.add(metrics);
    }

    // Width constraint: truncate line by line before line-width / position computation, so contentWidth and every
    // token box stay within `maxWidth - padding.horizontal` (zrender
    // `parseText`'s `truncate` semantics: tokens that do not fit are shortened with an ellipsis, and the rest of
    // the line's tokens are dropped).
    final maxWidth = spec.maxWidth;
    if (maxWidth != null && maxWidth.isFinite) {
      final contentLimit = math.max(0.0, maxWidth - padding.horizontal);
      for (var i = 0; i < metricLines.length; i++) {
        metricLines[i] = _truncateLine(
          metricLines[i],
          contentLimit,
          spec.ellipsis,
          measurer,
        );
      }
    }

    var contentWidth = 0.0;
    var contentHeight = 0.0;
    final rawLines = <_RawLine>[];
    var lineTop = padding.top;
    for (final metrics in metricLines) {
      final lineWidth =
          metrics.fold<double>(0, (sum, token) => sum + token.boxWidth);
      var lineHeight = 0.0;
      for (final token in metrics) {
        lineHeight = math.max(lineHeight, token.lineHeight);
      }
      if (metrics.isEmpty) {
        lineHeight = spec.lineHeight ?? probeHeight(spec.baseStyle);
      }
      contentWidth = math.max(contentWidth, lineWidth);
      contentHeight += lineHeight;
      rawLines.add(_RawLine(
        metrics: metrics,
        width: lineWidth,
        height: lineHeight,
        top: lineTop,
      ));
      lineTop += lineHeight;
    }

    // Second pass: compute token horizontal positions once line widths are known (align depends on the block's widest line).
    final contentLeft = padding.left;
    final contentRight = contentLeft + contentWidth;
    final lines = <RichTextLineLayout>[];
    for (final raw in rawLines) {
      final metrics = raw.metrics;
      final placed = List<RichTextTokenLayout?>.filled(metrics.length, null);
      var leftIndex = 0;
      var rightIndex = metrics.length - 1;
      var leftConsumed = 0.0;
      var rightConsumed = 0.0;

      while (leftIndex <= rightIndex &&
          _alignOf(metrics[leftIndex].span, spec) == TextAlign.left) {
        final token = metrics[leftIndex];
        placed[leftIndex] = _place(token, raw, x: contentLeft + leftConsumed);
        leftConsumed += token.boxWidth;
        leftIndex++;
      }
      while (rightIndex >= leftIndex &&
          _alignOf(metrics[rightIndex].span, spec) == TextAlign.right) {
        final token = metrics[rightIndex];
        rightConsumed += token.boxWidth;
        placed[rightIndex] =
            _place(token, raw, x: contentRight - rightConsumed);
        rightIndex--;
      }

      var middleWidth = 0.0;
      for (var i = leftIndex; i <= rightIndex; i++) {
        middleWidth += metrics[i].boxWidth;
      }
      final extra = math.max(
        0.0,
        contentWidth - leftConsumed - rightConsumed - middleWidth,
      );
      var middleX = contentLeft + leftConsumed + extra / 2;
      for (var i = leftIndex; i <= rightIndex; i++) {
        placed[i] = _place(metrics[i], raw, x: middleX);
        middleX += metrics[i].boxWidth;
      }

      lines.add(RichTextLineLayout(
        tokens: List<RichTextTokenLayout>.unmodifiable(
          placed.whereType<RichTextTokenLayout>(),
        ),
        width: raw.width,
        height: raw.height,
        top: raw.top,
      ));
    }

    return RichTextLayout(
      size: Size(
        contentWidth + padding.horizontal,
        contentHeight + padding.vertical,
      ),
      lines: List<RichTextLineLayout>.unmodifiable(lines),
      contentWidth: contentWidth,
      contentHeight: contentHeight,
      padding: padding,
    );
  }

  /// Returns only the size.
  Size measure(RichTextSpec spec, TextMeasurer measurer) =>
      layout(spec, measurer).size;

  // ---------------------------------------------------------------------------

  /// Truncates one line to the available content width; tokens that do not fit are shortened with an ellipsis and later tokens dropped.
  ///
  /// After its text is truncated, a token keeps its own padding and lineHeight (the line-height semantics after
  /// wrapping stay the same); when the available width cannot even fit the padding, the token is dropped outright.
  static List<_TokenMetrics> _truncateLine(
    List<_TokenMetrics> metrics,
    double maxWidth,
    String ellipsis,
    TextMeasurer measurer,
  ) {
    if (metrics.isEmpty) return metrics;
    final kept = <_TokenMetrics>[];
    var lineWidth = 0.0;
    for (final token in metrics) {
      final remaining = maxWidth - lineWidth;
      if (token.boxWidth <= remaining) {
        kept.add(token);
        lineWidth += token.boxWidth;
        continue;
      }
      final paddingH = token.span.padding.horizontal;
      final availableText = remaining - paddingH;
      if (availableText < 0) break;
      if (token.textSize.width <= availableText) {
        // The text itself fits; only the padding exceeds the constraint. Keep the token as-is (matching
        // zrender: the padding box is not shrunk).
        kept.add(token);
        break;
      }
      final text = _truncateTokenText(
        text: token.text,
        maxWidth: availableText,
        style: token.span.style,
        ellipsis: ellipsis,
        measurer: measurer,
      );
      final textSize = text.isEmpty
          ? Size.zero
          : measurer.measure(TextSpec(text: text, style: token.span.style));
      kept.add(_TokenMetrics(
        span: token.span,
        text: text,
        textSize: textSize,
        boxWidth: textSize.width + paddingH,
        boxHeight: textSize.height + token.span.padding.vertical,
        lineHeight: token.lineHeight,
      ));
      break;
    }
    return kept;
  }

  /// Single-token text truncation: binary search from the end by rune, so `prefix + ellipsis` never exceeds the width.
  ///
  /// When the ellipsis itself does not fit, no ellipsis is added (zrender `truncateText`); when not even one character
  /// fits, an empty string is returned. Splitting by rune avoids cutting a surrogate pair / emoji in half.
  static String _truncateTokenText({
    required String text,
    required double maxWidth,
    required TextStyle style,
    required String ellipsis,
    required TextMeasurer measurer,
  }) {
    if (text.isEmpty || maxWidth <= 0) return '';
    double widthOf(String value) =>
        measurer.measure(TextSpec(text: value, style: style)).width;
    if (widthOf(text) <= maxWidth) return text;
    var suffix = ellipsis;
    if (suffix.isNotEmpty && widthOf(suffix) > maxWidth) suffix = '';
    final runes = text.runes.toList(growable: false);
    var low = 0;
    var high = runes.length;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      final candidate = '${String.fromCharCodes(runes, 0, mid)}$suffix';
      if (widthOf(candidate) <= maxWidth) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return '${String.fromCharCodes(runes, 0, low)}$suffix';
  }

  RichTextTokenLayout _place(
    _TokenMetrics token,
    _RawLine line, {
    required double x,
  }) {
    final boxTop = line.top + (line.height - token.boxHeight) / 2;
    return RichTextTokenLayout(
      span: token.span,
      text: token.text,
      box: Rect.fromLTWH(x, boxTop, token.boxWidth, token.boxHeight),
      textOffset: Offset(
        x + token.span.padding.left,
        boxTop + token.span.padding.top,
      ),
      textSize: token.textSize,
    );
  }

  static TextAlign _alignOf(RichTextSpan span, RichTextSpec spec) {
    final align = span.align ?? spec.textAlign;
    // Justified alignment is not supported; start/end normalize to left/right (hand-built spans may also carry them).
    return switch (align) {
      TextAlign.center => TextAlign.center,
      TextAlign.right || TextAlign.end => TextAlign.right,
      _ => TextAlign.left,
    };
  }

  /// Splits span text into lines at line breaks; breaks spanning multiple spans merge correctly.
  ///
  /// Accepts `\n` / `\r\n` / `\r`; CRLF counts as a single break and `\r` is never left inside a token.
  static final RegExp _lineBreakPattern = RegExp(r'\r\n|\n|\r');

  static List<List<_PendingToken>> _splitLines(RichTextSpec spec) {
    final lines = <List<_PendingToken>>[<_PendingToken>[]];
    for (final span in spec.spans) {
      final segments = span.text.split(_lineBreakPattern);
      for (var i = 0; i < segments.length; i++) {
        final text = segments[i];
        final pending = _PendingToken(span, text);
        final line = lines.last;
        if (text.isNotEmpty) {
          // The empty line holder at the start of a line (plain line break / empty styled span) is replaced by the first real token,
          // matching zrender `pushTokens`' `tokens[0] = token`.
          if (line.length == 1 && line.first.text.isEmpty) {
            line[0] = pending;
          } else {
            line.add(pending);
          }
        } else if (line.isEmpty ||
            span.isLineHolder ||
            span.backgroundColor != null ||
            span.padding != EdgeInsets.zero ||
            span.lineHeight != null) {
          line.add(pending);
        }
        if (i < segments.length - 1) {
          lines.add(<_PendingToken>[]);
        }
      }
    }
    return lines;
  }
}

class _PendingToken {
  const _PendingToken(this.span, this.text);

  final RichTextSpan span;
  final String text;
}

class _TokenMetrics {
  const _TokenMetrics({
    required this.span,
    required this.text,
    required this.textSize,
    required this.boxWidth,
    required this.boxHeight,
    required this.lineHeight,
  });

  final RichTextSpan span;
  final String text;
  final Size textSize;
  final double boxWidth;
  final double boxHeight;
  final double lineHeight;
}

class _RawLine {
  const _RawLine({
    required this.metrics,
    required this.width,
    required this.height,
    required this.top,
  });

  final List<_TokenMetrics> metrics;
  final double width;
  final double height;
  final double top;
}

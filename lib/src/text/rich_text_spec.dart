import 'dart:ui' show Color, TextAlign;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart' show BorderRadius, EdgeInsets, TextStyle;

/// One "styled span" in rich text.
///
/// Corresponds to one key of ECharts `rich`, and to `{styleName|text}` in a formatter.
/// The text may contain `\n`; the layout phase splits it into multiple tokens at line breaks.
///
/// **Invariant**: [style] is already the final style after merging "base style + rich overrides",
/// so the layout phase does no second inheritance; [lineHeight] is a pixel value (not a multiple of [TextStyle.height]),
/// matching ECharts' `rich.lineHeight` semantics.
class RichTextSpan {
  const RichTextSpan({
    required this.text,
    required this.style,
    this.lineHeight,
    this.padding = EdgeInsets.zero,
    this.backgroundColor,
    this.borderRadius = BorderRadius.zero,
    this.align,
    this.isLineHolder = false,
  });

  /// This span's text; may contain `\n`.
  final String text;

  /// Final text style (base label style + rich overrides).
  final TextStyle style;

  /// Line height (px); null falls back to [RichTextSpec.lineHeight], then to the content height.
  final double? lineHeight;

  /// In-span padding; contributes to the span box size without changing the text itself.
  final EdgeInsets padding;

  /// Span background color; null means transparent. Background images are out of scope.
  final Color? backgroundColor;

  /// Span background corner radius; only applies to [backgroundColor].
  final BorderRadius borderRadius;

  /// In-span alignment; null means [RichTextSpec.textAlign] is used.
  ///
  /// Matching ECharts: tokens on the same line align left for left, right for right, and center for center;
  /// a line's available width is the widest line of the whole rich-text block.
  final TextAlign? align;

  /// Whether it comes from an explicit `{style|text}` marker.
  ///
  /// An explicit span with empty text is still kept as a zero-width token (zrender's line holder), for background /
  /// line height / empty-line placeholders; empty spans from plain line breaks are only kept at the start of a line.
  final bool isLineHolder;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RichTextSpan &&
        other.text == text &&
        other.style == style &&
        other.lineHeight == lineHeight &&
        other.padding == padding &&
        other.backgroundColor == backgroundColor &&
        other.borderRadius == borderRadius &&
        other.align == align &&
        other.isLineHolder == isLineHolder;
  }

  @override
  int get hashCode => Object.hash(
        text,
        style,
        lineHeight,
        padding,
        backgroundColor,
        borderRadius,
        align,
        isLineHolder,
      );
}

/// The complete input for one rich-text paint / measurement.
///
/// Coexists with [TextSpec] without replacing it: labels without `rich` keep using [TextSpec],
/// so the size and painting of the existing plain-text path stay exactly the same.
class RichTextSpec {
  RichTextSpec({
    required List<RichTextSpan> spans,
    required this.baseStyle,
    this.lineHeight,
    this.textAlign = TextAlign.left,
    this.padding = EdgeInsets.zero,
    this.backgroundColor,
    this.borderRadius = BorderRadius.zero,
    this.maxWidth,
    this.ellipsis = defaultEllipsis,
  }) : spans = List<RichTextSpan>.unmodifiable(spans);

  /// Default ellipsis for zrender `truncateText`.
  static const String defaultEllipsis = '...';

  /// Styled spans in paint order; defensively copied at construction, so external changes to the source list do not affect this object.
  final List<RichTextSpan> spans;

  /// Base style; only used as the empty-line height fallback (each span already carries its final style).
  final TextStyle baseStyle;

  /// Block default line height (px); a span's own [RichTextSpan.lineHeight] takes precedence.
  final double? lineHeight;

  /// Block default alignment; a span's [RichTextSpan.align] takes precedence.
  final TextAlign textAlign;

  /// Block padding (corresponding to `label.padding`); contributes to the outer-box background size.
  final EdgeInsets padding;

  /// Block background color (corresponding to `label.backgroundColor`).
  final Color? backgroundColor;

  /// Block background corner radius (corresponding to `label.borderRadius`).
  final BorderRadius borderRadius;

  /// Maximum outer-box width (**including** [padding]); null means unconstrained.
  ///
  /// Once set, `RichTextMeasurer` truncates line by line during layout: when a token does not fit, its text is
  /// shortened from the end and [ellipsis] is appended (zrender `parseText`'s `truncate` semantics).
  /// Set it only when the caller has confirmed truncation is wanted; unconstrained rich text keeps its full text.
  final double? maxWidth;

  /// Truncation ellipsis; an empty string means truncate without appending anything.
  final String ellipsis;

  /// Copies this spec with a width constraint (truncation uses [ellipsis]).
  ///
  /// Only for "truncate during layout": the spans' original text is unchanged; only the tokens of `RichTextLayout`
  /// carry the truncated text.
  RichTextSpec constrained(double maxWidth) => RichTextSpec(
        spans: spans,
        baseStyle: baseStyle,
        lineHeight: lineHeight,
        textAlign: textAlign,
        padding: padding,
        backgroundColor: backgroundColor,
        borderRadius: borderRadius,
        maxWidth: maxWidth,
        ellipsis: ellipsis,
      );

  /// Whether there is nothing drawable (no spans, or all spans empty with no background/padding).
  bool get isEmpty {
    if (spans.isEmpty) return true;
    final hasText = spans.any((span) => span.text.isNotEmpty);
    final hasBox = backgroundColor != null ||
        padding != EdgeInsets.zero ||
        spans.any((span) =>
            span.backgroundColor != null || span.padding != EdgeInsets.zero);
    return !hasText && !hasBox;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RichTextSpec &&
        listEquals(other.spans, spans) &&
        other.baseStyle == baseStyle &&
        other.lineHeight == lineHeight &&
        other.textAlign == textAlign &&
        other.padding == padding &&
        other.backgroundColor == backgroundColor &&
        other.borderRadius == borderRadius &&
        other.maxWidth == maxWidth &&
        other.ellipsis == ellipsis;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(spans),
        baseStyle,
        lineHeight,
        textAlign,
        padding,
        backgroundColor,
        borderRadius,
        maxWidth,
        ellipsis,
      );

  @override
  String toString() => 'RichTextSpec(spans: ${spans.length}, '
      'textAlign: $textAlign, lineHeight: $lineHeight, '
      'maxWidth: $maxWidth)';
}

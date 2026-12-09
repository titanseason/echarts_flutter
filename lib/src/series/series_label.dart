import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect, Size, TextAlign;

import 'package:flutter/painting.dart' show TextOverflow, TextStyle;
import 'package:flutter/rendering.dart' show Matrix4;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/category_scale.dart' show CategoryScale;
import '../render/element.dart' show Element;
import '../render/rich_text_element.dart';
import '../render/text_element.dart';
import '../text/rich_text_parser.dart';
import '../text/rich_text_spec.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show parseColor;

/// The parsing rule for `label.color: 'inherit'`.
///
/// ECharts' `'inherit'` is not a cross-series unified "take the host color": attached labels
/// are decided by zrender `textConfig.outsideFill` / `getInsideTextFill`, funnel is
/// standalone text (outside reads the layer color, inside still goes by fill contrast), and heatmap passes no
/// `inheritColor` (equivalent to default colors by position). See each series call site's explicit choice.
enum LabelInheritPolicy {
  /// Take the attached host color directly: bar / line / scatter / pie / chord / markPoint.
  host,

  /// Outside takes the host layer color, inside takes the host fill's automatic contrast color: funnel.
  outsideHost,

  /// Do not inherit the host; use default colors by position (outside `#333/#CCC`, inside contrast):
  /// heatmap.
  position,
}

/// The shared builder for series data labels.
///
/// Reference implementation: `.refs/echarts/src/label/labelStyle.ts` (`setLabelStyle`'s
/// `position` → `align` / `verticalAlign` + `labelDistance` conversion).
///
/// **Invariants**
/// - Text sizes always come from [TextMeasurer]; this class never estimates character width / line height itself;
/// - [build] only handles "measure + position", and the returned [TextElement] can join the primitive tree directly;
///   whether `update()` is called is handled uniformly by the upper layer (`TextElement` measures on demand);
/// - unknown `position` falls back to `top` (most series' ECharts default position) without throwing;
/// - when `label.rich` exists, take [RichTextElement]; without `rich`, keep the plain-text
///   [TextElement]'s existing behavior (size, position, hit testing fully unchanged).
class SeriesLabel {
  const SeriesLabel._();

  static const double defaultDistance = 5;

  /// zrender `config.ts`'s DARK_LABEL_COLOR.
  static const Color darkLabelColor = Color(0xFF333333);

  /// zrender `config.ts`'s LIGHT_LABEL_COLOR.
  static const Color lightLabelColor = Color(0xFFCCCCCC);

  /// zrender `config.ts`'s LIGHTER_LABEL_COLOR.
  static const Color lighterLabelColor = Color(0xFFEEEEEE);

  /// `label.color: 'inherit'`: the label follows the host shape's color.
  static const String inheritColorValue = 'inherit';

  /// Generates a positioned text primitive; [anchor] is the data point's pixel coordinates.
  ///
  /// [position] uses ECharts' label position semantics:
  /// - `top`: the text's **bottom edge** sits at `anchor.dy - gap`;
  /// - `bottom`: the text's **top edge** sits at `anchor.dy + gap`;
  /// - `left`: the text's right edge sits at `anchor.dx - gap`;
  /// - `right`: the text's left edge sits at `anchor.dx + gap`;
  /// - `inside` / `center`: the text center coincides with [anchor] ([gap] ignored).
  ///
  /// Horizontally, [align] decides further: left / center / right place the block's left edge / center /
  /// right edge on the baseX above (ECharts `updateInnerText`'s `align` rule).
  /// [verticalAlign] likewise controls vertical anchoring; unconfigured, it follows [position]'s default.
  /// [rotate] is an ECharts angle (degrees, counterclockwise positive), rotating around the position anchor.
  static TextElement build({
    required String text,
    required Offset anchor,
    required String position,
    required TextStyle style,
    required TextMeasurer measurer,
    double gap = defaultDistance,
    TextAlign? align,
    String? verticalAlign,
    double rotate = 0,
    Offset offset = Offset.zero,
    double? maxWidth,
    TextOverflow overflow = TextOverflow.clip,
  }) {
    final spec = TextSpec(
      text: text,
      style: style,
      maxWidth: maxWidth,
      overflow: overflow,
    );
    final size = measurer.measure(spec);
    final element = TextElement(
      measurer: measurer,
      spec: spec,
      offset: offsetFor(
        position: position,
        anchor: anchor,
        size: size,
        gap: gap,
        align: align,
        verticalAlign: verticalAlign,
        offset: offset,
      ),
    );
    rotateElement(element, rotate, pivotFor(position, anchor, gap));
    return element;
  }

  /// Generates a positioned rich-text primitive; sizes and token positions come from [RichTextElement]'s layout.
  static RichTextElement buildRich({
    required RichTextSpec spec,
    required Offset anchor,
    required String position,
    required TextMeasurer measurer,
    double gap = defaultDistance,
    TextAlign? align,
    String? verticalAlign,
    double rotate = 0,
    Offset offset = Offset.zero,
  }) {
    final element = RichTextElement(measurer: measurer, spec: spec);
    element.offset = offsetFor(
      position: position,
      anchor: anchor,
      size: element.layout.size,
      gap: gap,
      align: align ?? fallbackTextAlignForPosition(position),
      verticalAlign: verticalAlign,
      offset: offset,
    );
    rotateElement(element, rotate, pivotFor(position, anchor, gap));
    return element;
  }

  /// Generates a label by the `label` option: with `rich`, take rich text, otherwise keep plain text.
  ///
  /// [label] can be a series-level `label`, or the same-shaped Map parsed by pie and others.
  /// [fallbackAlign] takes effect when `label.align` is missing; when not explicitly passed, derive it by
  /// [position] (ECharts' label alignment defaults).
  /// [alignOverride] forcibly overrides `label.align` (used for pie outside left/right alignment).
  /// [gap] defaults to `label.distance`, then falls back to [defaultDistance].
  /// [hostColor] is the label's shape (bar / sector / symbol / polyline / cell) color:
  /// - with `label.color: 'inherit'`, used as the label foreground color ([inheritPolicy] can override);
  /// - without an explicit color and `position` inside, automatically pick a contrast color by zrender
  ///   `Path#getInsideTextFill`'s luminance rule.
  ///
  /// [contrastHostColor] is only for inside auto-contrast; defaults back to [hostColor].
  /// They are separate because line labels attach to symbols: inside contrast reads the symbol
  /// fill color (the default emptyCircle is white), while `'inherit'` still takes the polyline / data item color.
  ///
  /// [fallbackColor] is used directly as the label color when `label.color` is missing (chord node color),
  /// no longer going through the outside / inside default strategy.
  ///
  /// [isDark] decides outside labels' default color (light `#333333` / dark `#CCCCCC`).
  /// [standalone] means the label is standalone text (funnel); in dark mode it keeps the theme global text color
  /// (`#CBCBCE`) and does not join attached labels' auto-contrast.
  /// With [autoContrast] `false`, [hostColor] is only used for `'inherit'`, without deriving inside contrast colors
  /// (pie's outer / center label positions are pseudo-inside).
  static Element buildWithRich({
    required Map<String, dynamic>? label,
    required String text,
    required Offset anchor,
    required String position,
    required TextStyle style,
    required TextMeasurer measurer,
    double? gap,
    TextAlign? fallbackAlign,
    TextAlign? alignOverride,
    Color? hostColor,
    Color? contrastHostColor,
    Color? fallbackColor,
    LabelInheritPolicy inheritPolicy = LabelInheritPolicy.host,
    bool isDark = false,
    bool standalone = false,
    bool autoContrast = true,
    double? rotateOverride,
    Offset? offset,
  }) {
    final resolvedAlign = alignOverride ??
        RichTextParser.parseTextAlign(label?['align']) ??
        fallbackAlign ??
        fallbackTextAlignForPosition(position);
    final resolvedGap = gap ?? distanceOfLabel(label);
    final resolvedOffset = offset ?? offsetOfLabel(label);
    final resolvedVerticalAlign = verticalAlignOfLabel(label);
    final resolvedStyle = resolveLabelStyle(
      label: label,
      position: position,
      style: style,
      hostColor: hostColor,
      contrastHostColor: contrastHostColor,
      fallbackColor: fallbackColor,
      inheritPolicy: inheritPolicy,
      isDark: isDark,
      standalone: standalone,
      autoContrast: autoContrast,
    );
    final rotation = rotateOverride ?? rotateOfLabel(label);
    final truncateWidth = truncationWidthOfLabel(label);
    final rich = richSpecOfLabel(
      label,
      text,
      resolvedStyle,
      fallbackAlign: resolvedAlign,
      alignOverride: alignOverride,
    );
    if (rich != null) {
      return buildRich(
        spec: rich,
        anchor: anchor,
        position: position,
        measurer: measurer,
        gap: resolvedGap,
        align: resolvedAlign,
        verticalAlign: resolvedVerticalAlign,
        rotate: rotation,
        offset: resolvedOffset,
      );
    }
    return build(
      text: isTruncateOverflow(label) && truncateWidth != null
          ? truncatePlainText(
              text: text,
              style: resolvedStyle,
              measurer: measurer,
              maxWidth: truncateWidth,
            )
          : text,
      anchor: anchor,
      position: position,
      style: resolvedStyle,
      measurer: measurer,
      gap: resolvedGap,
      align: resolvedAlign,
      verticalAlign: resolvedVerticalAlign,
      rotate: rotation,
      offset: resolvedOffset,
      maxWidth: truncateWidth,
      overflow: TextOverflow.clip,
    );
  }

  /// Label `rotate` (degrees, ECharts positive angles are counterclockwise); illegal / missing returns 0.
  static double rotateOfLabel(Map<String, dynamic>? label) {
    final value = _asDouble(label?['rotate']);
    if (value == null || !value.isFinite) return 0;
    return value;
  }

  /// Label `verticalAlign`: `top` / `middle` / `bottom`; unconfigured returns null.
  static String? verticalAlignOfLabel(Map<String, dynamic>? label) {
    final value = label?['verticalAlign'];
    if (value is! String) return null;
    return switch (value.trim().toLowerCase()) {
      'top' || 'start' => 'top',
      'middle' || 'center' => 'middle',
      'bottom' || 'end' => 'bottom',
      _ => null,
    };
  }

  /// Whether the position belongs to ECharts' "inside the shape" labels.
  ///
  /// zrender `Element#updateInnerText` judges with `position.indexOf('inside') >= 0`;
  /// `center` / `middle` are the equivalent semantics this implementation uses for pie / polar.
  static bool isInsidePosition(String position) {
    final normalized = position.trim().toLowerCase();
    return normalized.contains('inside') ||
        normalized == 'center' ||
        normalized == 'middle' ||
        normalized == 'inner';
  }

  /// zrender `Path#getInsideTextFill`: picks a contrast color in three bands by fill luminance.
  ///
  /// `lum = 0.299*r + 0.587*g + 0.114*b` (0..1, translucent colors decayed by alpha):
  /// - `> 0.5` → [#darkLabelColor] (dark text)
  /// - `> 0.2` → [#lighterLabelColor] (near white)
  /// - otherwise → [#lightLabelColor] (light gray)
  static Color insideLabelColor(Color background) {
    final alpha = background.alpha / 255.0;
    final lum = (0.299 * background.red +
            0.587 * background.green +
            0.114 * background.blue) /
        255.0;
    final effective = lum * alpha;
    if (effective > 0.5) return darkLabelColor;
    if (effective > 0.2) return lighterLabelColor;
    return lightLabelColor;
  }

  /// Outside labels' default color: light `#333333`, dark `#CCCCCC`.
  ///
  /// Matches zrender `Element#getOutsideFill`: attached labels' outside text does not read the theme
  /// `textStyle.color`, but fixedly takes `DARK_LABEL_COLOR` / `LIGHT_LABEL_COLOR`.
  static Color outsideLabelColor({required bool isDark}) =>
      isDark ? lightLabelColor : darkLabelColor;

  /// Whether `label.color` is `'inherit'` (case-insensitive).
  static bool isInheritColor(Object? value) =>
      value is String && value.trim().toLowerCase() == inheritColorValue;

  /// Uniformly parses the label foreground color (explicit color > inherit strategy > position default).
  ///
  /// - An explicit `label.color` wins first;
  /// - `'inherit'` parses by [inheritPolicy] (default takes [hostColor]);
  /// - [fallbackColor] takes effect when the color is missing (chord node color);
  /// - with no explicit color and inside + [contrastHostColor]: contrast in three bands by [insideLabelColor];
  ///   the contrast host and the inherit host can be two colors (line symbol
  ///   fill vs polyline color);
  /// - [standalone] (funnel) in dark mode: keep the base style color (the theme global `#CBCBCE`),
  ///   not joining attached contrast;
  /// - other outside: light `#333333` / dark `#CCCCCC`.
  static TextStyle resolveLabelStyle({
    required Map<String, dynamic>? label,
    required String position,
    required TextStyle style,
    Color? hostColor,
    Color? contrastHostColor,
    Color? fallbackColor,
    LabelInheritPolicy inheritPolicy = LabelInheritPolicy.host,
    bool isDark = false,
    bool standalone = false,
    bool autoContrast = true,
  }) {
    final inside = isInsidePosition(position);
    final contrastHost = contrastHostColor ?? hostColor;
    final rawColor = label?['color'];
    if (isInheritColor(rawColor)) {
      switch (inheritPolicy) {
        case LabelInheritPolicy.host:
          if (hostColor != null) return style.copyWith(color: hostColor);
          // With no host to inherit from, fall back to the plain outside rule (dark standalone uses the theme color).
          if (standalone && isDark && style.color != null) return style;
          return style.copyWith(color: outsideLabelColor(isDark: isDark));
        case LabelInheritPolicy.outsideHost:
          // funnel labels are standalone text: in dark mode, outside / inside
          // both keep the theme global text color, not joining attached auto-contrast.
          if (standalone && isDark && style.color != null) return style;
          if (inside && contrastHost != null) {
            return style.copyWith(color: insideLabelColor(contrastHost));
          }
          if (hostColor != null) return style.copyWith(color: hostColor);
          if (standalone && isDark && style.color != null) return style;
          return style.copyWith(color: outsideLabelColor(isDark: isDark));
        case LabelInheritPolicy.position:
          // heatmap passes no inheritColor to labels: 'inherit' is equivalent to unconfigured,
          // continuing with the position default strategy below.
          break;
      }
    }
    final explicit = parseColor(rawColor);
    if (explicit != null) return style.copyWith(color: explicit);
    if (fallbackColor != null) return style.copyWith(color: fallbackColor);
    if (autoContrast &&
        inside &&
        contrastHost != null &&
        (!standalone || !isDark)) {
      return style.copyWith(color: insideLabelColor(contrastHost));
    }
    if (standalone && isDark && style.color != null) return style;
    return style.copyWith(color: outsideLabelColor(isDark: isDark));
  }

  /// Parses the label color by the unified strategy; [background] is only for inside auto-contrast.
  ///
  /// Kept as a lightweight wrapper of [resolveLabelStyle], for old call sites with only light-color semantics.
  static TextStyle autoContrastStyle({
    required Map<String, dynamic>? label,
    required String position,
    required TextStyle style,
    Color? background,
  }) =>
      resolveLabelStyle(
        label: label,
        position: position,
        style: style,
        hostColor: background,
      );

  /// `label.width` (px); unconfigured / illegal / non-positive returns `null`.
  static double? truncationWidthOfLabel(Map<String, dynamic>? label) {
    final value = _asDouble(label?['width']);
    if (value == null || !value.isFinite || value <= 0) return null;
    return value;
  }

  /// Returns true when `label.overflow: 'truncate'`; other values count as no truncation.
  static bool isTruncateOverflow(Map<String, dynamic>? label) {
    final value = label?['overflow'];
    return value is String && value.trim().toLowerCase() == 'truncate';
  }

  /// Truncates plain text line by line by available width and appends `...` (zrender `truncateText` rule).
  ///
  /// `label.rich` does not go through this method: rich-text truncation completes in `RichTextMeasurer`'s layout phase
  /// (`RichTextSpec.maxWidth`).
  static String truncatePlainText({
    required String text,
    required TextStyle style,
    required TextMeasurer measurer,
    required double maxWidth,
  }) {
    if (text.isEmpty || !maxWidth.isFinite || maxWidth <= 0) return text;
    const ellipsis = '...';
    final ellipsisWidth =
        measurer.measure(TextSpec(text: ellipsis, style: style)).width;
    final lines = text.split('\n');
    final result = <String>[];
    for (final line in lines) {
      if (line.isEmpty ||
          measurer.measure(TextSpec(text: line, style: style)).width <=
              maxWidth) {
        result.add(line);
        continue;
      }
      // When even the ellipsis does not fit, zrender drops that line's text directly.
      if (ellipsisWidth > maxWidth) {
        result.add('');
        continue;
      }
      var low = 0;
      var high = line.length;
      while (low < high) {
        final mid = (low + high + 1) >> 1;
        final candidate = '${line.substring(0, mid)}$ellipsis';
        if (measurer.measure(TextSpec(text: candidate, style: style)).width <=
            maxWidth) {
          low = mid;
        } else {
          high = mid - 1;
        }
      }
      result.add('${line.substring(0, low)}$ellipsis');
    }
    return result.join('\n');
  }

  /// `label.distance` (px); default 5 (ECharts `labelStyle.ts`).
  static double distanceOfLabel(Map<String, dynamic>? label) {
    final value = _asDouble(label?['distance']);
    if (value == null || !value.isFinite || value < 0) {
      return defaultDistance;
    }
    return value;
  }

  /// `label.offset`: a number → x only, `[x, y]` → two-dimensional pixel offset.
  static Offset offsetOfLabel(Map<String, dynamic>? label) {
    final value = label?['offset'];
    if (value is num) {
      return Offset(value.toDouble(), 0);
    }
    if (value is List && value.isNotEmpty) {
      final x = _asDouble(value[0]) ?? 0.0;
      final y = value.length > 1 ? _asDouble(value[1]) ?? 0.0 : 0.0;
      return Offset(x, y);
    }
    final single = _asDouble(value);
    return Offset(single ?? 0, 0);
  }

  /// When `label.align` is missing, derive the alignment from the label position.
  ///
  /// Consistent with ECharts' `labelStyle.ts` / zrender text default alignment:
  /// - `top` / `bottom` / `inside` / `center` / `outside` → centered;
  /// - `left` / `insideRight` → text left of the anchor, right-aligned;
  /// - `right` / `insideLeft` → text right of the anchor, left-aligned.
  ///
  /// Pie outside labels are first normalized by sector direction into `left` / `right` / `top` / `bottom`,
  /// so the same applies.
  static TextAlign fallbackTextAlignForPosition(String position) {
    return switch (position.trim().toLowerCase()) {
      'left' ||
      'insideright' ||
      'insidetopright' ||
      'insidebottomright' =>
        TextAlign.right,
      'right' ||
      'insideleft' ||
      'insidetopleft' ||
      'insidebottomleft' =>
        TextAlign.left,
      _ => TextAlign.center,
    };
  }

  /// Builds a rich-text spec from `label.rich`; returns null without `rich` (falling back to plain text).
  ///
  /// An empty Map `rich: {}` still enters the rich-text path (ECharts goes through
  /// `updateInnerText` whenever rich is declared), only with all style segments falling back to the base style.
  /// [fallbackAlign] is only used when `label.align` is missing; [alignOverride] has the highest priority.
  static RichTextSpec? richSpecOfLabel(
    Map<String, dynamic>? label,
    String text,
    TextStyle baseStyle, {
    TextAlign? fallbackAlign,
    TextAlign? alignOverride,
  }) {
    final rich = _asMap(label?['rich']);
    if (rich == null) return null;
    final padding = RichTextParser.parsePadding(label?['padding']);
    // ECharts' `label.width` is the content width (`style.width`, excluding padding),
    // and the rich-text outer box constraint is `width + padding.horizontal`. Only an explicit
    // `overflow:'truncate'` truncates; without overflow, keep the full text (width is not used
    // as a fixed box width).
    final width = truncationWidthOfLabel(label);
    final truncate = width != null && isTruncateOverflow(label);
    return RichTextParser.parse(
      text: text,
      baseStyle: baseStyle,
      rich: rich,
      lineHeight: _asDouble(label?['lineHeight']),
      textAlign: alignOverride ??
          RichTextParser.parseTextAlign(label?['align']) ??
          fallbackAlign,
      padding: padding,
      backgroundColor:
          RichTextParser.parseBackground(label?['backgroundColor']),
      borderRadius: RichTextParser.parseBorderRadius(label?['borderRadius']),
      maxWidth: truncate ? width + padding.horizontal : null,
      ellipsis: _ellipsisOfLabel(label),
    );
  }

  /// `label.ellipsis` (ECharts default `'...'`); an empty string means truncate without appending characters.
  static String _ellipsisOfLabel(Map<String, dynamic>? label) {
    final value = label?['ellipsis'];
    return value is String ? value : RichTextSpec.defaultEllipsis;
  }

  /// Position → text top-left corner. Only reads measurement results, making no font metric assumptions.
  ///
  /// [align] decides the block's horizontal anchoring: left / center / right place the block's left edge / center /
  /// right edge on the baseX for the position; default follows [fallbackTextAlignForPosition].
  /// [verticalAlign] likewise controls vertical anchoring; default follows the position (top uses bottom,
  /// bottom uses top, insideBottom uses bottom…).
  /// [offset] is `label.offset`'s pixel shift, overlaid last.
  static Offset offsetFor({
    required String position,
    required Offset anchor,
    required Size size,
    double gap = defaultDistance,
    TextAlign? align,
    String? verticalAlign,
    Offset offset = Offset.zero,
  }) =>
      _offsetFor(
        position,
        anchor,
        size,
        gap,
        align ?? fallbackTextAlignForPosition(position),
        verticalAlign,
        offset,
      );

  static Offset _offsetFor(
    String position,
    Offset anchor,
    Size size,
    double gap,
    TextAlign align,
    String? verticalAlign,
    Offset offset,
  ) {
    final normalized = position.trim().toLowerCase();
    final (double baseX, double baseY, double defaultVertical) =
        switch (normalized) {
      'bottom' => (anchor.dx, anchor.dy + gap, 0.0),
      'left' => (anchor.dx - gap, anchor.dy, 0.5),
      'right' => (anchor.dx + gap, anchor.dy, 0.5),
      'insidetop' => (anchor.dx, anchor.dy + gap, 0.0),
      'insidebottom' => (anchor.dx, anchor.dy - gap, 1.0),
      'insideleft' => (anchor.dx + gap, anchor.dy, 0.5),
      'insideright' => (anchor.dx - gap, anchor.dy, 0.5),
      'insidetopleft' => (anchor.dx + gap, anchor.dy + gap, 0.0),
      'insidetopright' => (anchor.dx - gap, anchor.dy + gap, 0.0),
      'insidebottomleft' => (anchor.dx + gap, anchor.dy - gap, 1.0),
      'insidebottomright' => (anchor.dx - gap, anchor.dy - gap, 1.0),
      'inside' || 'center' || 'middle' => (anchor.dx, anchor.dy, 0.5),
      // Unknown positions match ECharts' default label position: landing above the data point.
      _ => (anchor.dx, anchor.dy - gap, 1.0),
    };
    final horizontalFactor = switch (align) {
      TextAlign.center => 0.5,
      TextAlign.right || TextAlign.end => 1.0,
      _ => 0.0,
    };
    final verticalFactor = switch (verticalAlign) {
      'top' => 0.0,
      'middle' => 0.5,
      'bottom' => 1.0,
      _ => defaultVertical,
    };
    return Offset(
      baseX - size.width * horizontalFactor + offset.dx,
      baseY - size.height * verticalFactor + offset.dy,
    );
  }

  /// The ECharts/zrender text rotation anchor (`calculateTextPosition`'s x/y).
  ///
  /// Rotation pivots on that point: inside / center it is exactly the text center; top / bottom it is the
  /// text edge midpoint. Consistent with zrender placing text at the layoutRect's `position` point and then rotating.
  static Offset pivotFor(String position, Offset anchor, double gap) {
    final normalized = position.trim().toLowerCase();
    return switch (normalized) {
      'bottom' || 'insidetop' => Offset(anchor.dx, anchor.dy + gap),
      'left' || 'insideright' => Offset(anchor.dx - gap, anchor.dy),
      'right' || 'insideleft' => Offset(anchor.dx + gap, anchor.dy),
      'insidetopleft' => Offset(anchor.dx + gap, anchor.dy + gap),
      'insidetopright' => Offset(anchor.dx - gap, anchor.dy + gap),
      'insidebottomleft' => Offset(anchor.dx + gap, anchor.dy - gap),
      'insidebottomright' => Offset(anchor.dx - gap, anchor.dy - gap),
      'inside' || 'center' || 'middle' => anchor,
      _ => Offset(anchor.dx, anchor.dy - gap),
    };
  }

  /// Rotates the primitive around [pivot]; ECharts positive angles are counterclockwise, while Flutter `rotateZ` positive angles
  /// are clockwise in y-downward screen coordinates, so the sign must be negated.
  static void rotateElement(Element element, double degrees, Offset pivot) {
    if (!degrees.isFinite || degrees.abs() < 1e-9) return;
    final radians = degrees * math.pi / 180;
    element.transform = Matrix4.identity()
      ..translate(pivot.dx, pivot.dy)
      ..rotateZ(-radians)
      ..translate(-pivot.dx, -pivot.dy);
  }

  /// Clamps a positioned label back into [bounds], returning the actual shift (zero when unmoved).
  ///
  /// This is the pie outside labels' base clamp: ECharts' `avoidLabelOverlap` does full
  /// pushing, while here it only guarantees the text does not leave the canvas; the caller adjusts leader lines by the returned shift.
  static Offset clampInto(
    Element label,
    Rect bounds, {
    double margin = 0,
  }) {
    final rect = switch (label) {
      TextElement e => e.boundingRect,
      RichTextElement e => e.boundingRect,
      _ => null,
    };
    if (rect == null) return Offset.zero;
    var dx = 0.0;
    var dy = 0.0;
    if (rect.left < bounds.left + margin) {
      dx = bounds.left + margin - rect.left;
    } else if (rect.right > bounds.right - margin) {
      dx = bounds.right - margin - rect.right;
    }
    if (rect.top < bounds.top + margin) {
      dy = bounds.top + margin - rect.top;
    } else if (rect.bottom > bounds.bottom - margin) {
      dy = bounds.bottom - margin - rect.bottom;
    }
    final shift = Offset(dx, dy);
    if (shift != Offset.zero) {
      switch (label) {
        case TextElement e:
          e.offset += shift;
        case RichTextElement e:
          e.offset += shift;
      }
    }
    return shift;
  }

  /// Replaces placeholders per the ECharts label template.
  ///
  /// Supports `{a}` series name, `{b}` data name, `{c}` value (arrays joined by commas), `{d}` percentage.
  /// **`{d}` is only replaced when [percent] is non-empty**: non-pie charts have no percent, so the marker stays literal
  /// (matching ECharts `formatTpl`, which only replaces variables present in `$vars`).
  static String format(
    String template, {
    String? seriesName,
    String? name,
    Object? value,
    num? percent,
  }) {
    var result = template
        .replaceAll('{a}', seriesName ?? '')
        .replaceAll('{b}', name ?? '')
        .replaceAll('{c}', value == null ? '' : formatValue(value));
    if (percent != null) {
      result = result.replaceAll('{d}', formatNumber(percent));
    }
    return result;
  }

  /// Label value → text: numbers go through [formatNumber], arrays join by comma (ECharts `{c}`).
  static String formatValue(Object value) {
    if (value is num) return formatNumber(value);
    if (value is List) {
      return value
          .map((item) => item is num ? formatNumber(item) : '$item')
          .join(',');
    }
    return '$value';
  }

  /// Number → label text: integer values without `.0`, others by `toString` (same as ECharts).
  ///
  /// Exposed separately so markLine / markPoint share the same rule as series labels,
  /// avoiding "50" and "50.0" appearing on the same chart.
  static String formatNumber(num value) {
    if (value is int) return value.toString();
    if (value is double) {
      if (value.isNaN || value.isInfinite) return value.toString();
      if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    }
    return value.toString();
  }

  // ---------------------------------------------------------------------------
  // Cartesian series' `label` wiring (line / bar / scatter)
  // ---------------------------------------------------------------------------

  /// Whether to show data labels: only drawn with an explicit `label.show: true`.
  ///
  /// ECharts' line / bar / scatter **do not show** value labels by default (the opposite of pie / funnel),
  /// so an explicit enable is required here; unconfigured stays silent, producing no text primitive.
  /// Passing [dataIndex] reads the data-item-level `label` override (`label.show: false` can switch off a single point).
  static bool isShown(SeriesContext context, {int? dataIndex}) =>
      labelOptionOf(context, dataIndex)?['show'] == true;

  /// Series-level `label` overlaid with data-item-level `label` (the latter wins).
  ///
  /// ECharts' labelModel takes `getModel('label')` per data item, and the data item's
  /// `position` / `show` / `formatter` / font fields all override the series defaults.
  static Map<String, dynamic>? labelOptionOf(
    SeriesContext context, [
    int? dataIndex,
  ]) {
    final base = _asMap(context.model.raw['label']);
    if (dataIndex == null) return base;
    if (dataIndex < 0 || dataIndex >= context.model.data.length) return base;
    final item = context.model.data[dataIndex];
    if (item is! Map) return base;
    final itemLabel = _asMap(item['label']);
    if (itemLabel == null) return base;
    return <String, dynamic>{...?base, ...itemLabel};
  }

  /// The label base style: theme text style + `label`'s font fields.
  ///
  /// **No longer** falling back to `itemStyle.color` / series `color`: ECharts' label color
  /// is decided by the position strategy (outside `#333` / `#ccc`, attached inside auto-contrast,
  /// explicit `label.color` highest priority), see [resolveLabelStyle].
  static TextStyle styleOf(SeriesContext context, {int? dataIndex}) {
    final label = labelOptionOf(context, dataIndex);
    return applyLabelStyle(context.resolved.textStyle, label);
  }

  /// Overlays `label`'s text fields onto [base].
  ///
  /// Pie and other series reuse the same rule, avoiding the "line inherits fontWeight, pie does not" deviation.
  static TextStyle applyLabelStyle(
    TextStyle base,
    Map<String, dynamic>? label,
  ) {
    return base.copyWith(
      color: parseColor(label?['color']) ?? base.color,
      fontSize:
          RichTextParser.parseFontSize(label?['fontSize']) ?? base.fontSize,
      fontWeight: RichTextParser.parseFontWeight(label?['fontWeight']) ??
          base.fontWeight,
      fontStyle:
          RichTextParser.parseFontStyle(label?['fontStyle']) ?? base.fontStyle,
      fontFamily: RichTextParser.parseFontFamily(label?['fontFamily']) ??
          base.fontFamily,
    );
  }

  /// The label position; unconfigured or illegal falls back to [fallback].
  static String positionOf(
    SeriesContext context, {
    String fallback = 'top',
    int? dataIndex,
  }) {
    final position = labelOptionOf(context, dataIndex)?['position'];
    if (position is! String) return fallback;
    final text = position.trim();
    return text.isEmpty ? fallback : text;
  }

  /// Label text: `label.formatter` templates win, otherwise the main value.
  ///
  /// [value] lets the caller override the main value: polar `[radius, angle]`'s main dimension is
  /// the radius (see [SeriesModel.polarValues]), unlike cartesian series' `valueIndex == 1`.
  /// `{b}` takes the data item's `name` (Map shape); without a name, fall back to the category axis's same-index
  /// category name, matching ECharts' "on a category axis, `{b}` is the category name".
  /// `{c}` takes the original data value: multi-component values like `[x, y]` join by comma.
  static String textOf(SeriesContext context, int dataIndex, {num? value}) {
    final model = context.model;
    final resolved = value ?? model.valueAt(dataIndex);
    final formatter = labelOptionOf(context, dataIndex)?['formatter'];
    if (formatter is String && formatter.isNotEmpty) {
      return format(
        formatter,
        seriesName: model.name,
        name: nameAt(context, dataIndex),
        value: value ?? labelValueAt(context, dataIndex),
      );
    }
    return resolved == null ? '' : formatNumber(resolved);
  }

  /// The label `{c}`'s original value: a Map data item takes `value`, otherwise itself.
  ///
  /// Returns a List rather than only the main value, so scatter / line `[x, y]` can join into `x,y`
  /// per ECharts' `formatTpl` rule.
  static Object? labelValueAt(SeriesContext context, int dataIndex) {
    final model = context.model;
    if (dataIndex < 0 || dataIndex >= model.data.length) return null;
    final item = model.data[dataIndex];
    final value = item is Map ? item['value'] : item;
    return value ?? model.valueAt(dataIndex);
  }

  /// A data item's name: `{name, value}` shapes take `name`, otherwise the category axis category name.
  ///
  /// Cartesian coordinates take by **category axis role**: when the x axis is category, use `xAxis.data`,
  /// when the y axis is category, use `yAxis.data` (so a horizontal bar's `{b}` gets the category name).
  static String? nameAt(SeriesContext context, int index) {
    final model = context.model;
    if (index >= 0 && index < model.data.length) {
      final item = model.data[index];
      if (item is Map) {
        final name = item['name'];
        if (name is String && name.isNotEmpty) return name;
      }
    }
    final coord = context.cartesian;
    if (coord != null) {
      final x = coord.xAxis;
      final y = coord.yAxis;
      final categories = x.type == AxisType.category
          ? x.data
          : y.type == AxisType.category
              ? y.data
              : x.data ?? y.data;
      if (categories != null && index >= 0 && index < categories.length) {
        return '${categories[index]}';
      }
    }
    final polar = context.polar;
    if (polar != null) {
      final angle = polar.angleScale;
      final radius = polar.radiusScale;
      if (angle is CategoryScale && radius is! CategoryScale) {
        final category = _pairValue(model, index, 1);
        final resolved = _resolveCategory(angle, category, index);
        if (resolved != null) return resolved;
      } else if (radius is CategoryScale && angle is! CategoryScale) {
        final category = _pairValue(model, index, 0);
        final resolved = _resolveCategory(radius, category, index);
        if (resolved != null) return resolved;
      }
    }
    return null;
  }

  /// A data item's [position]-th raw component (`List` / `Map.value`); scalars return `null`.
  static Object? _pairValue(SeriesModel model, int index, int position) {
    if (index < 0 || index >= model.data.length) return null;
    final item = model.data[index];
    final values = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (values == null || position < 0 || position >= values.length) {
      return null;
    }
    return values[position];
  }

  /// Category value → label: strings used directly, numbers take [scale] by index, default falling back to [index].
  static String? _resolveCategory(
    CategoryScale scale,
    Object? category,
    int index,
  ) {
    if (category is String) {
      final numeric = num.tryParse(category.trim());
      if (numeric == null) return category;
      final label = scale.valueAt(numeric.toInt());
      return label?.toString();
    }
    final resolved = category is num ? category.toInt() : index;
    return scale.valueAt(resolved)?.toString();
  }

  /// Generates a label primitive for one data point; returns `null` when not enabled / no value / empty text.
  ///
  /// [anchor] is given by the caller per shape semantics (polyline vertex, scatter center, bar edge midpoint);
  /// [fallbackPosition] is the position when `label.position` is unconfigured (bar defaults to `inside`,
  /// line / scatter default to `top`). With `label.rich` configured, returns
  /// [RichTextElement], otherwise returns [TextElement].
  /// [hostColor] is that data point shape's fill / line color: used as the label foreground color when `label.color: 'inherit'`.
  /// [contrastHostColor] is the inside auto-contrast host (line passes the symbol fill color); defaults back to [hostColor].
  static Element? buildForDataPoint({
    required SeriesContext context,
    required int dataIndex,
    required Offset anchor,
    String fallbackPosition = 'top',
    num? value,
    TextStyle? styleOverride,
    Color? hostColor,
    Color? contrastHostColor,
    Color? fallbackColor,
    LabelInheritPolicy inheritPolicy = LabelInheritPolicy.host,
    bool standalone = false,
    double? rotateOverride,
  }) {
    if (!isShown(context, dataIndex: dataIndex)) return null;
    final text = textOf(context, dataIndex, value: value);
    if (text.isEmpty) return null;
    final position = positionOf(
      context,
      fallback: fallbackPosition,
      dataIndex: dataIndex,
    );
    return buildWithRich(
      label: labelOptionOf(context, dataIndex),
      text: text,
      anchor: anchor,
      position: position,
      style: styleOverride ?? styleOf(context, dataIndex: dataIndex),
      measurer: context.measurer,
      hostColor: hostColor,
      contrastHostColor: contrastHostColor,
      fallbackColor: fallbackColor,
      inheritPolicy: inheritPolicy,
      isDark: context.theme.isDark,
      standalone: standalone,
      rotateOverride: rotateOverride,
    );
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

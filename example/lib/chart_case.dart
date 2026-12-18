/// Metadata for one chart example case.
///
/// Corresponds one-to-one with the summary table in `example/assets/options`;
/// option data comes from `assets/options/<id>.json`.
class ChartCase {
  const ChartCase({
    required this.id,
    required this.title,
    required this.priority,
    required this.summary,
    this.link,
    this.officialTitle,
    this.isVariant = false,
    this.supported = true,
    this.verification = ChartVerification.manual,
    this.catalogSupport,
    this.degradationNote,
    this.titleEn,
    this.summaryEn,
    this.degradationNoteEn,
  });

  /// Case ID, e.g. `LINE-01`.
  final String id;

  /// Chinese name.
  final String title;

  /// English name; `null` when untranslated, and the UI falls back to [title] (incremental i18n).
  final String? titleEn;

  /// English summary; `null` when untranslated, and the UI falls back to [summary].
  final String? summaryEn;

  /// `P0` / `P1` / `P2`。
  final String priority;

  /// Official example link; `null` for custom cases with no matching example.
  final String? link;

  /// The official Chinese title for the link (the ECharts example gallery's titleCN).
  final String? officialTitle;

  /// Whether this is a custom variant (data / style differs from the official baseline).
  final bool isVariant;

  /// Whether the current renderer can build it.
  final bool supported;

  /// Source of the support verdict: manual item-by-item check, or automated scan onboarding.
  ///
  /// Decoupled from the support level: `verification` only describes "how it was verified" and does not directly decide
  /// [CatalogSupport]; auto-onboarded cases can still have specific feature gaps.
  final ChartVerification verification;

  /// Explicit support level for catalog display; `null` means infer from [supported] /
  /// [degradationNote] (no longer defaulting to degraded just because of [isVariant]).
  final CatalogSupport? catalogSupport;

  /// Degradation reason: the detail page shows directly "what is not covered".
  final String? degradationNote;

  /// English degradation reason; `null` when untranslated, and the UI falls back to [degradationNote].
  final String? degradationNoteEn;

  /// One sentence saying what this case verifies.
  final String summary;

  /// Asset path, matching the directory registered in `pubspec.yaml`.
  String get assetPath => 'assets/options/$id.json';
}

/// How well an official example is supported by the current Flutter subset.
enum CatalogSupport { full, degraded, unsupported }

/// How the support verdict was verified.
enum ChartVerification {
  /// Manually checked item by item against the official option.
  manual,

  /// Onboarded after automated scanning and build verification by `tools/gen_auto_cases.mjs`;
  /// "auto-verified" only means the data and coordinates can build, not that styles / interactions were manually checked item by item.
  auto,
}

/// Generic gaps of the client rendering subset relative to ECharts; the overview and category panels share the same wording.
const String kGlobalSupportNote = '通用未支持：toolbox；3D/GL/地图/geo 与依赖外部数据的官方示例；'
    '复杂富文本（token 固定宽高/旋转/背景图）；'
    'formatter 仅支持字符串模板（函数回调不支持）；'
    'visualMap 部分系列多 map / 精确 box 布局；gauge 图片图标/动画；'
    'pictorialBar 径向/图片渐变；markArea 渐变填充。';

/// English version of [kGlobalSupportNote]: used by the overview in the English UI, with item-by-item matching semantics.
const String kGlobalSupportNoteEn =
    'Not supported in general: toolbox; 3D/GL/maps/geo and official examples '
    'that depend on external data; complex rich text (fixed token size / '
    'rotation / background images); formatter only supports string templates '
    '(function callbacks unsupported); visualMap multi-map per series / exact '
    'box layout; gauge image icon / animation; pictorialBar radial / image '
    'gradient; markArea gradient fill.';

/// Fallback wording the generator writes when "no known gaps were found".
const String _kNoKnownGapNote = '未检测到已知未支持项';

/// Support level for catalog (table / list) display.
///
/// Definition: **full support = no specific gaps other than the generic unsupported capabilities** (decoupled from
/// [ChartCase.isVariant]). Rules:
/// - `supported == false` → unsupported；
/// - An explicit `unsupported` is returned directly;
/// - An explicit `full`: note states a specific gap → degraded, otherwise → full;
/// - An explicit `degraded`:
///   - Auto-verified and the note contains "未检测到已知未支持项" → full;
///   - Note only has generic gaps ([isOnlyGlobalDegradation]) → full;
///   - Otherwise → degraded;
/// - `catalogSupport == null`: note states a specific gap → degraded, otherwise → full.
///
/// The detail page and catalog share this function so badges stay consistent; `degradationNote` is still shown as-is,
/// so "fully supported but with a generic capability note" (e.g. gauge `valueAnimation`) stays traceable.
CatalogSupport displaySupportOf(ChartCase item) {
  if (!item.supported) return CatalogSupport.unsupported;
  switch (item.catalogSupport) {
    case CatalogSupport.unsupported:
      return CatalogSupport.unsupported;
    case CatalogSupport.full:
      return _hasConcreteGap(item.degradationNote)
          ? CatalogSupport.degraded
          : CatalogSupport.full;
    case CatalogSupport.degraded:
      if (item.verification == ChartVerification.auto &&
          (item.degradationNote?.contains(_kNoKnownGapNote) ?? false)) {
        return CatalogSupport.full;
      }
      return isOnlyGlobalDegradation(item)
          ? CatalogSupport.full
          : CatalogSupport.degraded;
    case null:
      return _hasConcreteGap(item.degradationNote)
          ? CatalogSupport.degraded
          : CatalogSupport.full;
  }
}

/// Whether [ChartCase.degradationNote] only lists generic unsupported capabilities.
///
/// Rules:
/// - Only applies to explicitly degraded cases that carry a note;
/// - `自动接入：...` and `已剥离仅展示回调：...` are generator prefixes; ignore them directly;
/// - Every other segment must match a generic capability marker; any specific gap returns false;
/// - `未检测到已知未支持项（样式/交互未逐项人工核对）` is fallback wording that contains no
///   generic gap; auto-verified cases are promoted to full separately by [displaySupportOf].
bool isOnlyGlobalDegradation(ChartCase item) {
  if (item.catalogSupport != CatalogSupport.degraded) return false;
  return _isOnlyGlobalNote(item.degradationNote);
}

bool _isOnlyGlobalNote(String? note) {
  if (note == null || note.trim().isEmpty) return false;
  for (final String raw in note.split('；')) {
    final String segment = _normalizeNoteSegment(raw);
    if (segment.isEmpty ||
        segment == _kAutoBaseNote ||
        segment.startsWith(_kStrippedPrefix)) {
      continue;
    }
    if (!_isGlobalCapabilityGap(segment)) return false;
  }
  return true;
}

/// Whether the note states at least one specific "non-generic" gap.
bool _hasConcreteGap(String? note) {
  if (note == null || note.trim().isEmpty) return false;
  for (final String raw in note.split('；')) {
    final String segment = _normalizeNoteSegment(raw);
    if (segment.isEmpty ||
        segment == _kAutoBaseNote ||
        segment.startsWith(_kStrippedPrefix)) {
      continue;
    }
    // "未检测到已知未支持项" is a fallback note, not a specific gap.
    if (segment.contains(_kNoKnownGapNote)) continue;
    if (!_isGlobalCapabilityGap(segment)) return true;
  }
  return false;
}

/// Kept in sync with the BASE_NOTE / prefix wording in `tools/gen_auto_cases.mjs`.
const String _kAutoBaseNote = '自动接入：数据与坐标可构型';
const String _kStrippedPrefix = '已剥离仅展示回调：';

String _normalizeNoteSegment(String raw) {
  var segment = raw.trim();
  while (segment.endsWith('。') || segment.endsWith('.')) {
    segment = segment.substring(0, segment.length - 1).trimRight();
  }
  return segment;
}

final RegExp _k3dOrGlGap = RegExp(r'3D|GL');

/// Whether a single segment of wording belongs to the generic capabilities listed in [kGlobalSupportNote].
bool _isGlobalCapabilityGap(String segment) {
  // toolbox
  if (RegExp(r'^toolbox\b').hasMatch(segment) && segment.contains('未实现')) {
    return true;
  }
  // 3D / GL / maps / geo / external data
  if (_k3dOrGlGap.hasMatch(segment) ||
      segment.contains('地图') ||
      segment.toLowerCase().contains('geo') ||
      segment.contains('外部数据')) {
    return true;
  }
  // Complex rich text: tokens with fixed width/height / rotation / background image, or rich with fixed segment boxes / background images.
  if (segment.contains('rich') &&
      (segment.contains('固定宽高') ||
          segment.contains('固定段盒') ||
          segment.contains('width/height') ||
          segment.contains('背景图'))) {
    return true;
  }
  if (segment.contains('token') &&
      (segment.contains('固定宽高') ||
          segment.contains('旋转') ||
          segment.contains('背景图'))) {
    return true;
  }
  // Axis label function formatters; not the tooltip / axisPointer formatters.
  if ((segment.contains('轴标签') || segment.contains('axisLabel')) &&
      segment.contains('formatter')) {
    return true;
  }
  // visualMap multi-map for some series / precise box layout; multiple controllers themselves are implemented and no longer count as a gap.
  if (segment.contains('部分系列多 map') || segment.contains('多 map')) {
    return true;
  }
  if (segment.contains('visualMap') && segment.contains('精确 box')) {
    return true;
  }
  // gauge image icons / animation.
  if (segment.contains('valueAnimation')) return true;
  if (segment.contains('gauge') &&
      (segment.contains('图片图标') ||
          (segment.contains('图片') && segment.contains('图标')))) {
    return true;
  }
  // pictorialBar radial / image gradients.
  if (segment.contains('pictorialBar') &&
      (segment.contains('径向') || segment.contains('图片渐变'))) {
    return true;
  }
  // markArea gradient fills; do not mistake "markPoint/markLine/markArea 按子集渲染"
  // for a generic gap.
  if (segment.contains('markArea') && segment.contains('渐变')) {
    return true;
  }
  return false;
}

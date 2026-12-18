import 'dart:convert';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'chart_support.dart';
import 'chart_case.dart';
import 'echarts_live_view.dart';
import 'example_l10n.dart';

/// The logical size of the Flutter-side comparison canvas, kept in sync with the ECharts screenshot script's
/// `SHOT_WIDTH` / `SHOT_HEIGHT`.
///
/// Both sides lay out at 800×520 first and then scale proportionally, so category-axis thinning, font sizes, and grid margins
/// land on the same pixels; otherwise the Flutter canvas is smaller on narrow screens and 7 labels would be thinned to every other one.
const double kComparisonChartWidth = 800;
const double kComparisonChartHeight = 520;

/// Case detail page: title, official link, live chart, option JSON.
///
/// The chart renders the fixture's option directly with [EChartsChart]; cases SP3 doesn't support yet
/// (multi-axis / multi-grid / category overflow) fall back to the [_UnsupportedChart] placeholder card;
/// see [chartUnsupportedReason] for the decision.
class CasePage extends StatefulWidget {
  const CasePage({
    super.key,
    required this.chartCase,
    this.embedded = false,
  });

  final ChartCase chartCase;

  /// Embedded as the third column in wide three-column mode: no Scaffold / AppBar is created.
  final bool embedded;

  @override
  State<CasePage> createState() => _CasePageState();
}

class _CasePageState extends State<CasePage> {
  /// Options larger than this (LINE-13's 100k points) are no longer reformatted;
  /// the pre-formatted asset text is shown directly to avoid jank during the manifest phase.
  static const int _reformatSizeLimit = 200 * 1024;

  late Future<_OptionDocument> _document;

  @override
  void initState() {
    super.initState();
    _document = _loadOption();
  }

  Future<_OptionDocument> _loadOption() async {
    final String raw = await rootBundle.loadString(widget.chartCase.assetPath);
    final int bytes = utf8.encode(raw).length;
    final Object? decoded = jsonDecode(raw);
    final Map<String, dynamic> option =
        decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    final List<String> keys = option.keys.toList();
    final int seriesCount = _seriesCount(option);
    final String? buildError = chartUnsupportedReason(option,
        english: appLocale.value.languageCode == 'en');
    if (raw.length > _reformatSizeLimit) {
      return _OptionDocument(
        text: raw,
        bytes: bytes,
        keys: keys,
        seriesCount: seriesCount,
        reformatted: false,
        option: option,
        buildError: buildError,
      );
    }
    return _OptionDocument(
      text: const JsonEncoder.withIndent('  ').convert(decoded),
      bytes: bytes,
      keys: keys,
      seriesCount: seriesCount,
      reformatted: true,
      option: option,
      buildError: buildError,
    );
  }

  static int _seriesCount(Map<String, dynamic> option) {
    final Object? series = option['series'];
    if (series is List) {
      return series.length;
    }
    return series == null ? 0 : 1;
  }

  @override
  Widget build(BuildContext context) {
    final ChartCase item = widget.chartCase;
    final ExampleL10n l10n = ExampleL10n.of(context);
    final Widget content = FutureBuilder<_OptionDocument>(
      future: _document,
      builder: (BuildContext context, AsyncSnapshot<_OptionDocument> snap) {
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                l10n.t(
                  '加载 ${item.assetPath} 失败：\n${snap.error}',
                  'Failed to load ${item.assetPath}:\n${snap.error}',
                ),
              ),
            ),
          );
        }
        final _OptionDocument? doc = snap.data;
        if (doc == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final bool unsupported = !item.supported || doc.buildError != null;
        final String? reason = doc.buildError ??
            (item.supported
                ? null
                : l10n.t(
                    '该用例不在当前渲染子集内',
                    'This case is outside the current renderer subset',
                  ));
        return ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _MetaCard(
              chartCase: item,
              document: doc,
              forceUnsupported: unsupported,
            ),
            const SizedBox(height: 16),
            ComparisonView(
              caseId: item.id,
              option: unsupported ? null : doc.option,
              unsupportedReason: reason,
            ),
            const SizedBox(height: 16),
            Text('option', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _OptionView(document: doc),
          ],
        );
      },
    );
    // All detail-page text (descriptions, metrics, option) supports text selection / copy.
    final Widget selectable = SelectionArea(child: content);
    if (widget.embedded) return selectable;
    return Scaffold(
      appBar: AppBar(
        title: SelectionArea(
          child: Text('${item.id} · ${l10n.caseTitle(item)}'),
        ),
        actions: const <Widget>[LanguageButton(), ThemeModeButton()],
      ),
      body: selectable,
    );
  }
}

/// Static comparison: stacked on narrow screens, side by side on wide screens.
///
/// On Web, the ECharts side prefers live-rendering the same option in an iframe; on non-Web,
/// for unsupported cases or when live rendering fails, it falls back to
/// the static PNG generated by `tools/gen_echarts_screenshots.mjs`. Click the link above to open
/// the official interactive example.
class ComparisonView extends StatefulWidget {
  const ComparisonView({
    super.key,
    required this.caseId,
    required this.option,
    required this.unsupportedReason,
  });

  /// Case ID, used to locate `assets/echarts/<id>.png`.
  final String caseId;
  final Map<String, dynamic>? option;
  final String? unsupportedReason;

  @override
  State<ComparisonView> createState() => _ComparisonViewState();
}

class _ComparisonViewState extends State<ComparisonView> {
  bool _liveActive = false;

  void _handleLiveStatus(EChartsLiveStatus status) {
    if (!mounted) return;
    final bool live = status == EChartsLiveStatus.live;
    if (live != _liveActive) {
      setState(() => _liveActive = live);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final ExampleL10n l10n = ExampleL10n.of(context);
    final Locale locale =
        Localizations.maybeLocaleOf(context) ?? const Locale('en');
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool wide = constraints.maxWidth >= 720;
        final Widget flutterSide = _ComparisonPanel(
          key: const ValueKey<String>('flutter-panel'),
          title: l10n.t('Flutter 实现', 'Flutter implementation'),
          child: widget.option != null
              ? _ChartCard(option: widget.option!)
              : _UnsupportedChart(reason: widget.unsupportedReason!),
        );
        final Widget screenshot = _EChartsScreenshot(caseId: widget.caseId);
        final Widget echartsSide = _ComparisonPanel(
          key: const ValueKey<String>('echarts-panel'),
          title: widget.option != null && _liveActive
              ? l10n.t(
                  'ECharts 实现（JS 实时）',
                  'ECharts implementation (JS live)',
                )
              : l10n.t(
                  'ECharts 实现（静态截图）',
                  'ECharts implementation (static screenshot)',
                ),
          child: widget.option == null
              ? screenshot
              // Same as the Flutter side: lay out at the 800×520 logical size first, then scale the whole thing to the card.
              : FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: kComparisonChartWidth,
                    height: kComparisonChartHeight,
                    child: EChartsLiveView(
                      caseId: widget.caseId,
                      option: widget.option!,
                      locale: locale,
                      isDark: dark,
                      backgroundColor: chartThemeOf(context).backgroundColor,
                      fallback: screenshot,
                      onStatusChanged: _handleLiveStatus,
                    ),
                  ),
                ),
        );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: flutterSide),
              const SizedBox(width: 16),
              Expanded(child: echartsSide),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            flutterSide,
            const SizedBox(height: 12),
            echartsSide,
          ],
        );
      },
    );
  }
}

class _ComparisonPanel extends StatelessWidget {
  const _ComparisonPanel({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          SizedBox(height: 260, child: child),
        ],
      ),
    );
  }
}

class _EChartsScreenshot extends StatelessWidget {
  const _EChartsScreenshot({required this.caseId});

  final String caseId;

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final ExampleL10n l10n = ExampleL10n.of(context);
    final String suffix = dark ? '_dark' : '';
    return ColoredBox(
      color: chartThemeOf(context).backgroundColor,
      child: Image.asset(
        'assets/echarts/$caseId$suffix.png',
        key: ValueKey<String>('echarts-shot-$caseId$suffix'),
        fit: BoxFit.contain,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l10n.t(
                  '缺少 ECharts 截图 assets/echarts/$caseId.png\n'
                      '运行 cd tools && node gen_echarts_screenshots.mjs 生成',
                  'Missing ECharts screenshot assets/echarts/$caseId.png\n'
                      'Run cd tools && node gen_echarts_screenshots.mjs to generate it',
                ),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          );
        },
      ),
    );
  }
}

Future<void> _openLink(BuildContext context, String link) async {
  final Uri? uri = Uri.tryParse(link);
  final bool opened =
      uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ExampleL10n.of(context)
              .t('无法打开链接：$link', 'Could not open link: $link'),
        ),
      ),
    );
  }
}

class _OptionDocument {
  const _OptionDocument({
    required this.text,
    required this.bytes,
    required this.keys,
    required this.seriesCount,
    required this.reformatted,
    required this.option,
    required this.buildError,
  });

  final String text;
  final int bytes;
  final List<String> keys;
  final int seriesCount;
  final bool reformatted;

  /// The parsed option, fed directly to [EChartsChart].
  final Map<String, dynamic> option;

  /// Build error computed once at load time; `null` means it builds.
  final String? buildError;
}

class _MetaCard extends StatelessWidget {
  const _MetaCard({
    required this.chartCase,
    required this.document,
    required this.forceUnsupported,
  });

  final ChartCase chartCase;
  final _OptionDocument document;
  final bool forceUnsupported;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    final CatalogSupport support = forceUnsupported
        ? CatalogSupport.unsupported
        : displaySupportOf(chartCase);
    final String? note = l10n.degradationNote(chartCase);
    final bool showNotice = support != CatalogSupport.unsupported &&
        (support == CatalogSupport.degraded || note != null);
    final (String statusLabel, Color statusColor) = switch (support) {
      CatalogSupport.full => (
          l10n.t('完整支持', 'Full support'),
          const Color(0xFF2E7D32),
        ),
      CatalogSupport.degraded => (
          l10n.t('降级支持', 'Degraded support'),
          const Color(0xFF1565C0),
        ),
      CatalogSupport.unsupported => (
          l10n.t('不支持', 'Unsupported'),
          const Color(0xFFD93025),
        ),
    };
    final bool autoVerified = chartCase.verification == ChartVerification.auto;
    final String verificationLabel = autoVerified
        ? l10n.t(
            '自动验证（脚本扫描接入，未逐项人工核对）',
            'auto (script-scanned, not manually reviewed)',
          )
        : l10n.t('人工验证', 'manual');
    // The `c=` in the official link is the official example id; English titles are looked up in the generated table by id first.
    final String? officialId = chartCase.link == null
        ? null
        : Uri.tryParse(chartCase.link!)?.queryParameters['c'];
    final String officialLabel = chartCase.link == null
        ? ''
        : l10n.officialTitle(
            officialId ?? '',
            chartCase.officialTitle ?? chartCase.link!,
          );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(l10n.caseSummary(chartCase),
                style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                Chip(
                  label: Text(
                    statusLabel,
                    style: TextStyle(color: statusColor),
                  ),
                  side: BorderSide(color: statusColor.withOpacity(0.5)),
                  backgroundColor: statusColor.withOpacity(0.08),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(
                    l10n.t(
                      '优先级 ${chartCase.priority}',
                      'Priority ${chartCase.priority}',
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(
                    l10n.t(
                      '${document.seriesCount} 个系列',
                      '${document.seriesCount} series',
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label:
                      Text('${(document.bytes / 1024).toStringAsFixed(1)} KB'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l10n.t(
                '验证方式：$verificationLabel',
                'Verification: $verificationLabel',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (showNotice) ...<Widget>[
              const SizedBox(height: 12),
              _DegradationNotice(
                title: support == CatalogSupport.degraded
                    ? l10n.t('降级说明', 'Degraded notes')
                    : l10n.t('支持度说明', 'Support notes'),
                note: note ??
                    (chartCase.link == null
                        ? l10n.t(
                            '本地用例：没有官方示例；数据 / 样式为项目自定义。',
                            'Local case: no official example; data and styles '
                                'are custom to this project.',
                          )
                        : chartCase.isVariant
                            ? l10n.t(
                                '本地变体：数据 / 样式与官方示例不同，未按官方 option 原样渲染。',
                                'Local variant: data and styles differ from the '
                                    'official example; the official option is '
                                    'not rendered verbatim.',
                              )
                            : l10n.t(
                                '该用例可渲染，但官方 option 中仍有未覆盖字段或样式。',
                                'This case renders, but some official option '
                                    'fields or styles are still unsupported.',
                              )),
              ),
            ],
            const SizedBox(height: 12),
            if (chartCase.link != null) ...<Widget>[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _openLink(context, chartCase.link!),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(
                    chartCase.isVariant
                        ? l10n.t('基线示例：$officialLabel',
                            'Baseline example: $officialLabel')
                        : l10n.t('官方示例：$officialLabel',
                            'Official example: $officialLabel'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ),
            ] else
              Text(
                l10n.t(
                  '无官方对应示例（自定义变体）',
                  'No official example (custom variant)',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            const SizedBox(height: 8),
            Text(
              l10n.t(
                '顶层字段：${document.keys.join(', ')}',
                'Top-level fields: ${document.keys.join(', ')}',
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// Support notes: the detail page must state explicitly "what is degraded", not just show a blue badge.
///
/// When fully supported but with a general capability note (e.g. gauge `valueAnimation`), the title uses
/// "Support notes" to avoid contradicting the "Full support" badge.
class _DegradationNotice extends StatelessWidget {
  const _DegradationNotice({
    required this.note,
    required this.title,
  });

  final String note;
  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    const Color color = Color(0xFF1565C0);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.info_outline, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(note, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Live chart card: white background + rounded corners, with [EChartsChart] rendering the option inside.
///
/// The chart is first laid out at [kComparisonChartWidth] × [kComparisonChartHeight], then
/// scaled by a [FittedBox] to the card's available space; the ECharts screenshot on the right is also 800×520 logical
/// size (1x pixels) and scaled with the same `BoxFit.contain`, so the two sides' geometry can be compared pixel by pixel.
class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.option});

  final Map<String, dynamic> option;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ThemeModel chartTheme = chartThemeOf(context);
    return Container(
      height: 260,
      width: double.infinity,
      decoration: BoxDecoration(
        color: chartTheme.backgroundColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: kComparisonChartWidth,
          height: kComparisonChartHeight,
          child: EChartsChart(
            option: option,
            theme: chartTheme,
            locale: Localizations.maybeLocaleOf(context) ?? const Locale('en'),
          ),
        ),
      ),
    );
  }
}

/// Cases beyond the SP3 scope: keep the card slot and state the reason explicitly instead of leaving a blank area.
class _UnsupportedChart extends StatelessWidget {
  const _UnsupportedChart({required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      height: 180,
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            Icons.show_chart,
            size: 40,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 8),
          Text(
            ExampleL10n.of(context).t(
              '该用例暂不在 SP6-A1 渲染范围内',
              'This example is outside the current renderer subset',
            ),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              reason,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionView extends StatelessWidget {
  const _OptionView({required this.document});

  final _OptionDocument document;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (!document.reformatted)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                ExampleL10n.of(context).t(
                  '（数据量较大，直接显示原始排版文本）',
                  '(Large dataset: raw formatted text is shown as-is)',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ),
          Scrollbar(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 320),
                child: Text(
                  document.text,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

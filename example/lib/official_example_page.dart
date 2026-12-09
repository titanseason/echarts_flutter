import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'example_l10n.dart';
import 'official_catalog.dart';

/// Read-only page for unsupported examples: only shows the official sample thumbnail and official link; no Flutter chart is rendered.
class OfficialExamplePage extends StatelessWidget {
  const OfficialExamplePage({
    super.key,
    required this.example,
    this.embedded = false,
  });

  final OfficialExample example;

  /// Embedded as the third column in wide three-column mode: no Scaffold / AppBar is created.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    final Widget content = ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: ColoredBox(
            color: theme.brightness == Brightness.dark
                ? const Color(0xFF040810)
                : Colors.white,
            child: Image.asset(
              example.thumbnailPath,
              fit: BoxFit.contain,
              errorBuilder: (
                BuildContext context,
                Object error,
                StackTrace? stack,
              ) {
                return const SizedBox(
                  height: 180,
                  child: Center(child: Icon(Icons.image_not_supported)),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '${l10n.categoryLabel(example.category, example.categoryLabel)}'
          ' · ${example.id}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.t(
            '当前 Flutter ECharts 子集不支持该示例，因此只展示官方样例。'
                '点击下方按钮可在浏览器中打开官方交互版。',
            'This example is not supported by the current Flutter ECharts '
                'subset, so only the official preview is shown. Use the button '
                'below to open the official interactive version in a browser.',
          ),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        Text(
          l10n.t('option（官方源码）', 'option (official source)'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        _OfficialOption(example: example),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: () => _openOfficial(context),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text(l10n.t('打开官方示例', 'Open official example')),
          ),
        ),
      ],
    );
    // All detail-page text supports text selection / copy.
    final Widget selectable = SelectionArea(child: content);
    if (embedded) return selectable;
    return Scaffold(
      appBar: AppBar(
        title: SelectionArea(
          child: Text(l10n.officialTitle(example.id, example.title)),
        ),
        actions: const <Widget>[LanguageButton(), ThemeModeButton()],
      ),
      body: selectable,
    );
  }

  Future<void> _openOfficial(BuildContext context) async {
    final uri = Uri.tryParse(example.officialLink);
    if (uri == null) return;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ExampleL10n.of(context).t(
              '无法打开链接：${example.officialLink}',
              'Could not open link: ${example.officialLink}',
            ),
          ),
        ),
      );
    }
  }
}

class _OfficialOption extends StatelessWidget {
  const _OfficialOption({required this.example});

  final OfficialExample example;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<String>(
      future: rootBundle.loadString(example.optionPath),
      builder: (BuildContext context, AsyncSnapshot<String> snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.hasError || snap.data == null) {
          return Text(
            ExampleL10n.of(context).t(
              '官方未提供该示例的 option 源码（ECharts GL / 地图等扩展示例）。',
              'No official option source is available for this example '
                  '(ECharts GL / map and other extension examples).',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          );
        }
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          // The page-level SelectionArea already covers selection; no SelectableText is needed here.
          child: Text(
            snap.data!,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.4,
            ),
          ),
        );
      },
    );
  }
}

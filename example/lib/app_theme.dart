import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart';

import 'example_l10n.dart';

/// Global theme mode: only two options, "light / dark"; defaults to light.
///
/// On Web, `?theme=dark` opens the dark UI directly (for dark screenshots); otherwise it defaults to light.
/// No "follow system" option, so the same example never shows two appearances in a dark system environment;
/// after toggling the button, [chartThemeOf] always stays in sync with Material's brightness.
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier<ThemeMode>(
  Uri.base.queryParameters['theme'] == 'dark'
      ? ThemeMode.dark
      : ThemeMode.light,
);

/// The chart theme the current page should use.
///
/// Kept in sync with Material's `Theme.of(context).brightness`: charts in a dark page also
/// use [ThemeModel.dark], so a white-background chart never glares on a dark UI, and Flutter and
/// ECharts dark screenshots share the same palette.
ThemeModel chartThemeOf(BuildContext context) {
  return Theme.of(context).brightness == Brightness.dark
      ? ThemeModel.dark
      : ThemeModel.light;
}

/// Theme toggle button at the top-right of the AppBar: light ⇄ dark, with a text label for clarity.
///
/// [ThemeMode.system] is only a fallback input (legacy state or external writes) and is always rendered as light;
/// the button never switches the state back to system.
class ThemeModeButton extends StatelessWidget {
  const ThemeModeButton({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeMode,
      builder: (BuildContext context, ThemeMode mode, Widget? _) {
        final (IconData icon, String label) = switch (mode) {
          ThemeMode.dark => (
              Icons.dark_mode_outlined,
              l10n.t('暗黑', 'Dark'),
            ),
          ThemeMode.light || ThemeMode.system => (
              Icons.light_mode_outlined,
              l10n.t('日间', 'Light'),
            ),
        };
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Tooltip(
            message: l10n.t('主题：$label（点击切换）', 'Theme: $label (click to switch)'),
            child: TextButton.icon(
              onPressed: () => appThemeMode.value = _next(mode),
              icon: Icon(icon, size: 18),
              label: Text(label),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(fontSize: 13),
              ),
            ),
          ),
        );
      },
    );
  }

  static ThemeMode _next(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.light,
    };
  }
}

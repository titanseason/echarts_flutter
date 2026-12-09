import 'dart:ui' show Brightness, Color;

import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:echarts_flutter/src/theme/theme_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveTheme priority', () {
    test('defaults to light theme values', () {
      final r = resolveTheme();
      expect(r.backgroundColor, const Color(0xFFFFFFFF));
      expect(r.colorAt(0), const Color(0xFF5070DD));
    });

    test('theme overrides default', () {
      final r = resolveTheme(theme: ThemeModel.dark);
      expect(r.backgroundColor, const Color(0xFF040810));
    });

    test('option overrides theme', () {
      final r = resolveTheme(
        theme: ThemeModel.dark,
        optionOverrides: <String, dynamic>{'backgroundColor': '#ffffff'},
      );
      expect(r.backgroundColor, const Color(0xFFFFFFFF));
    });

    test('series overrides option', () {
      final r = resolveTheme(
        optionOverrides: <String, dynamic>{
          'color': <String>['#111111'],
        },
        seriesOverrides: <String, dynamic>{
          'color': <String>['#222222'],
        },
      );
      expect(r.colorAt(0), const Color(0xFF222222));
    });

    test('palette index wraps around', () {
      final r = resolveTheme();
      expect(r.colorAt(9), r.colorAt(0));
      expect(r.colorAt(11), r.colorAt(2));
    });

    test('series textStyle beats option textStyle', () {
      final r = resolveTheme(
        optionOverrides: <String, dynamic>{
          'textStyle': <String, dynamic>{'color': '#00ff00'},
        },
        seriesOverrides: <String, dynamic>{
          'textStyle': <String, dynamic>{'color': '#ff0000'},
        },
      );
      expect(r.textStyle.color, const Color(0xFFFF0000));
    });

    test('option textStyle beats theme textStyle', () {
      final r = resolveTheme(
        theme: ThemeModel.dark,
        optionOverrides: <String, dynamic>{
          'textStyle': <String, dynamic>{'color': '#00ff00'},
        },
      );
      expect(r.textStyle.color, const Color(0xFF00FF00));
      expect(r.textStyle.color, isNot(ThemeModel.dark.textStyle.color));
    });
  });

  group('color parsing', () {
    test('supports #rgb shorthand', () {
      final r = resolveTheme(
        optionOverrides: <String, dynamic>{'backgroundColor': '#0f0'},
      );
      expect(r.backgroundColor, const Color(0xFF00FF00));
    });

    test('supports rgb() notation', () {
      final r = resolveTheme(
        optionOverrides: <String, dynamic>{'backgroundColor': 'rgb(1, 2, 3)'},
      );
      expect(r.backgroundColor, const Color(0xFF010203));
    });

    test('accepts a single String for color overrides', () {
      final r = resolveTheme(
        optionOverrides: <String, dynamic>{'color': '#123456'},
      );
      expect(r.colorAt(0), const Color(0xFF123456));
    });

    test('invalid color falls back to lower-priority value, not black', () {
      final r = resolveTheme(
        theme: ThemeModel.dark,
        optionOverrides: <String, dynamic>{'backgroundColor': '#zzz'},
      );
      expect(r.backgroundColor, ThemeModel.dark.backgroundColor);
      expect(r.backgroundColor, isNot(const Color(0xFF000000)));
    });

    test('invalid palette entry falls back to lower-priority palette', () {
      final r = resolveTheme(
        theme: ThemeModel.dark,
        optionOverrides: <String, dynamic>{
          'color': <String>['#nope'],
        },
      );
      expect(r.colorAt(0), ThemeModel.dark.colorPalette.first);
    });
  });

  group('ThemeModel', () {
    test('light palette starts with ECharts default blue', () {
      expect(ThemeModel.light.colorPalette.first, const Color(0xFF5070DD));
      expect(ThemeModel.dark.backgroundColor, const Color(0xFF040810));
    });

    test('fromMap applies overrides onto light defaults', () {
      final theme = ThemeModel.fromMap(<String, dynamic>{
        'backgroundColor': '#100C2A',
        'color': <String>['#4992FF'],
      });
      expect(theme.backgroundColor, const Color(0xFF100C2A));
      expect(theme.colorPalette, <Color>[const Color(0xFF4992FF)]);
    });

    test('fromMap String palette is unmodifiable', () {
      final theme = ThemeModel.fromMap(<String, dynamic>{'color': '#123456'});
      expect(theme.colorPalette, <Color>[const Color(0xFF123456)]);
      expect(
        () => theme.colorPalette.add(const Color(0xFF000000)),
        throwsUnsupportedError,
      );
    });

    test('value equality covers all fields', () {
      expect(ThemeModel.light, ThemeModel.light);
      expect(ThemeModel.light.hashCode, ThemeModel.light.hashCode);
      expect(ThemeModel.light, isNot(ThemeModel.dark));
    });
  });

  test('ofBrightness picks light and dark', () {
    expect(ThemeModel.ofBrightness(Brightness.light), ThemeModel.light);
    expect(ThemeModel.ofBrightness(Brightness.dark), ThemeModel.dark);
  });

  test('dark theme axis colors match echarts', () {
    expect(ThemeModel.dark.axisLineColor, const Color(0xFFCBCBCE));
    expect(ThemeModel.dark.splitLineColor, const Color(0xFF282C34));
  });
}

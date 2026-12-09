import 'dart:ui' show Color;

import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart' show parseColor;
import 'package:flutter/animation.dart' show Curves;
import 'package:flutter_test/flutter_test.dart';

/// Pure unit contract for emphasis config / targets / color brightening (SP5 Task 1–2).
///
/// **Invariants**
/// - Defaults align with ECharts 6.1: focus `none`, blur 0.1, stateAnimation 300ms cubicOut;
/// - Illegal values fall back per field, without throwing;
/// - `liftColor` aligns with zrender `lift(color, -0.1)`: RGB ×1.1 truncated, alpha kept.
void main() {
  group('EmphasisConfig defaults', () {
    test('empty series uses ECharts defaults', () {
      final config = EmphasisConfig.fromSeries(const <String, dynamic>{});
      expect(config.disabled, isFalse);
      expect(config.focus, EmphasisConfig.focusNone);
      expect(config.color, isNull);
      expect(config.borderColor, isNull);
      expect(config.borderWidth, isNull);
      expect(config.opacity, isNull);
      expect(config.scaleRatio, isNull);
      expect(config.scaleDisabled, isFalse);
      expect(config.scaleSize, isNull);
      expect(config.blurOpacity, 0.1);
      expect(config.animation, isTrue);
      expect(config.stateAnimationDurationMs, 300);
      expect(config.stateAnimationCurve, Curves.easeOutCubic);
      expect(config.animationThreshold, 2000);
    });

    test('disabled / focus / itemStyle are parsed field by field', () {
      final config = EmphasisConfig.fromSeries(<String, dynamic>{
        'emphasis': <String, dynamic>{
          'disabled': true,
          'focus': 'series',
          'itemStyle': <String, dynamic>{
            'color': '#ff0000',
            'borderColor': 'rgb(0, 128, 255)',
            'borderWidth': 3,
            'opacity': 0.4,
          },
          'scale': false,
          'scaleSize': 9,
        },
        'blur': <String, dynamic>{
          'itemStyle': <String, dynamic>{'opacity': 0.25},
        },
      });
      expect(config.disabled, isTrue);
      expect(config.focus, EmphasisConfig.focusSeries);
      expect(config.color, const Color(0xFFFF0000));
      expect(config.borderColor, const Color(0xFF0080FF));
      expect(config.borderWidth, 3);
      expect(config.opacity, 0.4);
      expect(config.scaleDisabled, isTrue);
      expect(config.scaleRatio, isNull);
      expect(config.scaleSize, 9);
      expect(config.blurOpacity, 0.25);
    });

    test('scale accepts true / false / positive number / invalid number', () {
      EmphasisConfig parse(Object? scale) => EmphasisConfig.fromSeries(
            <String, dynamic>{
              'emphasis': <String, dynamic>{'scale': scale},
            },
          );

      expect(parse(true).scaleDisabled, isFalse);
      expect(parse(true).scaleRatio, isNull);
      expect(parse(false).scaleDisabled, isTrue);
      expect(parse(1.5).scaleRatio, 1.5);
      expect(parse(0).scaleDisabled, isTrue);
      expect(parse(-2).scaleDisabled, isTrue);
      expect(parse(double.nan).scaleDisabled, isTrue);
      expect(
        parse(1.5).symbolScale(radius: 3, seriesDefault: true),
        1.5,
      );
      expect(
        parse(0).symbolScale(radius: 3, seriesDefault: true),
        1,
      );
    });

    test('invalid values fall back without throwing', () {
      final config = EmphasisConfig.fromSeries(<String, dynamic>{
        'emphasis': <String, dynamic>{
          'disabled': 'yes',
          'focus': 'everything',
          'itemStyle': <String, dynamic>{
            'color': 'not-a-color',
            'borderColor': 42,
            'borderWidth': -1,
            'opacity': 2,
          },
          'scale': 'true',
          'scaleSize': -5,
        },
        'blur': <String, dynamic>{
          'itemStyle': <String, dynamic>{'opacity': 'opaque'},
        },
        'animation': 'yes',
        'stateAnimation': <String, dynamic>{
          'duration': -10,
          'easing': 'not-an-easing',
        },
        'animationThreshold': -1,
      });
      expect(config.disabled, isFalse);
      expect(config.focus, EmphasisConfig.focusNone);
      expect(config.color, isNull);
      expect(config.borderColor, isNull);
      expect(config.borderWidth, isNull);
      // Numeric opacity out of range is clamped (2 -> 1); only non-numeric values fall back to null.
      expect(config.opacity, 1.0);
      expect(config.scaleRatio, isNull);
      expect(config.scaleDisabled, isFalse);
      // An explicitly negative scaleSize -> 0 (explicitly turns off pie enlargement), not the default 5.
      expect(config.scaleSize, 0);
      expect(config.blurOpacity, 0.1);
      expect(config.animation, isTrue);
      expect(config.stateAnimationDurationMs, 300);
      expect(config.stateAnimationCurve, Curves.easeOutCubic);
      expect(config.animationThreshold, 2000);
    });

    test('stateAnimation and animationThreshold prefer series, then option', () {
      final fromSeries = EmphasisConfig.fromSeries(
        <String, dynamic>{
          'animation': false,
          'stateAnimation': <String, dynamic>{
            'duration': 80,
            'easing': 'linear',
          },
          'animationThreshold': 50,
        },
        option: <String, dynamic>{
          'animation': true,
          'stateAnimation': <String, dynamic>{
            'duration': 600,
            'easing': 'cubicInOut',
          },
          'animationThreshold': 100,
        },
      );
      expect(fromSeries.animation, isFalse);
      expect(fromSeries.stateAnimationDurationMs, 80);
      expect(fromSeries.stateAnimationCurve, Curves.linear);
      expect(fromSeries.animationThreshold, 50);

      final fromOption = EmphasisConfig.fromSeries(
        const <String, dynamic>{},
        option: <String, dynamic>{
          'animation': false,
          'stateAnimation': <String, dynamic>{
            'duration': 600,
            'easing': 'cubicInOut',
          },
          'animationThreshold': 100,
        },
      );
      expect(fromOption.animation, isFalse);
      expect(fromOption.stateAnimationDurationMs, 600);
      expect(fromOption.stateAnimationCurve, Curves.easeInOutCubic);
      expect(fromOption.animationThreshold, 100);

      final zero = EmphasisConfig.fromSeries(<String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 0},
      });
      expect(zero.stateAnimationDurationMs, 0);

      final disabled = EmphasisConfig.fromSeries(<String, dynamic>{
        'animationThreshold': 0,
      });
      expect(disabled.animationThreshold, 0);
    });

    test('focus and scale helpers follow per-series defaults', () {
      const config = EmphasisConfig();
      expect(config.scaleEnabled(seriesDefault: true), isTrue);
      expect(config.scaleEnabled(seriesDefault: false), isFalse);
      expect(
        config.symbolScale(radius: 3, seriesDefault: true),
        moreOrLessEquals(1.1),
      );
      expect(
        config.symbolScale(radius: 1, seriesDefault: true),
        moreOrLessEquals(3),
      );
      expect(
        config.symbolScale(radius: 0, seriesDefault: true),
        moreOrLessEquals(1.1),
      );
      expect(
        const EmphasisConfig(scaleDisabled: true)
            .symbolScale(radius: 1, seriesDefault: true),
        1,
      );
      expect(config.pieScaleSize(), 5);
      expect(const EmphasisConfig(scaleDisabled: true).pieScaleSize(), 0);
      expect(
        const EmphasisConfig(scaleSize: 12).pieScaleSize(),
        12,
      );
      expect(const EmphasisConfig(scaleSize: 0).pieScaleSize(), 0);
      expect(const EmphasisConfig().candlestickBorderWidth(), 2);
      expect(
        const EmphasisConfig(borderWidth: 4).candlestickBorderWidth(),
        4,
      );
    });

    test('progress helpers interpolate base to emphasis', () {
      const config = EmphasisConfig(
        color: Color(0xFF000000),
        borderColor: Color(0xFF00FF00),
        borderWidth: 4,
        opacity: 0.5,
        scaleRatio: 2,
      );
      const base = Color(0xFFFFFFFF);
      expect(config.fillAt(base, 0), base);
      expect(config.fillAt(base, 1), const Color(0xFF000000));
      expect(config.opacityAt(1, 0), 1);
      expect(config.opacityAt(1, 1), 0.5);
      expect(config.borderWidthAt(1, 0), 1);
      expect(config.borderWidthAt(1, 1), 4);
      expect(
        config.symbolScaleAt(radius: 3, seriesDefault: true, t: 0.5),
        moreOrLessEquals(1.5),
      );
      expect(config.pieScaleSizeAt(0.5), 2.5);
      expect(config.blurOpacityAt(1, 0), 1);
      expect(config.blurOpacityAt(1, 1), closeTo(0.1, 1e-9));
    });
  });

  group('liftColor', () {
    test('hex is lifted per RGB channel by 1.1', () {
      // #336699 → (51, 102, 153) × 1.1 = (56.1, 112.2, 168.3) → 56/112/168
      expect(
        liftColor(parseColor('#336699')!),
        const Color(0xFF3870A8),
      );
    });

    test('rgb string is parsed before lifting', () {
      // (10, 20, 30) × 1.1 = (11, 22, 33)
      expect(
        liftColor(parseColor('rgb(10, 20, 30)')!),
        const Color(0xFF0B1621),
      );
    });

    test('alpha is preserved', () {
      final lifted = liftColor(parseColor('rgba(100, 100, 100, 0.5)')!);
      expect(lifted.alpha, 128);
      expect(lifted.red, 110);
      expect(lifted.green, 110);
      expect(lifted.blue, 110);
    });

    test('white / black stay put and channels clamp at 255', () {
      expect(liftColor(const Color(0xFFFFFFFF)), const Color(0xFFFFFFFF));
      expect(liftColor(const Color(0xFF000000)), const Color(0xFF000000));
      expect(liftColor(const Color(0xFFF0F0F0)), const Color(0xFFFFFFFF));
    });

    test('fully transparent colors are skipped', () {
      const transparent = Color(0x00336699);
      expect(liftColor(transparent), transparent);
      expect(liftColor(transparent).alpha, 0);
    });

    test('amount overrides the default lift and stays stable', () {
      const base = Color(0xFF808080);
      expect(liftColor(base).red, 140);
      expect(liftColor(base, amount: 0.5).red, 192);
      expect(liftColor(base, amount: 0), base);
      expect(liftColor(base), liftColor(base));
    });
  });

  group('EmphasisContext.stateFor', () {
    const config = EmphasisConfig();
    EmphasisContext context(
      String focus,
      EmphasisTarget target, {
      bool selfBlursOtherSeries = false,
      bool sameCoordinateSystemAsTarget = false,
    }) =>
        EmphasisContext(
          target: target,
          config: config,
          focus: focus,
          selfBlursOtherSeries: selfBlursOtherSeries,
          sameCoordinateSystemAsTarget: sameCoordinateSystemAsTarget,
        );

    test('focus none only emphasizes the target item', () {
      final ctx = context(
        EmphasisConfig.focusNone,
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      expect(ctx.stateFor(0, 1), EmphasisState.emphasis);
      expect(ctx.stateFor(0, 0), EmphasisState.normal);
      expect(ctx.stateFor(0, null), EmphasisState.normal);
      expect(ctx.stateFor(1, 0), EmphasisState.normal);
    });

    test('focus self blurs other items of the same series only', () {
      final ctx = context(
        EmphasisConfig.focusSelf,
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      expect(ctx.stateFor(0, 1), EmphasisState.emphasis);
      expect(ctx.stateFor(0, 0), EmphasisState.blur);
      expect(ctx.stateFor(0, null), EmphasisState.normal);
      expect(ctx.stateFor(1, 0), EmphasisState.normal);
    });

    test('focus self also blurs other cartesian series of the coordinate system',
        () {
      final ctx = context(
        EmphasisConfig.focusSelf,
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
        selfBlursOtherSeries: true,
      );
      expect(ctx.stateFor(0, 1), EmphasisState.emphasis);
      expect(ctx.stateFor(0, 0), EmphasisState.blur);
      expect(ctx.stateFor(1, 0), EmphasisState.blur);
      expect(ctx.stateFor(1, null), EmphasisState.blur);
    });

    test('focus series blurs other series on the same coordinate system', () {
      final ctx = context(
        EmphasisConfig.focusSeries,
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
        sameCoordinateSystemAsTarget: true,
      );
      expect(ctx.stateFor(0, 1), EmphasisState.emphasis);
      expect(ctx.stateFor(0, 0), EmphasisState.normal);
      expect(ctx.stateFor(1, 0), EmphasisState.blur);
      expect(ctx.stateFor(1, null), EmphasisState.blur);
    });

    test('focus series leaves other coordinate systems alone', () {
      final ctx = context(
        EmphasisConfig.focusSeries,
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      expect(ctx.stateFor(1, 0), EmphasisState.normal);
    });

    test('graphic scope only emphasizes series-level graphics', () {
      final ctx = context(
        EmphasisConfig.focusSelf,
        EmphasisTarget.graphic(seriesIndex: 0),
      );
      expect(ctx.stateFor(0, null), EmphasisState.emphasis);
      expect(ctx.stateFor(0, 0), EmphasisState.normal);
      expect(ctx.stateFor(0, 1), EmphasisState.normal);
    });

    test('series scope emphasizes the whole target series', () {
      final ctx = context(
        EmphasisConfig.focusSelf,
        EmphasisTarget.series(seriesIndex: 2),
      );
      expect(ctx.stateFor(2, 0), EmphasisState.emphasis);
      expect(ctx.stateFor(2, 7), EmphasisState.emphasis);
      expect(ctx.stateFor(2, null), EmphasisState.emphasis);
      expect(ctx.stateFor(1, 0), EmphasisState.normal);
    });

    test('disabled config suppresses emphasis for the target series', () {
      const disabled = EmphasisConfig(disabled: true);
      final ctx = EmphasisContext(
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
        config: disabled,
        focus: EmphasisConfig.focusSeries,
        sameCoordinateSystemAsTarget: true,
      );
      expect(ctx.stateFor(0, 0), EmphasisState.normal);
      expect(ctx.stateFor(1, 0), EmphasisState.blur);
    });
  });

  test('EmphasisTarget equality includes scope and data index', () {
    expect(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    expect(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      isNot(EmphasisTarget.item(seriesIndex: 0, dataIndex: 2)),
    );
    expect(
      EmphasisTarget.series(seriesIndex: 0),
      isNot(EmphasisTarget.item(seriesIndex: 0, dataIndex: 0)),
    );
  });
}

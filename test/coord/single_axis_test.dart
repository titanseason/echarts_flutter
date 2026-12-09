import 'dart:ui' show Locale, Rect;

import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart' show AxisType;
import 'package:echarts_flutter/src/coord/single_axis.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

/// `singleAxis` parsing and horizontal mapping contract.
///
/// Where the expected values come from: ECharts `SingleAxisModel.defaultOption` (inset defaults to 5%) and
/// `CartesainCoord`'s category half-band offset convention. The canvas is always `400 x 300`; with inset 0,
/// a domain of `100` maps to `x = 0..400`, and with category `count = 3` the centers are at `400/6`,
/// `200`, `5 * 400 / 6`.
void main() {
  const chartRect = Rect.fromLTWH(0, 0, 400, 300);

  SingleAxisCoord coordFor(
    Map<String, dynamic> option, {
    num dataMin = 0,
    num dataMax = 100,
    Rect rect = chartRect,
  }) {
    final model = SingleAxisModel.parse(option)!;
    return SingleAxisCoord.layout(
      model: model,
      chartRect: rect,
      dataMin: dataMin,
      dataMax: dataMax,
    );
  }

  group('parse', () {
    test('object and first array entry', () {
      final model = SingleAxisModel.parse(<Object?>[
        <String, dynamic>{'type': 'time', 'left': 10},
        <String, dynamic>{'type': 'category'},
      ])!;
      expect(model.type, AxisType.time);
      expect(model.left, 10);
    });

    test('missing / empty / non-map returns null', () {
      expect(SingleAxisModel.parse(null), isNull);
      expect(SingleAxisModel.parse(<Object?>[]), isNull);
      expect(SingleAxisModel.parse(42), isNull);
    });

    test('defaults match the ECharts singleAxis default option', () {
      final model = SingleAxisModel.parse(<String, dynamic>{})!;
      expect(model.type, AxisType.value);
      expect(model.position, 'bottom');
      expect(model.left, '5%');
      expect(model.top, '5%');
      expect(model.right, '5%');
      expect(model.bottom, '5%');
      expect(model.boundaryGapValue, isFalse);
    });

    test('vertical orientation and left/right position fail explicitly', () {
      expect(
        () => SingleAxisModel.parse(<String, dynamic>{'orient': 'vertical'}),
        throwsUnsupportedError,
      );
      expect(
        () => SingleAxisModel.parse(<String, dynamic>{'position': 'left'}),
        throwsUnsupportedError,
      );
      expect(
        () => SingleAxisModel.parse(<String, dynamic>{'type': 'log'}),
        throwsUnsupportedError,
      );
    });

    test('category without data warns instead of silently collapsing', () {
      final messages = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
      };
      try {
        final model =
            SingleAxisModel.parse(<String, dynamic>{'type': 'category'})!;
        expect(model.type, AxisType.category);
        expect(model.data, isNull);
        expect(
          messages.any((message) => message.contains('has no data')),
          isTrue,
        );
      } finally {
        debugPrint = original;
      }
    });

    test('singleAxis is ignored for non-themeRiver charts', () {
      final model = ChartModel.parse(<String, dynamic>{
        'singleAxis': <String, dynamic>{'orient': 'vertical'},
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a']
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1],
          },
        ],
      });
      expect(model.singleAxis, isNull);
    });
  });

  group('layout', () {
    test('value axis maps min..max to the axis rect', () {
      final coord = coordFor(<String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
        'type': 'value',
        'min': 0,
        'max': 100,
      });
      expect(coord.rect, chartRect);
      expect(coord.xToPixel(0), closeTo(0, 1e-9));
      expect(coord.xToPixel(50), closeTo(200, 1e-9));
      expect(coord.xToPixel(100), closeTo(400, 1e-9));
    });

    test('time axis accepts date strings and maps to pixels', () {
      final start = DateTime.utc(2015, 11, 8);
      final end = DateTime.utc(2015, 11, 18);
      final coord = coordFor(
        <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
          'type': 'time',
          'useUTC': true,
          'min': '2015/11/08',
          'max': '2015/11/18',
        },
        dataMin: start.millisecondsSinceEpoch,
        dataMax: end.millisecondsSinceEpoch,
      );
      expect(coord.xToPixel(start.millisecondsSinceEpoch), closeTo(0, 1e-6));
      expect(coord.xToPixel(end.millisecondsSinceEpoch), closeTo(400, 1e-6));
      expect(
        coord.xToPixel(
          start.add(const Duration(days: 5)).millisecondsSinceEpoch,
        ),
        closeTo(200, 1e-6),
      );
    });

    test('time axis locale localizes month labels', () {
      final start = DateTime.utc(2015, 1, 1);
      final end = DateTime.utc(2015, 7, 1);
      SingleAxisCoord layout(Locale locale) => SingleAxisCoord.layout(
            model: SingleAxisModel.parse(<String, dynamic>{
              'left': 0,
              'right': 0,
              'top': 0,
              'bottom': 0,
              'type': 'time',
            })!,
            chartRect: chartRect,
            dataMin: start.millisecondsSinceEpoch,
            dataMax: end.millisecondsSinceEpoch,
            locale: locale,
          );
      final List<String> zhLabels = layout(const Locale('zh'))
          .scale
          .ticks()
          .map((tick) => tick.label)
          .toList();
      final List<String> enLabels =
          layout(const Locale('en')).scale.ticks().map((t) => t.label).toList();
      expect(zhLabels, contains('2月'));
      expect(enLabels, contains('Feb'));
    });

    test('category axis uses half-band centers and exposes band width', () {
      final coord = coordFor(<String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      });
      expect(coord.bandWidth, closeTo(400 / 3, 1e-9));
      expect(coord.xToPixel(0), closeTo(400 / 6, 1e-9));
      expect(coord.xToPixel(1), closeTo(200, 1e-9));
      expect(coord.xToPixel(2), closeTo(5 * 400 / 6, 1e-9));
      expect(coord.tickCoords(), hasLength(4));
    });

    test('dataMin / dataMax resolve to the supplied data extent', () {
      final coord = coordFor(
        <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
          'min': 'dataMin',
          'max': 'dataMax',
        },
        dataMin: 10,
        dataMax: 30,
      );
      expect(coord.xToPixel(10), closeTo(0, 1e-9));
      expect(coord.xToPixel(20), closeTo(200, 1e-9));
      expect(coord.xToPixel(30), closeTo(400, 1e-9));
    });

    test('px / percent insets position the axis rect', () {
      final coord = coordFor(<String, dynamic>{
        'left': '10%',
        'right': 20,
        'top': 50,
        'bottom': '10%',
      });
      expect(coord.rect.left, closeTo(40, 1e-9));
      expect(coord.rect.right, closeTo(380, 1e-9));
      expect(coord.rect.top, closeTo(50, 1e-9));
      expect(coord.rect.bottom, closeTo(270, 1e-9));
    });

    test('inverse flips the horizontal direction', () {
      final coord = coordFor(<String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
        'min': 0,
        'max': 100,
        'inverse': true,
      });
      expect(coord.xToPixel(0), closeTo(400, 1e-9));
      expect(coord.xToPixel(100), closeTo(0, 1e-9));
    });

    test('invalid chart size degrades to an empty rect', () {
      final coord = coordFor(
        <String, dynamic>{'left': 0, 'right': 0, 'top': 0, 'bottom': 0},
        rect: Rect.zero,
      );
      expect(coord.rect, Rect.zero);
      expect(coord.xToPixel(50).isFinite, isTrue);
    });

    test('date parsing helper rejects malformed strings', () {
      expect(parseSingleAxisTime('2015/11/08'), isNotNull);
      expect(parseSingleAxisTime('not-a-date'), isNull);
      expect(parseSingleAxisTime(double.nan), isNull);
      expect(parseSingleAxisValue('12.5'), 12.5);
      expect(parseSingleAxisValue('  '), isNull);
    });
  });
}

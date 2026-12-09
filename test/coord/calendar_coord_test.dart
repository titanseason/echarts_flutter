import 'dart:ui' show Locale, Offset, Rect, Size;

import 'package:echarts_flutter/src/coord/calendar_coord.dart';
import 'package:echarts_flutter/src/coord/calendar_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Calendar coordinate system (SP6-B4) parsing and pixel-mapping contract.
///
/// **Invariants**
/// - `range`'s three shorthands (year / month / day) and array endpoints are normalized per ECharts
///   `Calendar.ts#_initRangeOption`; array endpoints take the **period start**,
///   so `['2017-01', '2017-02']` is Jan 1 to Feb 1, not whole months.
/// - Horizontal: weeks grow along x, weekdays along y; vertical swaps them.
/// - One cell per day, cell center = `rect.left + (week + 0.5) * cellWidth`.
/// - Dates outside range return `null`, never clamped to a boundary cell (avoids silent misalignment).
void main() {
  CalendarModel parse(Map<String, dynamic> raw) => CalendarModel.parse(raw);

  group('CalendarModel range parsing', () {
    test('a four-digit year expands to Jan 1 .. Dec 31', () {
      final model = parse(<String, dynamic>{'range': '2017'});
      expect(model.start.formatted, '2017-01-01');
      expect(model.end.formatted, '2017-12-31');
    });

    test('year-month expands to the whole month', () {
      expect(
        parse(<String, dynamic>{'range': '2017-02'}).end.formatted,
        '2017-02-28',
      );
      expect(
        parse(<String, dynamic>{'range': '2016-02'}).end.formatted,
        '2016-02-29',
      );
    });

    test('a full date is a single day', () {
      final model = parse(<String, dynamic>{'range': '2017-02-03'});
      expect(model.start.formatted, '2017-02-03');
      expect(model.end.formatted, '2017-02-03');
    });

    test('single-element array behaves like the scalar form', () {
      final model = parse(<String, dynamic>{
        'range': <String>['2017-02'],
      });
      expect(model.start.formatted, '2017-02-01');
      expect(model.end.formatted, '2017-02-28');
    });

    test('array endpoints use the period start', () {
      final model = parse(<String, dynamic>{
        'range': <String>['2017-01', '2017-02'],
      });
      expect(model.start.formatted, '2017-01-01');
      expect(model.end.formatted, '2017-02-01');
    });

    test('numeric years and DateTime endpoints are accepted', () {
      expect(
        parse(<String, dynamic>{'range': 2017}).end.formatted,
        '2017-12-31',
      );
      final model = parse(<String, dynamic>{
        'range': <Object>[DateTime(2017, 3, 1), DateTime(2017, 3, 5)],
      });
      expect(model.start.formatted, '2017-03-01');
      expect(model.end.formatted, '2017-03-05');
    });

    test('reversed ranges are normalized instead of rejected', () {
      final model = parse(<String, dynamic>{
        'range': <String>['2017-03-10', '2017-03-01'],
      });
      expect(model.start.formatted, '2017-03-01');
      expect(model.end.formatted, '2017-03-10');
    });

    test('unsupported range shapes fail explicitly', () {
      for (final Object? range in <Object?>[
        <String>['2017-01-01', '2017-02-01', '2017-03-01'],
        <Object?>[],
        'not-a-date',
        true,
        12.5,
      ]) {
        expect(
          () => parse(<String, dynamic>{'range': range}),
          throwsA(isA<UnsupportedError>()),
          reason: 'range = $range',
        );
      }
      expect(
        () => parse(const <String, dynamic>{}),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('a one-element calendar array is normalized to a single calendar', () {
      final model = CalendarModel.parse(<Object?>[
        <String, dynamic>{'range': '2017'},
      ]);
      expect(model.start.formatted, '2017-01-01');
      expect(model.end.formatted, '2017-12-31');
    });

    test('multiple calendars are explicitly unsupported', () {
      expect(
        () => CalendarModel.parse(<Object?>[
          <String, dynamic>{'range': '2017'},
          <String, dynamic>{'range': '2016'},
        ]),
        throwsA(isA<UnsupportedError>()),
      );
      expect(
        () => CalendarModel.parse(const <Object?>[]),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('cellSize normalizes number / one-element / auto forms', () {
      final square = parse(<String, dynamic>{
        'range': '2017',
        'cellSize': 12,
      });
      expect(square.cellWidth, 12);
      expect(square.cellHeight, 12);

      final duplicate = parse(<String, dynamic>{
        'range': '2017',
        'cellSize': <Object>[13],
      });
      expect(duplicate.cellWidth, 13);
      expect(duplicate.cellHeight, 13);

      final auto = parse(<String, dynamic>{
        'range': '2017',
        'cellSize': <Object>['auto', 13],
      });
      expect(auto.cellWidth, isNull);
      expect(auto.cellHeight, 13);

      expect(
        () => parse(<String, dynamic>{
          'range': '2017',
          'cellSize': <Object>[1, 2, 3],
        }),
        throwsA(isA<UnsupportedError>()),
      );
      expect(
        () => parse(<String, dynamic>{'range': '2017', 'cellSize': '12'}),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('orient and label defaults follow ECharts', () {
      final model = parse(<String, dynamic>{'range': '2017'});
      expect(model.orient, CalendarOrient.horizontal);
      expect(model.dayLabel.show, isTrue);
      expect(model.dayLabel.firstDay, 0);
      expect(model.monthLabel.show, isTrue);
      expect(model.yearLabel.show, isTrue);
      expect(model.splitLineShow, isTrue);
      expect(
        model.dayLabel.names,
        <String>['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'],
      );
      expect(model.monthLabel.names.first, 'Jan');
      // Default names follow the Locale: zh is Chinese, en is English.
      expect(model.dayLabel.namesFor(const Locale('en')).first, 'Sun');
      expect(
        model.dayLabel.namesFor(const Locale('zh')),
        <String>['日', '一', '二', '三', '四', '五', '六'],
      );
      expect(model.monthLabel.namesFor(const Locale('zh')).first, '1月');
      expect(model.monthLabel.namesFor(const Locale('zh', 'CN')).first, '1月');
      expect(model.monthLabel.namesFor(const Locale('fr')).first, 'Jan');
      // ECharts label margins: day / month 10, year 30.
      expect(model.dayLabel.margin.value, 10);
      expect(model.monthLabel.margin.value, 10);
      expect(model.yearLabel.margin.value, 30);
      // ECharts neutral10 item border is theme-derived; the model keeps null.
      expect(model.itemBorderColor, isNull);
      expect(model.itemBorderWidth, 1);
    });

    test('cn nameMap provides Chinese day / month labels', () {
      final model = parse(<String, dynamic>{
        'range': '2017',
        'dayLabel': <String, dynamic>{'nameMap': 'cn'},
        'monthLabel': <String, dynamic>{'nameMap': 'cn'},
      });
      expect(model.dayLabel.names, <String>['日', '一', '二', '三', '四', '五', '六']);
      expect(model.monthLabel.names.first, '1月');
      // An explicit nameMap wins over the host Locale.
      expect(model.dayLabel.namesFor(const Locale('en')).first, '日');
      expect(model.monthLabel.namesFor(const Locale('en')).first, '1月');
    });

    test('explicit en nameMap wins over a zh Locale', () {
      final model = parse(<String, dynamic>{
        'range': '2017',
        'dayLabel': <String, dynamic>{'nameMap': 'en'},
        'monthLabel': <String, dynamic>{'nameMap': 'EN'},
      });
      expect(model.dayLabel.namesFor(const Locale('zh')).first, 'Sun');
      expect(model.monthLabel.namesFor(const Locale('zh')).first, 'Jan');
    });

    test('array nameMap outranks Locale and pads gaps with English names', () {
      final model = parse(<String, dynamic>{
        'range': '2017',
        'dayLabel': <String, dynamic>{
          'nameMap': <String>['D0', 'D1'],
        },
        'monthLabel': <String, dynamic>{
          'nameMap': <String>['M1', 'M2', 'M3'],
        },
      });
      expect(model.dayLabel.hasExplicitNameMap, isTrue);
      expect(
        model.dayLabel.namesFor(const Locale('zh')).take(4),
        <String>['D0', 'D1', 'Tue', 'Wed'],
      );
      expect(
        model.monthLabel.namesFor(const Locale('zh')).take(4),
        <String>['M1', 'M2', 'M3', 'Apr'],
      );
      expect(model.dayLabel.names, model.dayLabel.namesFor(const Locale('zh')));
    });

    test('unsupported orient / firstDay fail explicitly', () {
      expect(
        () => parse(<String, dynamic>{'range': '2017', 'orient': 'diagonal'}),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => parse(<String, dynamic>{
          'range': '2017',
          'dayLabel': <String, dynamic>{'firstDay': 9},
        }),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('CalendarCoord layout', () {
    CalendarCoord layout(
      Map<String, dynamic> calendar, {
      Size size = const Size(400, 300),
    }) {
      return CalendarCoord.layout(
        model: parse(calendar),
        chartRect: Offset.zero & size,
      );
    }

    test('locale defaults to English and is retained on the coord', () {
      final en = layout(<String, dynamic>{'range': '2017'});
      expect(en.locale, const Locale('en'));

      final zh = CalendarCoord.layout(
        model: parse(<String, dynamic>{'range': '2017'}),
        chartRect: Offset.zero & const Size(400, 300),
        locale: const Locale('zh', 'CN'),
      );
      expect(zh.locale.languageCode, 'zh');
      expect(zh.locale.countryCode, 'CN');
    });

    test('horizontal: week grows on x, weekday on y', () {
      final coord = layout(<String, dynamic>{
        'range': <String>['2017-01-01', '2017-01-31'],
        'cellSize': 20,
        'left': 10,
        'top': 20,
      });

      expect(coord.rect, const Rect.fromLTRB(10, 20, 110, 160));
      expect(coord.weeks, 5);
      expect(coord.cellWidth, 20);
      expect(coord.cellHeight, 20);

      // 2017-01-01 is a Sunday (firstDay = 0 -> day 0, week 0).
      expect(coord.toPixel('2017-01-01'), const Offset(20, 30));
      expect(coord.toPixel('2017-01-02'), const Offset(20, 50));
      expect(coord.toPixel('2017-01-08'), const Offset(40, 30));
      expect(coord.toPixel('2017-01-31'), const Offset(100, 70));
      expect(
        coord.cellRect('2017-01-01'),
        const Rect.fromLTWH(10, 20, 20, 20),
      );
    });

    test('vertical: weekday grows on x, week on y', () {
      final coord = layout(<String, dynamic>{
        'range': <String>['2017-01-01', '2017-01-31'],
        'orient': 'vertical',
        'cellSize': 20,
        'left': 10,
        'top': 20,
      });

      expect(coord.rect, const Rect.fromLTRB(10, 20, 150, 120));
      expect(coord.toPixel('2017-01-01'), const Offset(20, 30));
      expect(coord.toPixel('2017-01-02'), const Offset(40, 30));
      expect(coord.toPixel('2017-01-08'), const Offset(20, 50));
    });

    test('auto width divides the box by the week count', () {
      final coord = layout(
        <String, dynamic>{
          'range': '2017',
          'cellSize': <Object>['auto', 13],
          'left': 0,
          'right': 0,
          'top': 0,
        },
      );

      expect(coord.weeks, 53);
      expect(coord.rect.left, 0);
      expect(coord.rect.top, 0);
      expect(coord.rect.width, closeTo(400, 1e-9));
      expect(coord.rect.height, closeTo(91, 1e-9));
      expect(coord.cellWidth, closeTo(400 / 53, 1e-9));
      expect(coord.cellHeight, 13);
      expect(coord.toPixel('2017-01-01')!.dx, closeTo(200 / 53, 1e-9));
      expect(coord.toPixel('2017-01-01')!.dy, closeTo(6.5, 1e-9));
    });

    test('right-only inset with a fixed cellSize keeps the cell size', () {
      // ECharts `sizeCalculable(raw)` only looks at user-explicit fields: writing only right does not make
      // a fixed cellSize fall back to auto; the width is still 53 * 20.
      final coord = layout(<String, dynamic>{
        'range': '2017',
        'cellSize': 20,
        'right': 5,
      });
      expect(coord.cellWidth, 20);
      expect(coord.rect.width, closeTo(1060, 1e-9));
      expect(coord.rect.left, 80);
    });

    test('firstDay shifts the weekday rows and the week count', () {
      final coord = layout(<String, dynamic>{
        'range': <String>['2017-01-01', '2017-01-31'],
        'cellSize': 20,
        'left': 0,
        'top': 0,
        'dayLabel': <String, dynamic>{'firstDay': 1},
      });

      // 2017-01-01 is a Sunday; with firstDay = 1 (Monday) it lands on row 6.
      expect(coord.weeks, 6);
      expect(coord.toPixel('2017-01-01'), const Offset(10, 130));
      expect(coord.toPixel('2017-01-02'), const Offset(30, 10));
    });

    test('dates outside the range are null, never clamped', () {
      final coord = layout(<String, dynamic>{
        'range': '2017-01-01',
        'cellSize': 20,
      });
      expect(coord.toPixel('2016-12-31'), isNull);
      expect(coord.toPixel('2017-02-01'), isNull);
      expect(coord.cellRect('2018-01-01'), isNull);
      expect(coord.dateInfo('2017-1-1')!.formatted, '2017-01-01');
      expect(
        coord.dateInfo('2017-01-01T12:30:00')!.formatted,
        '2017-01-01',
      );
      expect(coord.dateInfo('bad'), isNull);
    });

    test('percentage insets resolve against the chart size', () {
      final coord = layout(<String, dynamic>{
        'range': '2017-01-01',
        'cellSize': 20,
        'left': '10%',
        'top': '20%',
      });
      expect(coord.rect.left, closeTo(40, 1e-9));
      expect(coord.rect.top, closeTo(60, 1e-9));
    });

    test('a cross-year range exposes both month spans', () {
      final coord = layout(<String, dynamic>{
        'range': <String>['2016-12-01', '2017-01-31'],
        'cellSize': 20,
        'left': 0,
        'top': 0,
      });
      expect(
        <int>[for (final span in coord.monthSpans) span.month],
        <int>[12, 1],
      );
      expect(coord.start.year, 2016);
      expect(coord.end.year, 2017);
    });

    test('month spans end on the first firstDay on/after the terminator', () {
      final coord = layout(<String, dynamic>{
        'range': '2017',
        'cellSize': 20,
        'left': 0,
        'top': 0,
      });

      // 2017-02-01 is a Wednesday: weekOf = 4, next firstDay (Sunday) is week 5.
      expect(coord.monthSpans.first.startWeek, 0);
      expect(coord.monthSpans.first.endWeek, 5);
      expect(coord.monthSpans.first.centerWeek, 2.5);
      // 2018-01-01 is a Monday: weekOf = 52, next firstDay is week 53.
      expect(coord.weeks, 53);
      expect(coord.monthSpans.last.endWeek, coord.weeks);
    });

    test('firstDay alignment also applies to a partial-month range', () {
      final coord = layout(<String, dynamic>{
        'range': <String>['2017-01-01', '2017-01-31'],
        'cellSize': 20,
        'left': 0,
        'top': 0,
        'dayLabel': <String, dynamic>{'firstDay': 1},
      });

      expect(coord.weeks, 6);
      // 2017-02-01 is Wednesday; with firstDay = Monday the next firstDay is
      // week 6 (the calendar's last week).
      expect(coord.monthSpans.single.endWeek, coord.weeks);
    });

    test('centered placement follows left: center / top: middle', () {
      final coord = layout(<String, dynamic>{
        'range': <String>['2017-01-01', '2017-01-31'],
        'cellSize': 20,
        'left': 'center',
        'top': 'middle',
      });
      expect(coord.rect.left, closeTo(150, 1e-9));
      expect(coord.rect.top, closeTo(80, 1e-9));
    });
  });
}

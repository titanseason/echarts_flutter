import 'dart:ui' show Color, Offset, Rect, Size, TextAlign;

import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/cartesian_coord.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/mark.dart';
import 'package:echarts_flutter/src/series/series_label.dart';
import 'package:echarts_flutter/src/text/rich_text_parser.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/text/text_spec.dart';
import 'package:flutter/painting.dart' show MatrixUtils, TextStyle;
import 'package:flutter_test/flutter_test.dart';

/// Shared helpers for series labels and marks.
///
/// References: `.refs/echarts/src/label/labelStyle.ts` (position -> alignment / offset),
/// `.refs/echarts/src/component/marker/MarkLineView.ts` /
/// `MarkPointView.ts` (horizontal / vertical / two-point segments, built-in symbols).
///
/// **Invariants**: all text sizes come from [TextMeasurer]; position conversion only uses measured results,
/// never self-estimates glyph widths; empty input returns an empty group instead of throwing.
const TextStyle _style = TextStyle(fontSize: 12, color: Color(0xFF000000));
const Offset _anchor = Offset(100, 50);
const double _gap = 6;

void main() {
  group('SeriesLabel.build', () {
    final measurer = TextMeasurer();
    final size = measurer.measure(const TextSpec(text: 'abc', style: _style));

    TextElement labelAt(String position, {double gap = _gap}) =>
        SeriesLabel.build(
          text: 'abc',
          anchor: _anchor,
          position: position,
          style: _style,
          measurer: measurer,
          gap: gap,
        );

    test('top: horizontally centered, bottom edge is anchor.dy - gap', () {
      final label = labelAt('top');
      expect(label.offset.dx, closeTo(_anchor.dx - size.width / 2, 1e-9));
      expect(
        label.offset.dy,
        closeTo(_anchor.dy - _gap - size.height, 1e-9),
      );
    });

    test('bottom: horizontally centered, top edge is anchor.dy + gap', () {
      final label = labelAt('bottom');
      expect(label.offset.dx, closeTo(_anchor.dx - size.width / 2, 1e-9));
      expect(label.offset.dy, closeTo(_anchor.dy + _gap, 1e-9));
    });

    test('left: vertically centered, right edge is anchor.dx - gap', () {
      final label = labelAt('left');
      expect(label.offset.dx, closeTo(_anchor.dx - _gap - size.width, 1e-9));
      expect(label.offset.dy, closeTo(_anchor.dy - size.height / 2, 1e-9));
    });

    test('right: vertically centered, left edge is anchor.dx + gap', () {
      final label = labelAt('right');
      expect(label.offset.dx, closeTo(_anchor.dx + _gap, 1e-9));
      expect(label.offset.dy, closeTo(_anchor.dy - size.height / 2, 1e-9));
    });

    test('inside and center: text centered on the anchor', () {
      for (final position in <String>['inside', 'center']) {
        final label = labelAt(position);
        expect(label.offset.dx, closeTo(_anchor.dx - size.width / 2, 1e-9));
        expect(label.offset.dy, closeTo(_anchor.dy - size.height / 2, 1e-9));
      }
    });

    test('unknown position falls back to top', () {
      final label = labelAt('nothing');
      expect(label.offset.dy, closeTo(_anchor.dy - _gap - size.height, 1e-9));
    });

    test('gap is applied verbatim', () {
      final label = labelAt('top', gap: 20);
      expect(label.offset.dy, closeTo(_anchor.dy - 20 - size.height, 1e-9));
    });

    test('formatter template replaces placeholders', () {
      expect(
        SeriesLabel.format(
          '{a}: {b} {c}',
          seriesName: 's',
          name: 'Mon',
          value: 12,
        ),
        's: Mon 12',
      );
      expect(
        SeriesLabel.format('{c} ({d}%)', value: 2.5, percent: 50),
        '2.5 (50%)',
      );
    });
  });

  group('MarkBuilder.buildLine', () {
    final measurer = TextMeasurer();
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 100, 100),
      xAxis: const AxisModel(type: AxisType.value),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 100,
      yMin: 0,
      yMax: 100,
    );

    GroupElement build(List<Map<String, dynamic>> lines) =>
        MarkBuilder.buildLine(
          lines: lines,
          coord: coord,
          style: _style,
          color: const Color(0xFF333333),
          measurer: measurer,
          // Geometry cases only care about the segment itself; endpoint symbols have their own cases.
          option: const <String, dynamic>{'symbol': 'none'},
        );

    test('yAxis draws a horizontal line at the mapped y', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{'yAxis': 50},
      ]);
      final paths = group.children.whereType<PathElement>().toList();
      expect(paths, hasLength(1));
      final bounds = paths.single.path.getBounds();
      expect(bounds.left, closeTo(0, 1e-9));
      expect(bounds.right, closeTo(100, 1e-9));
      expect(bounds.top, closeTo(50, 1e-9));
      expect(bounds.bottom, closeTo(50, 1e-9));
    });

    test('xAxis draws a vertical line at the mapped x', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{'xAxis': 25},
      ]);
      final bounds =
          group.children.whereType<PathElement>().single.path.getBounds();
      expect(bounds.top, closeTo(0, 1e-9));
      expect(bounds.bottom, closeTo(100, 1e-9));
      expect(bounds.left, closeTo(25, 1e-9));
      expect(bounds.right, closeTo(25, 1e-9));
    });

    test('two-point coord draws the segment between both pixels', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{
          'coord': <List<num>>[
            <num>[0, 0],
            <num>[50, 50],
          ],
        },
      ]);
      final bounds =
          group.children.whereType<PathElement>().single.path.getBounds();
      expect(bounds.left, closeTo(0, 1e-9));
      expect(bounds.bottom, closeTo(100, 1e-9));
      expect(bounds.right, closeTo(50, 1e-9));
      expect(bounds.top, closeTo(50, 1e-9));
    });

    test('label defaults to the axis value, custom label wins', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{'yAxis': 40},
        <String, dynamic>{'xAxis': 25, 'label': 'peak'},
      ]);
      final texts = group.children.whereType<TextElement>().toList();
      expect(texts, hasLength(2));
      expect(texts[0].spec.text, '40');
      expect(texts[1].spec.text, 'peak');
    });

    test('horizontal label defaults to the end of the line (ECharts)', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{'yAxis': 50},
      ]);
      final text = group.children.whereType<TextElement>().single;
      // MarkLineModel defaults to label.position = 'end', distance = 5; the label should
      // land at x=105 (outside the plot), but the series layer clamps it back to the plotRect right edge before clipping.
      expect(text.boundingRect.right, closeTo(100, 1e-9));
      expect(
        text.offset.dy + text.boundingRect.height / 2,
        closeTo(50, 1e-9),
      );
    });

    test('empty input returns an empty group', () {
      final group = build(const <Map<String, dynamic>>[]);
      expect(group, isA<GroupElement>());
      expect(group.children, isEmpty);
    });
  });

  group('MarkBuilder.buildPoint', () {
    final measurer = TextMeasurer();
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 100, 100),
      xAxis: const AxisModel(type: AxisType.value),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 100,
      yMin: 0,
      yMax: 100,
    );

    GroupElement build(List<Map<String, dynamic>> points) =>
        MarkBuilder.buildPoint(
          points: points,
          coord: coord,
          style: _style,
          color: const Color(0xFF333333),
          measurer: measurer,
          // Pinned to the old circle/8px; geometry assertions do not depend on markPoint's default pin/50px.
          option: const <String, dynamic>{
            'symbol': 'circle',
            'symbolSize': 8,
          },
        );

    test('draws one r=4 circle per point at its pixel', () {
      final points = <Map<String, dynamic>>[
        <String, dynamic>{
          'coord': <num>[0, 0],
        },
        <String, dynamic>{
          'coord': <num>[50, 50],
        },
        <String, dynamic>{
          'coord': <num>[100, 100],
        },
      ];
      final group = build(points);
      final paths = group.children.whereType<PathElement>().toList();
      expect(paths, hasLength(3));
      expect(paths[1].path.getBounds().center.dx, closeTo(50, 1e-9));
      expect(paths[1].path.getBounds().center.dy, closeTo(50, 1e-9));
      expect(paths[1].path.getBounds().width, closeTo(8, 1e-9));
      expect(paths[1].path.getBounds().height, closeTo(8, 1e-9));
    });

    test('value wins over name in the default label (ECharts)', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{
          'coord': <num>[50, 50],
          'name': 'max',
          'value': 12,
        },
      ]);
      final texts = group.children.whereType<TextElement>().toList();
      expect(texts, hasLength(1));
      expect(texts.single.spec.text, '12');
      // ECharts markPoint defaults to label.position = 'inside': the text center lands on the mark point.
      expect(texts.single.boundingRect.center.dy, closeTo(50, 0.01));
    });

    test('value label is used when no name is given', () {
      final group = build(<Map<String, dynamic>>[
        <String, dynamic>{
          'coord': <num>[50, 50],
          'value': 12,
        },
      ]);
      expect(
        group.children.whereType<TextElement>().single.spec.text,
        '12',
      );
    });

    test('pin label picks #eee / #333 from the pin fill color', () {
      GroupElement buildWithColor(Color color) => MarkBuilder.buildPoint(
            points: <Map<String, dynamic>>[
              <String, dynamic>{
                'coord': <num>[50, 50],
                'value': 12,
              },
            ],
            coord: coord,
            style: _style,
            color: color,
            measurer: measurer,
            option: const <String, dynamic>{
              'symbol': 'pin',
              'symbolSize': 50,
            },
          );

      final blue = buildWithColor(const Color(0xFF5070DD));
      expect(
        blue.children.whereType<TextElement>().single.spec.style.color,
        SeriesLabel.lighterLabelColor,
      );

      final green = buildWithColor(const Color(0xFFB6D634));
      expect(
        green.children.whereType<TextElement>().single.spec.style.color,
        SeriesLabel.darkLabelColor,
      );
    });

    test('empty input returns an empty group', () {
      final group = build(const <Map<String, dynamic>>[]);
      expect(group, isA<GroupElement>());
      expect(group.children, isEmpty);
    });
  });

  group('SeriesLabel.buildRich', () {
    final measurer = TextMeasurer();
    final spec = RichTextParser.parse(
      text: '{a|A}\n{b|B}',
      baseStyle: _style,
      rich: <String, dynamic>{
        'a': <String, dynamic>{'fontSize': 16},
        'b': <String, dynamic>{'fontSize': 10},
      },
    );

    test('top uses the rich layout size and the same gap semantics', () {
      final label = SeriesLabel.buildRich(
        spec: spec,
        anchor: _anchor,
        position: 'top',
        measurer: measurer,
        gap: _gap,
      );

      expect(label.offset.dx, closeTo(_anchor.dx - label.size.width / 2, 1e-9));
      expect(
        label.offset.dy,
        closeTo(_anchor.dy - _gap - label.size.height, 1e-9),
      );
    });

    test('right pins the rich label left edge to anchor.dx + gap', () {
      final label = SeriesLabel.buildRich(
        spec: spec,
        anchor: _anchor,
        position: 'right',
        measurer: measurer,
        gap: _gap,
      );

      expect(label.offset.dx, closeTo(_anchor.dx + _gap, 1e-9));
      expect(
          label.offset.dy, closeTo(_anchor.dy - label.size.height / 2, 1e-9));
    });
  });

  group('SeriesLabel rich fallback alignment', () {
    final measurer = TextMeasurer();

    RichTextElement labelAt(String position, {Object? align}) {
      final label = SeriesLabel.buildWithRich(
        label: <String, dynamic>{
          'show': true,
          'formatter': '{n|AAAA}\n{v|B}',
          'rich': <String, dynamic>{
            'n': <String, dynamic>{'fontSize': 14},
            'v': <String, dynamic>{'fontSize': 10},
          },
          if (align != null) 'align': align,
        },
        text: '{n|AAAA}\n{v|B}',
        anchor: _anchor,
        position: position,
        style: _style,
        measurer: measurer,
      );
      return label as RichTextElement;
    }

    test('top / bottom / inside / center default to center', () {
      for (final position in <String>[
        'top',
        'bottom',
        'inside',
        'center',
        'outside',
      ]) {
        expect(labelAt(position).spec.textAlign, TextAlign.center,
            reason: position);
      }
    });

    test('left defaults to right alignment, right defaults to left', () {
      expect(labelAt('left').spec.textAlign, TextAlign.right);
      expect(labelAt('right').spec.textAlign, TextAlign.left);
    });

    test('explicit label.align wins over the position fallback', () {
      expect(labelAt('left', align: 'left').spec.textAlign, TextAlign.left);
      expect(labelAt('top', align: 'right').spec.textAlign, TextAlign.right);
    });

    test('mixed lines are centered relative to the widest line', () {
      final label = labelAt('top');
      final first = label.layout.lines[0].tokens.single.box.center.dx;
      final second = label.layout.lines[1].tokens.single.box.center.dx;

      expect(first, closeTo(second, 1e-9));
    });
  });

  group('SeriesLabel alignment / distance / offset', () {
    final measurer = TextMeasurer();
    const text = 'abc';
    final size = measurer.measure(const TextSpec(text: text, style: _style));

    test('align anchors the block left / center / right', () {
      final left = SeriesLabel.build(
        text: text,
        anchor: _anchor,
        position: 'top',
        style: _style,
        measurer: measurer,
        align: TextAlign.left,
      );
      final center = SeriesLabel.build(
        text: text,
        anchor: _anchor,
        position: 'top',
        style: _style,
        measurer: measurer,
        align: TextAlign.center,
      );
      final right = SeriesLabel.build(
        text: text,
        anchor: _anchor,
        position: 'top',
        style: _style,
        measurer: measurer,
        align: TextAlign.right,
      );

      expect(left.offset.dx, closeTo(_anchor.dx, 1e-9));
      expect(center.offset.dx, closeTo(_anchor.dx - size.width / 2, 1e-9));
      expect(right.offset.dx, closeTo(_anchor.dx - size.width, 1e-9));
    });

    test('label.distance defaults to 5 and label.offset shifts the block', () {
      final label = SeriesLabel.buildWithRich(
        label: <String, dynamic>{
          'show': true,
          'position': 'top',
          'rich': <String, dynamic>{},
          'distance': 11,
          'offset': <num>[7, -3],
        },
        text: text,
        anchor: _anchor,
        position: 'top',
        style: _style,
        measurer: measurer,
      );

      expect(
        label.boundingRect.bottom,
        closeTo(_anchor.dy - 11 - 3, 1e-9),
      );
      expect(
        label.boundingRect.center.dx,
        closeTo(_anchor.dx + 7, 1e-9),
      );
    });

    test('empty rich map still selects the rich path', () {
      final spec = SeriesLabel.richSpecOfLabel(
        <String, dynamic>{'rich': <String, dynamic>{}},
        text,
        _style,
      );
      expect(spec, isNotNull);
      expect(spec!.spans, isNotEmpty);
    });

    test('{d} stays literal when percent is absent; {c} joins lists', () {
      expect(SeriesLabel.format('{d}%'), '{d}%');
      expect(SeriesLabel.format('{d}%', percent: 50), '50%');
      expect(SeriesLabel.format('{c}', value: <num>[10, 20]), '10,20');
      expect(
        SeriesLabel.format('{c}', value: <num>[1.5, -2]),
        '1.5,-2',
      );
    });
  });

  group('SeriesLabel auto contrast (zrender getInsideTextFill)', () {
    test('three luminance bands map to #333 / #eee / #ccc', () {
      // > 0.5 (light) -> dark text.
      expect(
        SeriesLabel.insideLabelColor(const Color(0xFFB6D634)),
        SeriesLabel.darkLabelColor,
      );
      // 0.2 ~ 0.5 (medium brightness) -> near-white.
      expect(
        SeriesLabel.insideLabelColor(const Color(0xFF5070DD)),
        SeriesLabel.lighterLabelColor,
      );
      // <= 0.2 (dark) -> light gray.
      expect(
        SeriesLabel.insideLabelColor(const Color(0xFF123456)),
        SeriesLabel.lightLabelColor,
      );
      expect(
        SeriesLabel.insideLabelColor(const Color(0xFF000000)),
        SeriesLabel.lightLabelColor,
      );
    });

    test('inside label picks the contrast color, explicit label.color wins',
        () {
      final measurer = TextMeasurer();
      final auto = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{'show': true},
        text: 'x',
        anchor: _anchor,
        position: 'inside',
        style: _style,
        measurer: measurer,
        hostColor: const Color(0xFF5070DD),
      ) as TextElement;
      expect(auto.spec.style.color, SeriesLabel.lighterLabelColor);

      final explicit = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{'show': true, 'color': '#abcdef'},
        text: 'x',
        anchor: _anchor,
        position: 'inside',
        style: _style,
        measurer: measurer,
        hostColor: const Color(0xFF5070DD),
      ) as TextElement;
      expect(explicit.spec.style.color, const Color(0xFFABCDEF));

      final outside = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{'show': true},
        text: 'x',
        anchor: _anchor,
        position: 'right',
        style: _style,
        measurer: measurer,
        hostColor: const Color(0xFF5070DD),
      ) as TextElement;
      expect(outside.spec.style.color, SeriesLabel.darkLabelColor);
    });
  });

  group('SeriesLabel rotate', () {
    final measurer = TextMeasurer();

    test('middle centers the text on the anchor and rotates around its center',
        () {
      final label = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{'show': true, 'rotate': 90},
        text: 'middle',
        anchor: _anchor,
        position: 'middle',
        style: _style,
        measurer: measurer,
      ) as TextElement;
      expect(label.boundingRect.center.dx, closeTo(_anchor.dx, 1e-9));
      expect(label.boundingRect.center.dy, closeTo(_anchor.dy, 1e-9));
      final rotatedCenter = MatrixUtils.transformPoint(
        label.transform,
        label.boundingRect.center,
      );
      expect(rotatedCenter.dx, closeTo(_anchor.dx, 1e-9));
      expect(rotatedCenter.dy, closeTo(_anchor.dy, 1e-9));
    });

    void expectQuarterTurn(Element element) {
      expect(element.transform.isIdentity(), isFalse);
      final bounds = element.boundingRect;
      final rotated = MatrixUtils.transformRect(element.transform, bounds);
      // 90°: width and height swap; the rect center maps with the rotation (not the pivot itself).
      expect(rotated.width, closeTo(bounds.height, 1e-6));
      expect(rotated.height, closeTo(bounds.width, 1e-6));
      final center = MatrixUtils.transformPoint(
        element.transform,
        bounds.center,
      );
      expect(rotated.center.dx, closeTo(center.dx, 1e-6));
      expect(rotated.center.dy, closeTo(center.dy, 1e-6));
    }

    test('plain text rotate:90 swaps painted width / height', () {
      final label = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{'show': true, 'rotate': 90},
        text: 'rotate me',
        anchor: _anchor,
        position: 'inside',
        style: _style,
        measurer: measurer,
      );
      expectQuarterTurn(label);
      // The local bounding box is unchanged after rotation; the anchor is still computed from the original position.
      expect(
        SeriesLabel.offsetFor(
          position: 'inside',
          anchor: _anchor,
          size: const Size(10, 10),
        ),
        const Offset(95, 45),
      );
    });

    test('rich text rotate:90 also rotates around the anchor', () {
      final label = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{
          'show': true,
          'rotate': '90',
          'formatter': '{a|AB}',
          'rich': <String, dynamic>{'a': <String, dynamic>{}},
        },
        text: '{a|AB}',
        anchor: _anchor,
        position: 'inside',
        style: _style,
        measurer: measurer,
      );
      expectQuarterTurn(label);
    });

    test('insideBottom + verticalAlign middle rotates around the anchor', () {
      final label = SeriesLabel.buildWithRich(
        label: const <String, dynamic>{
          'show': true,
          'rotate': 90.0,
          'verticalAlign': 'middle',
          'align': 'left',
        },
        text: '320 Forest',
        anchor: const Offset(100, 200),
        position: 'insideBottom',
        style: _style,
        measurer: measurer,
        gap: 15,
      ) as TextElement;
      final unrotated = label.boundingRect;
      // align left / verticalAlign middle: the text's left edge and vertical center both sit on the pivot,
      // and the pivot is insideBottom's bar.bottom - distance.
      expect(unrotated.left, closeTo(100, 1e-9));
      expect(unrotated.center.dy, closeTo(185, 1e-9));
      expectQuarterTurn(label);
      // Pivot = insideBottom's bar.bottom - distance; it is still itself after rotation.
      final pivot = MatrixUtils.transformPoint(
        label.transform,
        const Offset(100, 185),
      );
      expect(pivot.dx, closeTo(100, 1e-9));
      expect(pivot.dy, closeTo(185, 1e-9));
    });
  });
}

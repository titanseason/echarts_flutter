import 'dart:typed_data' show Endian;
import 'dart:ui'
    show
        BlendMode,
        Canvas,
        Color,
        ImageByteFormat,
        Offset,
        PictureRecorder,
        Size;

import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/text/rich_text_measurer.dart';
import 'package:echarts_flutter/src/text/rich_text_parser.dart';
import 'package:echarts_flutter/src/text/rich_text_spec.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:flutter/painting.dart' show EdgeInsets, TextStyle;
import 'package:flutter_test/flutter_test.dart';

const TextStyle _base = TextStyle(fontSize: 12, color: Color(0xFF000000));

void main() {
  final measurer = TextMeasurer();

  RichTextSpec spec({
    String text = '{a|A}',
    Map<String, dynamic>? rich,
    EdgeInsets padding = EdgeInsets.zero,
    Color? background,
  }) {
    return RichTextParser.parse(
      text: text,
      baseStyle: _base,
      rich: rich ??
          <String, dynamic>{
            'a': <String, dynamic>{},
          },
      padding: padding,
      backgroundColor: background,
    );
  }

  test('bounding rect uses the rich layout size and offset', () {
    final element = RichTextElement(
      measurer: measurer,
      spec: spec(),
      offset: const Offset(10, 20),
    );

    expect(element.size.width, greaterThan(0));
    expect(element.boundingRect.left, 10);
    expect(element.boundingRect.top, 20);
    expect(element.boundingRect.size, element.size);
    expect(element.hitTest(const Offset(10, 20)), isTrue);
    expect(element.hitTest(const Offset(10 + 1000, 20)), isFalse);
  });

  test('changing spec invalidates the cached layout', () {
    final element = RichTextElement(measurer: measurer, spec: spec());
    final before = element.layout;

    element.spec = spec(text: '{a|AAA}');
    final after = element.layout;

    expect(identical(before, after), isFalse);
    expect(after.size.width, greaterThan(before.size.width));
  });

  test('update reuses a warm layout instead of relaying out', () {
    final counting = _CountingRichTextMeasurer();
    final element = RichTextElement(
      measurer: measurer,
      spec: spec(),
      richMeasurer: counting,
    );

    element.update();
    element.update();

    expect(counting.calls, 1);
  });

  test('bounding rect covers token overflow while anchor size stays unchanged',
      () {
    final element = RichTextElement(
      measurer: measurer,
      spec: spec(
        rich: <String, dynamic>{
          'a': <String, dynamic>{
            'lineHeight': 1,
            'padding': <num>[10, 4],
          },
        },
      ),
      offset: const Offset(10, 20),
    );

    expect(element.size.height, 1);
    expect(element.boundingRect.height, greaterThan(element.size.height));
    expect(element.boundingRect.top, lessThan(20));
  });

  test('paints label and span backgrounds', () async {
    const labelColor = Color(0xFF0000FF);
    final element = RichTextElement(
      measurer: measurer,
      spec: spec(
        rich: <String, dynamic>{
          'a': <String, dynamic>{
            'padding': <num>[4, 6],
            'backgroundColor': '#ff0000',
          },
        },
        padding: const EdgeInsets.all(8),
        background: labelColor,
      ),
      offset: const Offset(10, 10),
    );

    const size = Size(90, 70);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    element.paint(canvas);
    final image = await recorder.endRecording().toImage(
          size.width.round(),
          size.height.round(),
        );
    final data = await image.toByteData(format: ImageByteFormat.rawRgba);
    image.dispose();

    int pixelAt(double x, double y) {
      final index = (y.round() * size.width.round() + x.round()) * 4;
      return data!.getUint32(index, Endian.little);
    }

    // 2px inside the outer frame's top-left corner: the whole-block background color.
    expect(pixelAt(12, 12), _abgr(labelColor));
    // 2px inside a token box's top-left corner: the segment background color (segment padding 4, text has not started yet).
    final token = element.layout.lines.single.tokens.single;
    expect(
      pixelAt(
        10 + token.box.left + 2,
        10 + token.box.top + 2,
      ),
      _abgr(const Color(0xFFFF0000)),
    );
  });
}

/// When rawRgba is read as uint32 little-endian, the byte order is ABGR.
int _abgr(Color color) =>
    (color.alpha << 24) | (color.blue << 16) | (color.green << 8) | color.red;

class _CountingRichTextMeasurer extends RichTextMeasurer {
  int calls = 0;

  @override
  RichTextLayout layout(RichTextSpec spec, TextMeasurer measurer) {
    calls++;
    return super.layout(spec, measurer);
  }
}

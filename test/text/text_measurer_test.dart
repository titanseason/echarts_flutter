import 'dart:ui' show Canvas, ImageByteFormat, PictureRecorder;

import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/text/text_spec.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const TextStyle _style = TextStyle(fontSize: 14);

void main() {
  test('empty text measures to zero', () {
    final m = TextMeasurer();
    expect(m.measure(const TextSpec(text: '', style: TextStyle(fontSize: 14))), Size.zero);
  });

  test('empty text never enters the cache', () {
    final m = TextMeasurer();
    const spec = TextSpec(text: '', style: _style);
    m.measure(spec);
    m.measure(spec);
    expect(m.hits, 0);
    expect(m.misses, 0);
  });

  test('repeated measure hits cache', () {
    final m = TextMeasurer();
    const spec = TextSpec(text: 'hello', style: TextStyle(fontSize: 14));
    m.measure(spec);
    m.measure(spec);
    expect(m.hits, 1);
    expect(m.misses, 1);
  });

  test('max width constrains measured width', () {
    final m = TextMeasurer();
    final size = m.measure(const TextSpec(
      text: 'a very long label that should wrap',
      style: TextStyle(fontSize: 14),
      maxWidth: 40,
    ));
    expect(size.width, lessThanOrEqualTo(40));
  });

  test('multiline text increases height', () {
    final m = TextMeasurer();
    final one = m.measure(const TextSpec(text: 'a', style: TextStyle(fontSize: 14)));
    final two = m.measure(const TextSpec(text: 'a\nb', style: TextStyle(fontSize: 14)));
    expect(two.height, greaterThan(one.height));
  });

  test('text element bounds match measurement', () {
    final m = TextMeasurer();
    const spec = TextSpec(text: 'abc', style: TextStyle(fontSize: 14));
    final e = TextElement(measurer: m, spec: spec);
    e.update();
    expect(e.boundingRect.size.width, closeTo(m.measure(spec).width, 0.01));
  });

  // The cache key must include maxWidth: the same text may wrap at a different constraint width,
  // and hitting an old entry would return the wrong size.
  test('changed max width does not reuse the old cache entry', () {
    final m = TextMeasurer();
    const text = 'a very long label that should wrap';

    final wide = m.measure(const TextSpec(text: text, style: _style));
    final narrow = m.measure(const TextSpec(text: text, style: _style, maxWidth: 40));

    expect(m.misses, 2);
    expect(m.hits, 0);
    expect(narrow.width, lessThanOrEqualTo(40));
    expect(wide.width, greaterThan(narrow.width));
    // Returning to the original constraint still hits the very first record.
    expect(m.measure(const TextSpec(text: text, style: _style)), wide);
    expect(m.hits, 1);
  });

  test('changed style does not reuse the old cache entry', () {
    final m = TextMeasurer();
    final small = m.measure(const TextSpec(text: 'abc', style: TextStyle(fontSize: 10)));
    final large = m.measure(const TextSpec(text: 'abc', style: TextStyle(fontSize: 20)));

    expect(m.misses, 2);
    expect(large.height, greaterThan(small.height));
  });

  // maxLines affects the final size (truncated line count -> height) and must enter the cache key.
  test('maxLines participates in the cache key', () {
    final m = TextMeasurer();
    const text = 'a b c d e f g h i j';
    m.measure(const TextSpec(text: text, style: _style, maxWidth: 30, maxLines: 1));
    m.measure(const TextSpec(text: text, style: _style, maxWidth: 30, maxLines: 2));

    expect(m.misses, 2);
    expect(m.hits, 0);
  });

  // overflow affects the final size (ellipsis adds an ellipsis and may change width) and must enter the cache key.
  test('overflow participates in the cache key', () {
    final m = TextMeasurer();
    const text = 'a very long label that must be truncated';

    m.measure(const TextSpec(
      text: text,
      style: _style,
      maxWidth: 40,
      maxLines: 1,
      overflow: TextOverflow.clip,
    ));
    m.measure(const TextSpec(
      text: text,
      style: _style,
      maxWidth: 40,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ));

    // clip and ellipsis are two different measurement results and must not hit each other.
    expect(m.misses, 2);
    expect(m.hits, 0);
  });

  // textAlign affects layout width (e.g. the minimum width under center alignment) and must likewise enter the cache key.
  test('textAlign participates in the cache key', () {
    final m = TextMeasurer();
    const text = 'abc';
    m.measure(const TextSpec(text: text, style: _style, maxWidth: 100));
    m.measure(const TextSpec(
      text: text,
      style: _style,
      maxWidth: 100,
      textAlign: TextAlign.center,
    ));

    expect(m.misses, 2);
    expect(m.hits, 0);
  });

  test('layout always sets ltr text direction and honors maxLines', () {
    final m = TextMeasurer();
    final painter = m.layout(const TextSpec(
      text: 'a b c d e f',
      style: _style,
      maxWidth: 30,
      maxLines: 2,
    ));

    expect(painter.textDirection, TextDirection.ltr);
    expect(painter.maxLines, 2);
    expect(painter.height, lessThanOrEqualTo(2 * 14 * 1.5));
    // layout()'s painter belongs to the caller: release it yourself after use.
    painter.dispose();
  });

  test('clear drops entries but keeps counters', () {
    final m = TextMeasurer();
    const spec = TextSpec(text: 'abc', style: _style);
    m.measure(spec);
    m.clear();
    m.measure(spec);

    expect(m.misses, 2);
    expect(m.hits, 0);
  });

  test('cache capacity evicts least recently used entry', () {
    final m = TextMeasurer(cacheCapacity: 2);
    m.measure(const TextSpec(text: 'a', style: _style));
    m.measure(const TextSpec(text: 'b', style: _style));
    m.measure(const TextSpec(text: 'a', style: _style)); // hit; a becomes most recently used
    m.measure(const TextSpec(text: 'c', style: _style)); // evicts b
    m.measure(const TextSpec(text: 'a', style: _style));

    expect(m.hits, 2);
    expect(m.misses, 3);
  });

  test('text element translates its bounds by offset', () {
    final m = TextMeasurer();
    const spec = TextSpec(text: 'abc', style: _style);
    final e = TextElement(measurer: m, spec: spec, offset: const Offset(10, 20));
    e.update();

    final size = m.measure(spec);
    expect(e.boundingRect, Rect.fromLTWH(10, 20, size.width, size.height));
  });

  test('text element hit test is rect containment in parent space', () {
    final m = TextMeasurer();
    final e = TextElement(
      measurer: m,
      spec: const TextSpec(text: 'abc', style: _style),
      offset: const Offset(5, 5),
    )..update();

    expect(e.hitTest(const Offset(6, 6)), isTrue);
    expect(e.hitTest(const Offset(0, 0)), isFalse);
    // The bounding box is a rectangle: points in sparse text areas hit too.
    final right = e.boundingRect.right - 0.01;
    expect(e.hitTest(Offset(right, 6)), isTrue);
  });

  test('text element hit test inverts its own transform', () {
    final m = TextMeasurer();
    final e = TextElement(
      measurer: m,
      spec: const TextSpec(text: 'abc', style: _style),
    )..update();
    e.transform = Matrix4.translationValues(10, 5, 0);

    expect(e.hitTest(const Offset(11, 6)), isTrue);
    expect(e.hitTest(const Offset(1, 1)), isFalse);
  });

  test('text element hit test respects clip rect', () {
    final m = TextMeasurer();
    final e = TextElement(
      measurer: m,
      spec: const TextSpec(text: 'abc', style: _style),
    )..update();
    e.clipRect = const Rect.fromLTWH(0, 0, 1, 1);

    expect(e.hitTest(const Offset(0.5, 0.5)), isTrue);
    expect(e.hitTest(const Offset(3, 3)), isFalse);
  });

  test('text element paints at offset', () async {
    final m = TextMeasurer();
    final e = TextElement(
      measurer: m,
      spec: const TextSpec(text: 'MMMM', style: TextStyle(fontSize: 14, color: Color(0xFFFF0000))),
      offset: const Offset(2, 2),
    )..update();

    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    e.paint(canvas);
    final image = await recorder.endRecording().toImage(60, 40);
    final data = await image.toByteData(format: ImageByteFormat.rawRgba);
    final bytes = data!.buffer.asUint8List();

    var painted = 0;
    for (var i = 3; i < bytes.length; i += 4) {
      if (bytes[i] > 0) painted++;
    }
    expect(painted, greaterThan(0));
  });

  // offset must really affect the draw position, not just "there are pixels".
  test('text element paints with its top-left near the offset', () async {
    final m = TextMeasurer();
    final e = TextElement(
      measurer: m,
      spec: const TextSpec(
        text: 'MMMM',
        style: TextStyle(fontSize: 14, color: Color(0xFF000000)),
      ),
      offset: const Offset(2, 2),
    )..update();

    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    e.paint(canvas);
    final image = await recorder.endRecording().toImage(60, 40);
    final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    final width = image.width;

    var minX = image.width;
    var minY = image.height;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < width; x++) {
        if (bytes[(y * width + x) * 4 + 3] == 0) continue;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
      }
    }

    // Glyph ink starts at the offset: allow 1px of anti-aliasing / glyph padding error.
    expect(minX, closeTo(2, 1));
    expect(minY, closeTo(2, 1));
    // And it really was pushed down-right by the offset, not drawn at the origin.
    expect(minX, greaterThan(0));
    expect(minY, greaterThan(0));
  });

  test('changing spec clears cached measurement and notifies paint', () {
    final m = TextMeasurer();
    final e = TextElement(measurer: m, spec: const TextSpec(text: 'a', style: _style))
      ..update();
    final before = e.boundingRect;

    var notified = 0;
    e.invalidator = (_) => notified++;
    e.spec = const TextSpec(text: 'a\nb', style: _style);

    expect(notified, 1);
    expect(e.boundingRect.height, greaterThan(before.height));
  });

  test('invisible text element never hits', () {
    final m = TextMeasurer();
    final e = TextElement(
      measurer: m,
      spec: const TextSpec(text: 'abc', style: _style),
    )..update();
    e.visible = false;

    expect(e.hitTest(const Offset(1, 1)), isFalse);
  });
}

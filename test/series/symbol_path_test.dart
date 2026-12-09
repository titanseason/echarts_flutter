import 'dart:ui' show Offset, Path, Rect, Size;

import 'package:echarts_flutter/src/series/symbol.dart';
import 'package:flutter_test/flutter_test.dart';

/// `path://` symbol parsing / normalization contract (covers phase-2 C2b).
///
/// **Invariants**
/// - Supports an SVG path subset: `M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `S/s`, `Q/q`,
///   `T/t`, `A/a`, `Z/z`; arcs are parameterized endpoint -> center, then converted to Bezier.
/// - Normalization is **non-uniform cover**: `sx = w / pathW`, `sy = h / pathH` scale independently,
///   with the bounding-box center aligned to the given center; `keepAspect: true` falls back to the old convention
///   `scale = min(w / pathW, h / pathH)` (contain). Zero-width / zero-height paths keep their original size in the degenerate
///   direction.
/// - Malformed / non-finite input returns an empty [Path], never throwing.
/// - Parse results are cached by string, so per-frame builds do not re-parse; the 8 built-in symbols are completely unchanged.
void main() {
  const center = Offset(100, 100);

  Rect boundsOf(String type, {Size size = const Size(20, 20)}) =>
      SymbolPath.build(type, center: center, size: size).getBounds();

  group('path command subset', () {
    test('M/L/Z forms a closed box', () {
      final bounds = boundsOf('path://M0,0 L10,0 L10,10 L0,10 Z');
      expect(bounds.width, closeTo(20, 1e-6));
      expect(bounds.height, closeTo(20, 1e-6));
      expect(bounds.center, center);
    });

    test('H/V commands mirror L but take one coordinate', () {
      final bounds = boundsOf('path://M0,0 H10 V10 H0 Z');
      expect(bounds.width, closeTo(20, 1e-6));
      expect(bounds.height, closeTo(20, 1e-6));
    });

    test('relative commands are resolved against the current point', () {
      // Non-zero start: relative commands must be based on (10, 5), not the canvas origin.
      final relative = boundsOf('path://m10,5 h10 v10 h-10 z');
      final absolute = boundsOf('path://M10,5 H20 V15 H10 Z');
      expect(relative.left, closeTo(absolute.left, 1e-6));
      expect(relative.top, closeTo(absolute.top, 1e-6));
      expect(relative.width, closeTo(absolute.width, 1e-6));
      expect(relative.height, closeTo(absolute.height, 1e-6));
    });

    test('relative cubic is based on the point before the command', () {
      // All 6 components of `c` are based on the (10, 5) before the command starts.
      final relative = boundsOf('path://M10,5 c0,10 10,10 10,0');
      final absolute = boundsOf('path://M10,5 C10,15 20,15 20,5');
      expect(relative.left, closeTo(absolute.left, 1e-6));
      expect(relative.top, closeTo(absolute.top, 1e-6));
      expect(relative.width, closeTo(absolute.width, 1e-6));
      expect(relative.height, closeTo(absolute.height, 1e-6));
    });

    test('cubic / smooth cubic / quadratic / smooth quadratic build curves',
        () {
      for (final data in <String>[
        'path://M0,0 C0,10 10,10 10,0 Z',
        'path://M0,0 C0,10 10,10 10,0 S20,-10 20,0 Z',
        'path://M0,0 Q5,10 10,0 Z',
        'path://M0,0 Q5,10 10,0 T20,0 Z',
      ]) {
        final bounds = boundsOf(data);
        expect(bounds.isEmpty, isFalse, reason: data);
        expect(bounds.center, center, reason: data);
      }
    });

    test('arc command converts an endpoint arc into a bezier approximation',
        () {
      final bounds = boundsOf('path://M0,0 A5,5 0 0 1 10,0');
      expect(bounds.isEmpty, isFalse);
      // A radius-5 semicircle: width 10, height 5; non-uniform cover into 20x20 -> 20x20 (x/y each
      // scaled 2x / 4x).
      expect(bounds.width, closeTo(20, 1e-6));
      expect(bounds.height, closeTo(20, 0.2));
      expect(bounds.center.dx, closeTo(center.dx, 1e-6));
    });

    test('arc flags may be written without separators', () {
      // SVG allows `a5,5 0 0110,0`: the two flags sit right next to the following numbers.
      final compact = boundsOf('path://M0,0 a5,5 0 0110,0');
      final spaced = boundsOf('path://M0,0 a5,5 0 0 1 10,0');
      expect(compact.isEmpty, isFalse);
      expect(compact.width, closeTo(spaced.width, 1e-6));
      expect(compact.height, closeTo(spaced.height, 1e-6));
    });
  });

  group('normalization', () {
    test('stretches x / y independently to fill the symbol box (cover)', () {
      // A 20x10 path placed in 40x100: sx = 2, sy = 10 -> 40x100, non-uniform stretch.
      final bounds = boundsOf(
        'path://M0,0 L20,0 L20,10 L0,10 Z',
        size: const Size(40, 100),
      );
      expect(bounds.width, closeTo(40, 1e-6));
      expect(bounds.height, closeTo(100, 1e-6));
      expect(bounds.center, center);
    });

    test('a non-square path fills a square box instead of letterboxing', () {
      // ECharts `createSymbol` defaults to `keepAspect: false`: a 2:1 aspect path
      // placed in 40x40 stretches to 40x40, not 40x20.
      final stretched = boundsOf(
        'path://M0,0 L20,0 L20,10 L0,10 Z',
        size: const Size(40, 40),
      );
      expect(stretched.width, closeTo(40, 1e-6));
      expect(stretched.height, closeTo(40, 1e-6));
      expect(stretched.center, center);

      // Optional `keepAspect: true` keeps the old contain convention.
      final contained = SymbolPath.build(
        'path://M0,0 L20,0 L20,10 L0,10 Z',
        center: center,
        size: const Size(40, 40),
        keepAspect: true,
      ).getBounds();
      expect(contained.width, closeTo(40, 1e-6));
      expect(contained.height, closeTo(20, 1e-6));
      expect(contained.center, center);
    });

    test('a zero-height path scales on width only', () {
      final bounds = boundsOf('path://M0,0 H10', size: const Size(20, 20));
      expect(bounds.width, closeTo(20, 1e-6));
      expect(bounds.height, closeTo(0, 1e-6));
      expect(bounds.center.dx, closeTo(center.dx, 1e-6));
      expect(bounds.center.dy, closeTo(center.dy, 1e-6));
    });

    test('non-positive symbol sizes yield an empty path', () {
      expect(
        SymbolPath.build(
          'path://M0,0 L10,10 Z',
          center: center,
          size: Size.zero,
        ).getBounds().isEmpty,
        isTrue,
      );
    });
  });

  group('malformed input', () {
    test('degenerate paths return an empty Path without throwing', () {
      for (final data in <String>[
        'path://',
        'path://   ',
        'path://garbage',
        'path://M0,0 L', // missing parameters
        'path://M0,0 L10,0 L10', // missing y
        'path://M0,0 A5,5 0 2 1 10,0', // illegal arc flag
        'path://M0,0 Z 5,5', // numbers with no command
        'path://M0,0 L10,NaN',
        'path://M0,0 X10,10', // unsupported command
      ]) {
        late Path path;
        expect(
          () => path = SymbolPath.build(
            data,
            center: center,
            size: const Size(20, 20),
          ),
          returnsNormally,
          reason: data,
        );
        expect(path.getBounds().isEmpty, isTrue, reason: data);
      }
    });
  });

  group('template cache', () {
    test('parses each path string once and caches failures too', () {
      SymbolPath.clearPathTemplateCache();
      expect(SymbolPath.pathTemplateCacheSize, 0);

      const valid = 'path://M0,0 L10,0 L10,10 Z';
      SymbolPath.build(valid, center: center, size: const Size(20, 20));
      expect(SymbolPath.pathTemplateCacheSize, 1);

      SymbolPath.build(valid, center: center, size: const Size(40, 40));
      expect(SymbolPath.pathTemplateCacheSize, 1);

      // Malformed paths also enter the cache, avoiding a re-parse every frame.
      SymbolPath.build('path://oops', center: center, size: const Size(20, 20));
      expect(SymbolPath.pathTemplateCacheSize, 2);

      SymbolPath.clearPathTemplateCache();
      expect(SymbolPath.pathTemplateCacheSize, 0);
    });
  });

  group('built-ins unchanged', () {
    test('all eight built-ins keep their geometry and size response', () {
      const center = Offset(100, 50);
      const size = Size(20, 10);
      for (final type in kBuiltInSymbols) {
        final bounds = SymbolPath.build(
          type,
          center: center,
          size: size,
        ).getBounds();
        if (type == 'none') {
          expect(bounds.isEmpty, isTrue, reason: type);
          continue;
        }
        expect(bounds.isEmpty, isFalse, reason: type);
        final bigger = SymbolPath.build(
          type,
          center: center,
          size: const Size(40, 20),
        ).getBounds();
        expect(
          bigger.width,
          greaterThan(bounds.width - 1e-9),
          reason: '$type ignores symbolSize.width',
        );
        expect(
          bigger.height,
          greaterThan(bounds.height - 1e-9),
          reason: '$type ignores symbolSize.height',
        );
      }
    });

    test('rect fills the box, circle uses the short side', () {
      expect(
        SymbolPath.build('rect', center: center, size: const Size(20, 10))
            .getBounds(),
        Rect.fromCenter(center: center, width: 20, height: 10),
      );
      expect(
        SymbolPath.build('circle', center: center, size: const Size(20, 10))
            .getBounds()
            .width,
        closeTo(10, 1e-9),
      );
      expect(
        SymbolPath.build('none', center: center, size: const Size(20, 10))
            .getBounds()
            .isEmpty,
        isTrue,
      );
    });

    test('pin head center and inside label anchor follow ECharts geometry', () {
      const tip = Offset(100, 200);
      const size = Size(50, 50);
      // Head center to tip: h - r - r²/(h-r) = 50 - 15 - 225/35 = 28.5714.
      final headCenter = SymbolPath.pinHeadCenter(tip: tip, size: size);
      expect(headCenter.dx, tip.dx);
      expect(headCenter.dy, closeTo(tip.dy - 28.571428571428573, 1e-9));

      // ECharts `Symbol.calculateTextPosition()`: rect.y + rect.height * 0.4.
      // pin bounding-box height h - r²/(h-r) = 43.5714; text center to tip 26.1429.
      final labelCenter = SymbolPath.pinInsideLabelCenter(tip: tip, size: size);
      expect(labelCenter.dx, tip.dx);
      expect(labelCenter.dy, closeTo(tip.dy - 26.142857142857142, 1e-9));
      // The label center is still inside the bulb circle (radius 15).
      expect((labelCenter - headCenter).distance, lessThan(15));

      // Degenerate-size fallback: no throw, back to the tip.
      expect(
        SymbolPath.pinInsideLabelCenter(tip: tip, size: Size.zero),
        tip,
      );
      expect(
        SymbolPath.pinHeadCenter(tip: tip, size: const Size(double.nan, 10)),
        tip,
      );
    });

    test('non-square pin scales the local 2x2 shape like ECharts', () {
      // ECharts `createSymbol`: the local shape is fixed at 2×2, then scaled by
      // scaleX = width/2, scaleY = height/2; tip is at local (0, 0).
      // Local bounding-box height 1.742857 -> global 0.8714286 * size.height.
      const tip = Offset(100, 200);
      final cases = <({Size size, double label, double bboxHeight})>[
        (
          size: const Size(50, 50),
          label: 26.142857142857142,
          bboxHeight: 43.57142857142857,
        ),
        (
          size: const Size(50, 30),
          label: 15.685714285714285,
          bboxHeight: 26.142857142857142,
        ),
        (
          size: const Size(30, 50),
          label: 26.142857142857142,
          bboxHeight: 43.57142857142857,
        ),
      ];
      for (final item in cases) {
        final label = SymbolPath.pinInsideLabelCenter(
          tip: tip,
          size: item.size,
        );
        expect(
          label.dy,
          closeTo(tip.dy - item.label, 0.01),
          reason: 'inside label for ${item.size}',
        );
        final bounds = SymbolPath.build(
          'pin',
          center: tip,
          size: item.size,
        ).getBounds();
        expect(
          bounds.height,
          closeTo(item.bboxHeight, 0.1),
          reason: 'bbox height for ${item.size}',
        );
        expect(
          bounds.top,
          closeTo(tip.dy - item.bboxHeight, 0.1),
          reason: 'bbox top for ${item.size}',
        );
        // Width = half the local round-head diameter 2r = 1.2 -> 0.6 * width (the arc passes
        // through the left / right extreme points, not the pin body's narrowed part).
        expect(
          bounds.width,
          closeTo(0.6 * item.size.width, 0.1),
          reason: 'bbox width for ${item.size}',
        );
      }
      // A non-square pin's head center likewise scales by height (local 1.142857 * h/2).
      expect(
        SymbolPath.pinHeadCenter(tip: tip, size: const Size(50, 30)).dy,
        closeTo(tip.dy - 17.142857142857142, 0.01),
      );
    });
  });
}

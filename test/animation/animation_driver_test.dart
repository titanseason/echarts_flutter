import 'package:echarts_flutter/src/animation/animation_driver.dart';
import 'package:echarts_flutter/src/animation/animator.dart';
import 'package:echarts_flutter/src/animation/tween.dart';
import 'package:flutter/animation.dart' show Curve;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('animator respects delay and duration', () {
    var applied = 0;
    final a = Animator(
      delayMs: 100,
      durationMs: 200,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => applied++,
    );
    expect(a.step(50), isTrue); // Still in delay
    expect(applied, 0);
    expect(a.values, isEmpty); // No tween applied during the delay
    expect(a.step(100), isTrue); // Entering the tween
    expect(applied, 1);
    expect(a.values.single, closeTo(0.25, 0.0001)); // (150 - 100) / 200
    expect(a.step(200), isFalse); // Finished
    expect(a.done, isTrue);
    expect(a.values.single, 1.0); // Final value still applied on finish
  });

  test('animator drives tweens through the curve', () {
    const t = DoubleTween(0, 100);
    final a = Animator(
      durationMs: 100,
      curve: const _DoubleCurve(),
      tweens: const [t],
      onApply: () {},
    );
    expect(a.step(25), isTrue);
    // The curve returns 0.5 at 0.25 (doubling), so the tween should yield 50, not the raw 25.
    expect(a.progress, closeTo(0.5, 0.0001));
    expect(t.lerp(a.progress), closeTo(50, 0.001));
    expect(a.values.single, closeTo(50, 0.001));

    expect(a.step(25), isTrue); // Raw progress 0.5 -> curve clamps to 1.0
    expect(a.progress, 1.0);
    expect(a.values.single, closeTo(100, 0.001));

    expect(a.step(60), isFalse);
    expect(a.progress, 1.0);
    expect(a.done, isTrue);
  });

  test('driver defers work beyond frame budget', () {
    final driver = AnimationDriver();
    final applied = <int>[];
    for (var i = 0; i < 20; i++) {
      driver.add(Animator(
        durationMs: 1000,
        tweens: const [DoubleTween(0, 1)],
        onApply: () => applied.add(i),
      ));
    }

    // Budget 1ms at 0.1ms per item -> exactly the first 10 items advance.
    expect(driver.step(16, budgetMs: 1), isTrue);
    expect(applied, List<int>.generate(10, (i) => i));
    expect(driver.activeCount, 20);

    // Next frame has enough budget: the 10 deferred items catch up, and overall order is unchanged.
    applied.clear();
    expect(driver.step(16), isTrue);
    expect(applied, List<int>.generate(20, (i) => i));
    expect(driver.activeCount, 20);
  });

  test('driver becomes idle after all animations finish', () {
    final driver = AnimationDriver()
      ..add(Animator(
        durationMs: 100,
        tweens: const [DoubleTween(0, 1)],
        onApply: () {},
      ));
    expect(driver.step(120), isFalse);
    expect(driver.isIdle, isTrue);
  });

  test('oversized scenes disable animation', () {
    final driver = AnimationDriver(maxAnimatedElements: 3000);
    driver.elementCount = 5000;
    driver.add(Animator(
      durationMs: 100,
      tweens: const [DoubleTween(0, 1)],
      onApply: () {},
    ));
    expect(driver.step(16), isFalse);
    expect(driver.isIdle, isTrue);
  });

  test('removing an active animator drops it while others keep stepping', () {
    final driver = AnimationDriver();
    var kept = 0;
    final a = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () {},
    );
    final b = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => kept++,
    );
    driver
      ..add(a)
      ..add(b);
    expect(driver.activeCount, 2);
    expect(driver.step(16), isTrue);

    driver.remove(a);
    expect(driver.activeCount, 1);

    final before = kept;
    expect(driver.step(16), isTrue);
    expect(kept, greaterThan(before));
    expect(driver.activeCount, 1);
  });

  test('callbacks may add or remove animators during a step', () {
    final driver = AnimationDriver();
    final applied = <String>[];
    late final Animator added;
    final first = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => applied.add('first'),
    );
    final second = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () {
        applied.add('second');
        driver.remove(first); // Remove an animation already advanced this frame
        driver.add(added); // Newly added animations advance starting next frame
      },
    );
    final third = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => applied.add('third'),
    );
    added = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => applied.add('added'),
    );
    driver
      ..add(first)
      ..add(second)
      ..add(third);

    expect(driver.step(16), isTrue);
    // Snapshot iteration: callback mutations must not skip third.
    expect(applied, ['first', 'second', 'third']);
    // first is removed and added has not advanced yet -> remaining second / third / added.
    expect(driver.activeCount, 3);
    expect(added.progress, 0);

    applied.clear();
    expect(driver.step(16), isTrue);
    expect(applied, ['second', 'third', 'added']);

    // clear() inside a callback takes effect: the queue is empty after this frame.
    final clearer = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () {
        applied.add('clearer');
        driver.clear();
      },
    );
    driver.add(clearer);
    applied.clear();
    expect(driver.step(16), isFalse);
    expect(applied, ['second', 'third', 'added', 'clearer']);
    expect(driver.isIdle, isTrue);
  });

  test('callbacks can remove an animator before it is stepped', () {
    final driver = AnimationDriver();
    var victimApplied = 0;
    late final Animator victim;
    victim = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => victimApplied++,
    );
    final killer = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => driver.remove(victim),
    );
    driver
      ..add(killer)
      ..add(victim);

    expect(driver.step(16), isTrue);
    expect(victimApplied, 0);
    expect(driver.activeCount, 1);
  });

  // Membership is an O(1) identity set; the list is rebuilt only on add/remove/finish:
  // Advancing 2000 animations in one frame must be linear (the old implementation was O(n²) and visibly janked).
  test('a single step advances 2000 animators', () {
    final driver = AnimationDriver();
    var progressed = 0;
    for (var i = 0; i < 2000; i++) {
      driver.add(Animator(
        durationMs: 1000,
        tweens: const [DoubleTween(0, 1)],
        onApply: () => progressed++,
      ));
    }

    // Budget covers all 2000 items (0.1ms each -> 200ms),
    // Assert "all advance within one frame"; otherwise there is nonlinear overhead beyond the budget.
    expect(driver.step(16, budgetMs: 1000), isTrue);
    expect(progressed, 2000);
    expect(driver.activeCount, 2000);

    // Steady-state frame: no add/remove/finish, yet all must still advance (snapshot reused, list not rebuilt).
    progressed = 0;
    expect(driver.step(16, budgetMs: 1000), isTrue);
    expect(progressed, 2000);
  });

  // A throwing callback on one animation must not break the whole frame: drop it, the rest advance as usual.
  test('a throwing animator is dropped and siblings still finish', () {
    final driver = AnimationDriver();
    var siblingApplied = 0;
    final bad = Animator(
      durationMs: 1000,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => throw StateError('boom'),
    );
    final sibling = Animator(
      durationMs: 10,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => siblingApplied++,
    );
    driver
      ..add(bad)
      ..add(sibling);

    // One frame suffices: bad throws and is dropped, sibling finishes and ends the whole queue.
    expect(driver.step(20), isFalse);
    expect(siblingApplied, 1);
    expect(driver.isIdle, isTrue);
    expect(driver.activeCount, 0);
  });
}

/// Always doubles the progress and clamps it to `1.0`, to distinguish "curve applied" from "raw progress used directly".
class _DoubleCurve extends Curve {
  const _DoubleCurve();

  @override
  double transformInternal(double t) => (t * 2).clamp(0.0, 1.0);
}

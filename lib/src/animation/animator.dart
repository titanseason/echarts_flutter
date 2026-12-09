import 'package:flutter/animation.dart' show Curve, Curves;

import 'tween.dart';

/// A single tween animation: delay, duration, easing curve, and a set of [Tween]s.
///
/// [AnimationDriver] calls [step] once per frame; this class holds no `Ticker` /
/// `AnimationController` and knows nothing about painting. Each frame feeds the progress after `curve.transform(t)` into the
/// `lerp` of every [tweens] entry in turn, then calls [onApply] once;
/// callbacks that need this frame's result can read [values].
class Animator {
  Animator({
    required this.durationMs,
    this.delayMs = 0,
    this.curve = Curves.linear,
    required List<Tween> tweens,
    required this.onApply,
  }) : _tweens = List<Tween>.unmodifiable(tweens);

  /// Tween duration in milliseconds; `<= 0` means it completes immediately.
  final double durationMs;

  /// Start delay in milliseconds. During the delay [step] returns `true` but does not call [onApply].
  final double delayMs;

  /// Easing curve, applied to the normalized progress.
  final Curve curve;

  /// Callback after this frame's progress has been applied, called at most once per frame.
  final void Function() onApply;

  final List<Tween> _tweens;

  /// Read-only tween list, in the same order as [values].
  List<Tween> get tweens => _tweens;

  double _elapsedMs = 0;
  double _progress = 0;
  bool _done = false;
  List<Object?> _values = const <Object?>[];

  /// Progress after the [curve] transform from the previous frame, initially `0`.
  ///
  /// May exceed `[0, 1]` (e.g. for spring-back curves).
  double get progress => _progress;

  /// Computed result of each tween from the previous frame, in the same order as [tweens].
  List<Object?> get values => _values;

  /// Whether it has finished. Once finished, [step] always returns `false`.
  bool get done => _done;

  /// Advances one frame; `dtMs` is the milliseconds since the previous frame.
  ///
  /// Returns `true` while still running (including the delay phase); `false` means it finished this frame.
  /// The finishing frame still applies the final value once, so the element stops at its target state.
  ///
  /// No error isolation here: errors thrown by [onApply] / [Tween.lerp] propagate as-is.
  /// When advanced through `AnimationDriver`, the driver catches them and discards this animation,
  /// so a single callback cannot drag down the whole frame.
  bool step(double dtMs) {
    if (_done) return false;
    if (dtMs.isFinite && dtMs > 0) _elapsedMs += dtMs;
    if (_elapsedMs <= delayMs) return true;

    final raw = durationMs > 0 ? (_elapsedMs - delayMs) / durationMs : 1.0;
    final clamped = raw.clamp(0.0, 1.0);
    _progress = curve.transform(clamped);
    _values = <Object?>[for (final tween in _tweens) tween.lerp(_progress)];
    onApply();

    if (clamped >= 1.0) {
      _done = true;
      return false;
    }
    return true;
  }
}

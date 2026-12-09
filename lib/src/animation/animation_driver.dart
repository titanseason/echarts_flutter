import 'dart:collection' show HashSet;

import 'package:flutter/foundation.dart' show debugPrint;

import 'animator.dart';

/// Frame-budget-driven animation scheduler.
///
/// There is only one instance in the whole app (held by `ChartScene`); every element animation is registered as an [Animator]
/// so that elements do not each hold their own `AnimationController`.
///
/// Each frame processes animations up to the `budgetMs` limit: animations beyond the budget stay in the active list as-is,
/// and continue on the next frame, spreading a long animation queue across frames to avoid dropped frames.
/// Note that "cost" is a fixed estimate (see `_costPerAnimatorMs`) and does not measure real elapsed time,
/// so the budget constraint is deterministic and measurable.
///
/// Membership is checked with an identity [HashSet] (O(1)); the list is rebuilt only when this frame actually adds, removes, or finishes an animation,
/// so steady-state frames allocate no new list, and advancing 2000 animations in one frame is O(n).
///
/// **Error isolation**: exceptions thrown by [Animator.step] or its `onApply` do not propagate to
/// the caller; the failing animation is discarded while the other animations in the same frame keep advancing.
class AnimationDriver {
  AnimationDriver({this.maxAnimatedElements = 3000});

  /// Estimated cost of a single animation (milliseconds). Fixed, so scheduling is reproducible.
  static const double _costPerAnimatorMs = 0.1;

  /// Disables animation when the element count exceeds the limit: clears everything and makes [step] return `false`.
  int maxAnimatedElements;

  /// Current scene element count, kept in sync by `ChartScene`.
  int elementCount = 0;

  /// Callback after [clear] discards all animations (including the over-limit element-count fallback).
  ///
  /// Callers use it to snap "interrupted transitions" straight to their final state, so elements never stop mid-frame.
  /// Set it to null before disposing the scene to avoid rebuilding elements on a destroyed tree.
  void Function()? onCleared;

  /// Active animations, in registration order (the advance order within a frame).
  final List<Animator> _animators = <Animator>[];

  /// Identity set for [_animators], used for O(1) membership checks.
  Set<Animator> _members = HashSet<Animator>.identity();

  /// Snapshot used to advance this frame; `null` means it needs rebuilding.
  List<Animator>? _snapshot;

  /// Identity set for [_snapshot], used to pick out animations added during callbacks.
  Set<Animator> _snapshotMembers = HashSet<Animator>.identity();

  /// List version: incremented on any add, remove, or finish, used to tell whether the snapshot is still valid.
  int _version = 0;

  /// Version at the start of this frame; comparing it with [_version] tells whether a callback changed the list.
  int _snapshotVersion = 0;

  /// Number of animations still in the list, including ones deferred this frame.
  int get activeCount => _animators.length;

  /// Whether there are no animations left to advance.
  bool get isIdle => _animators.isEmpty;

  /// Registers an animation; it takes part in advancing from the next frame.
  void add(Animator animator) {
    if (!_members.add(animator)) return;
    _animators.add(animator);
    _version++;
    _snapshot = null;
  }

  /// Removes an animation. An in-flight animation that is removed no longer receives [Animator.step].
  void remove(Animator animator) {
    if (!_members.remove(animator)) return;
    _animators.remove(animator);
    _version++;
    _snapshot = null;
  }

  /// Clears all animations (usually cleared before re-layout when elements are added).
  ///
  /// Calls [onCleared] after clearing (if set), so callers depending on animation progress can snap the scene to its final state.
  void clear() {
    if (_animators.isEmpty) return;
    _animators.clear();
    _members = HashSet<Animator>.identity();
    _version++;
    _snapshot = null;
    onCleared?.call();
  }

  /// Advances one frame; `dtMs` is the milliseconds since the previous frame.
  ///
  /// Returns `true` when animations are still active and the caller should request the next frame.
  /// At least one animation is processed per frame (even with a zero or tiny budget), so the queue never stalls forever.
  ///
  /// **Reentrant**: `Animator.onApply` may call [add] / [remove] / [clear].
  /// Advancing is based on the snapshot taken when the frame started, so list changes during iteration never cause skips or double advances;
  /// animations removed by a callback are not advanced and do not enter the next frame, while animations added by a callback advance from the next frame.
  ///
  /// **Error isolation**: when a single animation throws, it is logged and discarded while the other animations keep advancing.
  bool step(double dtMs, {double budgetMs = 12}) {
    if (elementCount > maxAnimatedElements) {
      clear();
      return false;
    }
    if (_animators.isEmpty) return false;

    final snapshot = _ensureSnapshot();
    final budget = budgetMs.isFinite && budgetMs > 0 ? budgetMs : 0;
    final finished = HashSet<Animator>.identity();
    var used = 0.0;
    for (var i = 0; i < snapshot.length; i++) {
      final animator = snapshot[i];
      // The callback may have removed it; once removed it is no longer advanced.
      if (!_members.contains(animator)) continue;
      if (i > 0 && used + _costPerAnimatorMs > budget) {
        // Budget exhausted: remaining animations stay in order for the next frame (not advanced).
        break;
      }
      used += _costPerAnimatorMs;
      try {
        if (!animator.step(dtMs)) finished.add(animator);
      } catch (error, stack) {
        // One animation's error must not break the whole frame: discard it and keep advancing the rest.
        debugPrint(
          'AnimationDriver: dropping animator after error in step(): '
          '$error\n$stack',
        );
        _members.remove(animator);
        _version++;
      }
    }

    // Rebuild the list only when this frame actually added/removed an animation or one finished:
    // steady-state frames (everything still running within budget) allocate and reorder nothing.
    if (finished.isNotEmpty || _version != _snapshotVersion) {
      _rebuild(snapshot, finished);
    }
    return _animators.isNotEmpty;
  }

  /// Takes this frame's snapshot: reuses the previous frame's when the list has not changed (no reallocation).
  List<Animator> _ensureSnapshot() {
    final cached = _snapshot;
    if (cached != null) return cached;
    final snapshot = List<Animator>.of(_animators);
    _snapshot = snapshot;
    _snapshotMembers = HashSet<Animator>.identity()..addAll(snapshot);
    _snapshotVersion = _version;
    return snapshot;
  }

  /// Rebuilds the list in snapshot order: keeps entries still in the list and unfinished, then appends ones added during callbacks.
  void _rebuild(List<Animator> snapshot, Set<Animator> finished) {
    final result = <Animator>[];
    final members = HashSet<Animator>.identity();
    for (final animator in snapshot) {
      if (finished.contains(animator)) continue;
      if (!_members.contains(animator)) continue;
      if (!members.add(animator)) continue;
      result.add(animator);
    }
    for (final animator in _animators) {
      if (_snapshotMembers.contains(animator)) continue;
      if (!members.add(animator)) continue;
      result.add(animator);
    }
    _animators
      ..clear()
      ..addAll(result);
    _members = members;
    _version++;
    _snapshot = null;
  }
}

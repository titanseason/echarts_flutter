import 'package:flutter/animation.dart';

/// ECharts default animation parameters, used by SP3 when the option does not specify them explicitly.
///
/// Aligned with `echarts/src/model/globalDefault.ts`:
/// `animationDuration: 1000`, `animationEasing: 'cubicInOut'`,
/// `animationDurationUpdate: 500`, `animationEasingUpdate: 'cubicInOut'`.
const int kDefaultAnimationDurationMs = 1000;
const int kDefaultAnimationDurationUpdateMs = 500;
const Curve kDefaultAnimationEasing = Curves.easeInOutCubic;
const Curve kDefaultAnimationEasingUpdate = Curves.easeInOutCubic;

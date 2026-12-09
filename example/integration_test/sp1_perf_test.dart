import 'package:echarts_flutter_example/sp1_perf_probe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// SP1 G1 performance gate (real-device profile).
///
/// The scenario itself lives in `lib/sp1_perf_probe.dart` (shared with the probe page so the numbers stay comparable);
/// this file only drives it and reports the results:
///
/// 1. Hit-test latency for 5000 elements
/// 2. **Real frame time** (FrameTiming) with 2000 elements and 2000 tweens running together
///
/// Run:
/// flutter drive --profile -d <device> \
///   --driver=test_driver/integration_test.dart \
///   --target=integration_test/sp1_perf_test.dart
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('SP1 G1 performance gate', (tester) async {
    final result = await runSp1PerfScenario(
      show: (Widget widget) =>
          tester.pumpWidget(MaterialApp(home: widget)),
    );
    binding.reportData = result;
    debugPrint('SP1_PERF $result');
  });
}

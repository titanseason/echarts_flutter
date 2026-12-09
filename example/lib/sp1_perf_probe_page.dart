import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'sp1_perf_probe.dart';

/// SP1 performance probe page: runs the same SP1 scenario on a real device without `flutter drive`.
///
/// Open with: `flutter build apk --profile --dart-define=SP1_PROBE=true`;
/// it starts directly on this page (see `kSp1Probe` in main.dart), runs once automatically, and prints
/// `SP1_PERF {...}` to logcat for adb to capture:
///
///   adb logcat -d | grep SP1_PERF
///
/// The page also shows the results, and tapping "再跑一次" re-runs the measurement without reinstalling.
/// Note: a software-rendered Android box uses software rasterization just like an emulator, so `raster_ms`
/// is only a regression signal, not a real-device budget; `build_ms` and `hit_5000_us` are real numbers.
class Sp1PerfProbePage extends StatefulWidget {
  const Sp1PerfProbePage({super.key});

  @override
  State<Sp1PerfProbePage> createState() => _Sp1PerfProbePageState();
}

class _Sp1PerfProbePageState extends State<Sp1PerfProbePage> {
  Widget? _chart;
  Map<String, dynamic>? _result;
  String _status = '准备中…';
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    if (_running) {
      return;
    }
    setState(() {
      _running = true;
      _status = '测量中（约 5 秒）…';
      _result = null;
    });
    final result = await runSp1PerfScenario(
      show: (Widget widget) async {
        setState(() => _chart = widget);
        await SchedulerBinding.instance.endOfFrame;
      },
    );
    debugPrint('SP1_PERF $result');
    if (!mounted) {
      return;
    }
    setState(() {
      _result = result;
      _status = '完成';
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('SP1 性能探针')),
      body: Column(
        children: <Widget>[
          Expanded(
            child: _chart ??
                const Center(child: Text('场景加载中…')),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text('状态：$_status'),
                if (_result != null)
                  Text(
                    _result!.entries
                        .map((e) => '${e.key}: ${e.value}')
                        .join('\n'),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _running ? null : _run,
                  child: const Text('再跑一次'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

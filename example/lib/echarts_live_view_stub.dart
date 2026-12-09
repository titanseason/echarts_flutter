import 'package:flutter/widgets.dart';

import 'echarts_live_view_base.dart';

export 'echarts_live_view_base.dart';

/// Non-Web platforms: no iframe is loaded; use the static screenshot provided by the caller directly.
class EChartsLiveView extends StatelessWidget {
  const EChartsLiveView({
    super.key,
    required this.caseId,
    required this.option,
    required this.locale,
    required this.fallback,
    this.isDark = false,
    this.backgroundColor,
    this.onStatusChanged,
    this.timeout = const Duration(seconds: 10),
  });

  final String caseId;
  final Map<String, dynamic> option;

  /// The host's current locale; the Web implementation uses it to pick the ECharts language pack.
  final Locale locale;
  final Widget fallback;
  final bool isDark;
  final Color? backgroundColor;
  final EChartsLiveStatusCallback? onStatusChanged;
  final Duration timeout;

  @override
  Widget build(BuildContext context) => fallback;
}

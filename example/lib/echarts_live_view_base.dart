/// Loading state of the Web live ECharts view.
///
/// Non-Web platforms (stub) never produce state callbacks and always show the fallback directly.
enum EChartsLiveStatus {
  /// The iframe / ECharts is loading; the UI shows a lightweight loading indicator.
  loading,

  /// ECharts has finished the first frame; the UI shows the live chart.
  live,

  /// Loading timed out or rendering failed; already fell back to the static screenshot.
  fallback,
}

typedef EChartsLiveStatusCallback = void Function(EChartsLiveStatus status);

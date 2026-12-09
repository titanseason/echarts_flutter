/// The three paint layers of a chart.
///
/// Paint order bottom-up is [background] → [series] → [foreground]; hit testing
/// runs in the opposite order, so upper elements receive clicks first. Each layer
/// holds its own dirty region and root node, all scheduled by `ChartScene`.
enum ChartLayer { background, series, foreground }

import 'package:flutter/foundation.dart' show debugPrint;

/// A downgrade notice printed once, only in debug builds, for "explicitly skipped / partially supported" paths.
///
/// When the parse layer meets an unsupported option shape, it must **not silently draw it wrong**: the caller needs a searchable
/// log line to pinpoint which item was ignored. Release builds log nothing, so production is never spammed.
final Set<String> _warned = <String>{};

/// Prints one debug log line with the `[echarts_flutter]` prefix.
///
/// [key] deduplicates (the same key prints only once per process); without it, every call prints.
void debugWarn(String message, {String? key}) {
  final dedupeKey = key ?? message;
  if (_warned.contains(dedupeKey)) return;
  _warned.add(dedupeKey);
  assert(() {
    debugPrint('[echarts_flutter] $message');
    return true;
  }());
}

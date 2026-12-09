// Runs the real renderer over every option converted by the offline scanner
// and writes the committed report:
//   tools/coverage/report.json
//
// Run it from the example package:
//   cd example && flutter test test/tools/coverage_scan_test.dart
//
// The report separates `buildable` (chartUnsupportedReason == null) from
// `verified` (buildable + scanner verification: complete capture, no timer,
// no data/geometry function stripped, real series data). Only verified ids
// are eligible for auto-onboarding.
import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter_example/chart_support.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final Directory root = _repoRoot();
  final Directory coverageDir = _coverageDir(root);
  final bool ready = File('${coverageDir.path}/manifest.json').existsSync() &&
      Directory('${coverageDir.path}/options').existsSync();

  test(
    'Every convertible official option gets a stable buildable / verified verdict',
    skip: ready
        ? false
        : 'tools/coverage/options not generated; run node tools/scan_official_coverage.mjs first',
    () {
      final String first = _buildReport(root);
      final String second = _buildReport(root);
      expect(second, first, reason: 'Scanning the same manifest twice must give identical results');

      final File report = File('${coverageDir.path}/report.json');
      report.parent.createSync(recursive: true);
      final File temporary = File('${report.path}.tmp');
      temporary.writeAsStringSync(first);
      temporary.renameSync(report.path);

      expect(report.existsSync(), isTrue);
      expect(report.readAsStringSync(), first);
    },
  );
}

Directory _repoRoot() {
  Directory current = Directory.current;
  for (var i = 0; i < 5; i++) {
    if (File('${current.path}/tools/coverage/manifest.json').existsSync()) {
      return current;
    }
    final Directory parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }
  fail(
      'tools/coverage/manifest.json not found; run node tools/scan_official_coverage.mjs first');
}

Directory _coverageDir(Directory root) {
  final String? override = Platform.environment['COVERAGE_DIR'];
  if (override != null && override.isNotEmpty) {
    return Directory(override).absolute;
  }
  return Directory('${root.path}/tools/coverage');
}

String _buildReport(Directory root) {
  final Directory coverageDir = _coverageDir(root);
  final File manifestFile = File('${coverageDir.path}/manifest.json');
  final Map<String, dynamic> manifest =
      jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
  final List<Map<String, dynamic>> manifestEntries =
      (manifest['entries'] as List<dynamic>).cast<Map<String, dynamic>>();
  final Map<String, Map<String, dynamic>> byId = <String, Map<String, dynamic>>{
    for (final Map<String, dynamic> item in manifestEntries)
      item['id'] as String: item,
  };

  final List<Map<String, dynamic>> examples = (jsonDecode(
          File('${root.path}/example/assets/official/examples.json')
              .readAsStringSync()) as List<dynamic>)
      .cast<Map<String, dynamic>>();

  final List<Map<String, Object?>> uniqueEntries = <Map<String, Object?>>[];
  for (final Map<String, dynamic> item in manifestEntries) {
    final String id = item['id'] as String;
    final bool excluded = item['excluded'] == true;
    final bool converted = item['converted'] == true;
    bool buildable = false;
    bool verified = false;
    String? reason;
    List<String> gaps = const <String>[];
    if (!excluded && converted) {
      final File optionFile = File('${coverageDir.path}/options/$id.json');
      expect(optionFile.existsSync(), isTrue,
          reason: 'Manifest claims a converted option is missing: $id');
      final Object? decoded = jsonDecode(optionFile.readAsStringSync());
      expect(decoded, isA<Map<String, dynamic>>(), reason: 'option is not an object: $id');
      final Map<String, dynamic> option = decoded as Map<String, dynamic>;
      try {
        gaps = optionRenderGaps(option);
      } catch (error) {
        gaps = <String>['gaps:${error.runtimeType}'];
      }
      try {
        reason = chartUnsupportedReason(option);
        buildable = reason == null;
      } catch (error) {
        // One bad option must not abort the whole batch.
        reason = 'runtime:${error.runtimeType}: ${_firstLine('$error')}';
        buildable = false;
      }
      verified = buildable &&
          item['blocked'] == null &&
          item['captureMode'] != null &&
          (item['seriesCount'] as num? ?? 0) > 0 &&
          (item['stripped'] as List<dynamic>? ?? const <dynamic>[]).every(
              (dynamic strip) =>
                  (strip as Map<String, dynamic>)['kind'] == 'presentation');
      if (buildable && !verified && item['error'] != null) {
        reason = item['error'] as String;
      }
    } else if (excluded) {
      reason = 'excluded';
    } else {
      reason = (item['error'] as String?) ??
          'blocked:${item['blocked'] ?? 'unknown'}';
    }
    uniqueEntries.add(<String, Object?>{
      'id': id,
      'title': item['title'],
      'category': item['category'],
      'categories': item['categories'],
      'excluded': excluded,
      'converted': converted,
      'blocked': item['blocked'],
      'captureMode': item['captureMode'],
      'seriesCount': item['seriesCount'],
      'handlerCount': item['handlerCount'] ?? 0,
      'zrHandlerCount': item['zrHandlerCount'] ?? 0,
      'gaps': gaps,
      'hasFunctions': item['hasFunctions'],
      'stripped': item['stripped'],
      'optionHash': item['optionHash'],
      'buildable': buildable,
      'verified': verified,
      'reason': reason,
    });
  }
  uniqueEntries.sort((Map<String, Object?> a, Map<String, Object?> b) {
    return (a['id'] as String).compareTo(b['id'] as String);
  });
  final Map<String, Map<String, Object?>> uniqueById =
      <String, Map<String, Object?>>{
    for (final Map<String, Object?> item in uniqueEntries)
      item['id'] as String: item,
  };

  final List<Map<String, Object?>> catalogEntries = <Map<String, Object?>>[];
  for (final Map<String, dynamic> example in examples) {
    final String id = example['id'] as String;
    final Map<String, Object?>? item = uniqueById[id];
    catalogEntries.add(<String, Object?>{
      'id': id,
      'title': example['title'],
      'category': example['category'],
      'excluded': item?['excluded'] ?? true,
      'converted': item?['converted'] ?? false,
      'buildable': item?['buildable'] ?? false,
      'verified': item?['verified'] ?? false,
      'reason': item?['reason'],
    });
  }

  int uniqueWhere(bool Function(Map<String, Object?>) test) =>
      uniqueEntries.where(test).length;
  final int uniqueExcluded = uniqueWhere((e) => e['excluded'] == true);
  final int uniqueConverted = uniqueWhere((e) => e['converted'] == true);
  final int uniqueBuildable = uniqueWhere((e) => e['buildable'] == true);
  final int uniqueVerified = uniqueWhere((e) => e['verified'] == true);
  final int catalogExcluded =
      catalogEntries.where((e) => e['excluded'] == true).length;
  final int catalogBuildable =
      catalogEntries.where((e) => e['buildable'] == true).length;
  final int catalogVerified =
      catalogEntries.where((e) => e['verified'] == true).length;

  final Map<String, Object?> report = <String, Object?>{
    'generatedFrom': 'tools/coverage/manifest.json',
    'manifest': <String, Object?>{
      'totalEntries': manifest['totalEntries'],
      'uniqueIds': manifest['uniqueIds'],
      'excludedIds': manifest['excludedIds'],
      'inScopeEntries': manifest['inScopeEntries'],
      'inScopeUniqueIds': manifest['inScopeUniqueIds'],
      'inScopeCategoryUniqueIds': manifest['inScopeCategoryUniqueIds'],
    },
    'summary': <String, Object?>{
      'unique': <String, Object?>{
        'total': uniqueEntries.length,
        'excluded': uniqueExcluded,
        'scoped': uniqueEntries.length - uniqueExcluded,
        'converted': uniqueConverted,
        'buildable': uniqueBuildable,
        'verified': uniqueVerified,
      },
      'catalog': <String, Object?>{
        'total': catalogEntries.length,
        'excluded': catalogExcluded,
        'inScope': catalogEntries.length - catalogExcluded,
        'buildable': catalogBuildable,
        'verified': catalogVerified,
      },
    },
    'entries': uniqueEntries,
    'catalog': catalogEntries,
  };
  expect(uniqueEntries.length, byId.length);
  expect(catalogEntries.length, 365);
  return '${const JsonEncoder.withIndent('  ').convert(report)}\n';
}

String _firstLine(String message) {
  final int index = message.indexOf('\n');
  return index < 0 ? message : message.substring(0, index);
}

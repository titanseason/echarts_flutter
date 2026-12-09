// CI contract test for the committed coverage artifacts.
//
// It does not run the scanner, Chrome, or the network. It proves that every
// verified official id in tools/coverage/report.json is reachable from a
// ChartCase with a fixture, light/dark 800x520 screenshots, and a matching
// screenshot manifest hash. Excluded / unsupported ids are allowed to be
// absent. It also protects hand-written full cases from auto-case downgrades.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:echarts_flutter_example/main.dart';
import 'package:echarts_flutter_example/official_auto_cases.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final Directory root = _repoRoot();
  final Map<String, dynamic> report = _readJson(
    File('${root.path}/tools/coverage/report.json'),
  );
  final Map<String, dynamic> manifest = _readJson(
    File('${root.path}/tools/coverage/manifest.json'),
  );
  final Map<String, dynamic> shots = _readJson(
    File('${root.path}/example/assets/echarts/manifest.json'),
  );
  final List<Map<String, dynamic>> examples = (jsonDecode(
          File('${root.path}/example/assets/official/examples.json')
              .readAsStringSync()) as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final List<Map<String, dynamic>> uniqueEntries =
      (report['entries'] as List<dynamic>).cast<Map<String, dynamic>>();
  final Set<String> autoIds =
      kAutoCases.map((ChartCase item) => item.id).toSet();
  final List<ChartCase> manualCases =
      kAllCases.where((ChartCase item) => !autoIds.contains(item.id)).toList();
  final Map<String, List<ChartCase>> byOfficialId = <String, List<ChartCase>>{};
  for (final ChartCase item in kAllCases) {
    final String? id = _officialId(item.link);
    if (id == null) continue;
    (byOfficialId[id] ??= <ChartCase>[]).add(item);
  }

  test('Report counts match the manifest; excluded is fixed at 66', () {
    expect(manifest['totalEntries'], 365);
    expect(manifest['uniqueIds'], 329);
    expect(manifest['excludedIds'], 66);
    expect(manifest['inScopeEntries'], 299);
    expect(manifest['inScopeUniqueIds'], 263);
    expect(manifest['inScopeCategoryUniqueIds'], 268);
    expect(uniqueEntries.length, manifest['uniqueIds']);
    expect(report['catalog'], hasLength(365));
    final Map<String, dynamic> catalogSummary = (report['summary']
        as Map<String, dynamic>)['catalog'] as Map<String, dynamic>;
    expect(catalogSummary['buildable'], 135);
    expect(catalogSummary['verified'], 129);

    final Map<String, dynamic> summary =
        report['summary'] as Map<String, dynamic>;
    final Map<String, dynamic> unique =
        summary['unique'] as Map<String, dynamic>;
    expect(unique['total'], 329);
    expect(unique['excluded'], 66);
    expect(unique['scoped'], 263);
    expect(unique['buildable'], 124);
    expect(unique['verified'], 118);

    var full = 0;
    var degraded = 0;
    var unsupported = 0;
    for (final Map<String, dynamic> example in examples) {
      final CatalogSupport support = _bestSupport(
          byOfficialId[example['id'] as String] ?? const <ChartCase>[]);
      switch (support) {
        case CatalogSupport.full:
          full += 1;
        case CatalogSupport.degraded:
          degraded += 1;
        case CatalogSupport.unsupported:
          unsupported += 1;
      }
    }
    expect(full, 66);
    // Product rule: auto-verified cases are promoted to full when they say "未检测到已知未支持项"
    // (+14); local variants are judged by real gaps and no longer downgraded for isVariant (+14).
    // Specific gaps / multi-grid / category overflow stay degraded / unsupported.
    expect(degraded, 66);
    expect(unsupported, 233);
    expect(full + degraded + unsupported, examples.length);

    // The car dashboard is beyond the current rendering subset: explicitly unsupported, cannot serve as a comparison case.
    final ChartCase gaugeCar =
        kAutoCases.firstWhere((ChartCase item) => item.id == 'EX-gauge-car');
    expect(gaugeCar.supported, isFalse);
    expect(gaugeCar.catalogSupport, CatalogSupport.unsupported);

    final Map<String, Map<String, dynamic>> manifestById =
        <String, Map<String, dynamic>>{
      for (final dynamic raw in manifest['entries'] as List<dynamic>)
        (raw as Map<String, dynamic>)['id'] as String: raw,
    };
    for (final Map<String, dynamic> entry in uniqueEntries) {
      final Map<String, dynamic>? source = manifestById[entry['id']];
      expect(source, isNotNull, reason: 'report has extra ${entry['id']}');
      expect(entry['optionHash'], source!['optionHash'],
          reason: 'report/manifest optionHash mismatch: ${entry['id']}');
    }
  });

  test('Every verified official example has a fixture, light/dark screenshots, and a screenshot manifest', () async {
    final Map<String, dynamic> cases = (shots['cases'] as Map<String, dynamic>);
    final List<String> missing = <String>[];
    for (final Map<String, dynamic> entry in uniqueEntries) {
      if (entry['verified'] != true) continue;
      final String id = entry['id'] as String;
      final List<ChartCase>? candidates = byOfficialId[id];
      if (candidates == null || candidates.isEmpty) {
        missing.add('$id (no ChartCase)');
        continue;
      }
      final ChartCase chartCase = candidates.firstWhere(
        (ChartCase item) => item.supported,
        orElse: () => candidates.first,
      );
      final String prefix = '${root.path}/example/';
      final File fixture = File('${prefix}assets/options/${chartCase.id}.json');
      if (!fixture.existsSync()) {
        missing.add('$id (missing ${chartCase.id}.json)');
        continue;
      }
      for (final String suffix in <String>['', '_dark']) {
        final File shot =
            File('${prefix}assets/echarts/${chartCase.id}$suffix.png');
        if (!shot.existsSync() || shot.lengthSync() < 1000) {
          missing.add('$id (missing screenshot ${chartCase.id}$suffix.png)');
        }
      }
      final Map<String, dynamic>? record =
          cases[chartCase.id] as Map<String, dynamic>?;
      if (record == null) {
        missing.add('$id (screenshot manifest missing ${chartCase.id})');
        continue;
      }
      final String actualHash = _fnv1aHex(fixture.readAsBytesSync());
      if (record['optionHash'] != actualHash) {
        missing
            .add('$id (option hash mismatch: ${record['optionHash']} != $actualHash)');
      }
      for (final String key in <String>['light', 'dark']) {
        final Map<String, dynamic>? shot = record[key] as Map<String, dynamic>?;
        if (shot == null) {
          missing.add('$id (manifest missing $key)');
          continue;
        }
        if (shot['width'] != 800 || shot['height'] != 520) {
          missing.add('$id ($key recorded size is not 800x520)');
        }
        final String fileName = shot['file'] as String;
        final File file = File('${prefix}assets/echarts/$fileName');
        if (!file.existsSync()) {
          missing.add('$id (missing $fileName)');
          continue;
        }
        final Uint8List bytes = file.readAsBytesSync();
        final ByteData data = ByteData.sublistView(bytes);
        if (data.getUint32(16) != 800 || data.getUint32(20) != 520) {
          missing.add('$id ($fileName actual size is not 800x520)');
        }
        if (shot['bytes'] != bytes.length) {
          missing
              .add('$id ($fileName byte count drifted: ${shot['bytes']} != ${bytes.length})');
        }
        final int nonBackground = await _nonBackgroundPixels(bytes);
        if (nonBackground < 500 || nonBackground / (800 * 520) < 0.002) {
          missing.add('$id ($fileName looks blank: $nonBackground non-background pixels)');
        }
      }
    }
    expect(missing, isEmpty, reason: missing.join('\n'));
  });

  test('A blank PNG has no non-background pixels and cannot pass the screenshot contract', () async {
    // A 1x1 opaque white PNG; the algorithm counts pixels for any size.
    final Uint8List blank = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
    );
    expect(await _nonBackgroundPixels(blank), 0);
  });

  test('All screenshots have correct bytes, dimensions, hash, and non-empty pixels', () async {
    final Map<String, dynamic> cases = shots['cases'] as Map<String, dynamic>;
    final List<String> problems = <String>[];
    final String prefix = '${root.path}/example/assets/echarts/';
    for (final MapEntry<String, dynamic> entry in cases.entries) {
      final Map<String, dynamic> record = entry.value as Map<String, dynamic>;
      for (final String key in <String>['light', 'dark']) {
        final Map<String, dynamic>? shot = record[key] as Map<String, dynamic>?;
        if (shot == null) {
          problems.add('${entry.key} (missing $key)');
          continue;
        }
        final File file = File('$prefix${shot['file']}');
        if (!file.existsSync()) {
          problems.add('${entry.key} (missing ${shot['file']})');
          continue;
        }
        final Uint8List bytes = file.readAsBytesSync();
        if (bytes.length != shot['bytes']) {
          problems.add('${entry.key} ($key byte count drifted)');
        }
        if (shot['pngHash'] != _fnv1aHex(bytes)) {
          problems.add('${entry.key} ($key pngHash mismatch)');
        }
        final ByteData data = ByteData.sublistView(bytes);
        if (data.getUint32(16) != 800 || data.getUint32(20) != 520) {
          problems.add('${entry.key} ($key size is not 800x520)');
        }
        final int nonBackground = await _nonBackgroundPixels(bytes);
        if (nonBackground < 500 || nonBackground / (800 * 520) < 0.002) {
          problems.add('${entry.key} ($key looks blank: $nonBackground)');
        }
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('No orphan screenshots; light/dark come in pairs', () {
    final Directory dir = Directory('${root.path}/example/assets/echarts');
    final Set<String> caseIds =
        kAllCases.map((ChartCase item) => item.id).toSet();
    final Set<String> seenLight = <String>{};
    final Set<String> seenDark = <String>{};
    final List<String> orphans = <String>[];
    for (final FileSystemEntity entity in dir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.png')) continue;
      final String name = entity.uri.pathSegments.last;
      final bool dark = name.endsWith('_dark.png');
      final String id = name.replaceFirst(RegExp(r'_dark\.png$'), '.png');
      final String caseId =
          id.endsWith('.png') ? id.substring(0, id.length - 4) : id;
      if (!caseIds.contains(caseId)) {
        orphans.add(name);
        continue;
      }
      (dark ? seenDark : seenLight).add(caseId);
    }
    expect(orphans, isEmpty, reason: 'Orphan screenshots: ${orphans.join(', ')}');
    final Map<String, dynamic> cases =
        _readJson(File('${dir.path}/manifest.json'))['cases']
            as Map<String, dynamic>;
    for (final String id in caseIds) {
      if (!seenLight.contains(id)) orphans.add('$id (missing light PNG)');
      if (!seenDark.contains(id)) orphans.add('$id (missing dark PNG)');
      if (!cases.containsKey(id)) orphans.add('$id (missing manifest)');
    }
    expect(orphans, isEmpty, reason: orphans.join('\n'));
  });

  test('Handwritten full cases are not downgraded by auto cases; full is at least 20', () {
    final List<String> downgraded = <String>[];
    for (final ChartCase item in manualCases) {
      if (!item.supported) continue;
      if (item.catalogSupport != null &&
          item.catalogSupport != CatalogSupport.full) {
        continue;
      }
      final String? id = _officialId(item.link);
      if (id == null) continue;
      final CatalogSupport best =
          _bestSupport(byOfficialId[id] ?? const <ChartCase>[]);
      if (best != CatalogSupport.full) {
        downgraded.add('${item.id} ($id)');
      }
    }
    expect(downgraded, isEmpty, reason: 'Handwritten full cases were downgraded: ${downgraded.join(', ')}');

    int full = 0;
    for (final Map<String, dynamic> example in examples) {
      final List<ChartCase> candidates =
          byOfficialId[example['id'] as String] ?? const <ChartCase>[];
      if (_bestSupport(candidates) == CatalogSupport.full) full += 1;
    }
    expect(full, greaterThanOrEqualTo(20));
  });

  test('Auto cases do not overlap handwritten cases (including degraded ones); one case per verified id', () {
    final Set<String> manualSupported = <String>{
      for (final ChartCase item in manualCases)
        if (item.supported && _officialId(item.link) != null)
          _officialId(item.link)!,
    };
    final Set<String> autoOfficialIds = <String>{};
    for (final ChartCase item in kAutoCases) {
      final String? id = _officialId(item.link);
      expect(id, isNotNull, reason: '${item.id} is missing its official link');
      expect(item.verification, ChartVerification.auto, reason: item.id);
      expect(autoOfficialIds.add(id!), isTrue, reason: 'Duplicate auto case: $id');
      expect(manualSupported.contains(id), isFalse,
          reason: 'Auto case covers a handwritten case (including degraded ones): $id');
      final Map<String, dynamic> entry = uniqueEntries.firstWhere(
        (Map<String, dynamic> item) => item['id'] == id,
        orElse: () => <String, dynamic>{},
      );
      expect(entry['verified'], isTrue, reason: 'Auto case is not verified: $id');
      expect(entry['excluded'], isFalse, reason: 'Auto case belongs to an excluded category: $id');
    }
    final List<String> sortedIds =
        kAutoCases.map((ChartCase item) => item.id).toList()..sort();
    expect(kAutoCases.map((ChartCase item) => item.id).toList(),
        orderedEquals(sortedIds));
  });

  test('Known field gaps are written into the matching auto case degradationNote', () {
    List<dynamic> gapsOf(String id) {
      final Map<String, dynamic> entry = uniqueEntries.firstWhere(
        (Map<String, dynamic> item) => item['id'] == id,
        orElse: () => <String, dynamic>{},
      );
      expect(entry, isNotEmpty, reason: 'report is missing $id');
      return (entry['gaps'] as List<dynamic>? ?? const <dynamic>[]);
    }

    const String continuousGap = 'series 连续 visualMap 颜色映射未实现（按调色板着色）';
    // line continuous visualMap is wired to gradients; line-gradient is still a two-grid case that cannot build,
    // but the gap list must be empty ("two-grid unsupported" must not be mixed into a visualMap gap).
    expect(gapsOf('line-gradient'), isEmpty,
        reason: 'line continuous visualMap is already consumed; the color gap should not be reported');
    // dataZoom's x / y initial windows are all wired up; EX-line-function's x / y are both value
    // axes, so the initial windows take effect via startValue/endValue and no dataZoom gap should be reported anymore.
    final List<dynamic> lineFunctionGaps = gapsOf('line-function');
    final List<String> dataZoomGaps = lineFunctionGaps
        .whereType<String>()
        .where((String gap) => gap.contains('dataZoom'))
        .toList();
    expect(dataZoomGaps, isEmpty,
        reason: 'x / y initial window is implemented; startValue/endValue are no longer rendering gaps');
    expect(lineFunctionGaps, isNot(contains(continuousGap)));
    final ChartCase lineFunction = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-line-function',
    );
    expect(lineFunction.degradationNote, isNot(contains('dataZoom')));
    // custom (polar) / sunburst have no registered capabilities; still disclosed as-is.
    for (final String id in <String>[
      'custom-polar-heatmap',
      'sunburst-visualMap',
    ]) {
      expect(gapsOf(id), contains(continuousGap), reason: id);
    }

    // bar is wired for continuous visualMap coloring, so dataset-encode0 no longer reports that gap;
    // keep the assertion to prevent the old wording from coming back.
    final ChartCase dataset = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-dataset-encode0',
    );
    expect(dataset.degradationNote, isNot(contains(continuousGap)));
    expect(dataset.degradationNote, contains('未检测到已知未支持项'));

    // gauge splitNumber / pointer geometry / pointer.itemStyle / anchor / roundCap /
    // rich / rotate / tick auto colors are wired up; only real gaps like valueAnimation remain.
    final ChartCase gauge =
        kAutoCases.firstWhere((ChartCase item) => item.id == 'EX-gauge');
    expect(gauge.degradationNote, isNot(contains('splitNumber')));
    expect(gauge.degradationNote, isNot(contains('pointer')));
    expect(gauge.degradationNote, isNot(contains('anchor')));
    expect(gauge.degradationNote, contains('未检测到已知未支持项'));
    final ChartCase gaugeProgress = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-gauge-progress',
    );
    expect(
      gaugeProgress.degradationNote,
      contains('gauge detail.valueAnimation 未实现（数值直出）'),
    );
    expect(gaugeProgress.degradationNote, isNot(contains('anchor')));
    expect(gaugeProgress.degradationNote, isNot(contains('splitNumber')));
    final ChartCase gaugeGrade = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-gauge-grade',
    );
    expect(
      gaugeGrade.degradationNote,
      contains('gauge detail.valueAnimation 未实现（数值直出）'),
    );
    for (final String implemented in <String>[
      'roundCap',
      'tangential',
      'detail.rich',
      "color:'auto'",
    ]) {
      expect(gaugeGrade.degradationNote, isNot(contains(implemented)),
          reason: implemented);
    }

    // H11: axisLabel auto-density is implemented; rich text is still a real gap.
    expect(
      gapsOf('bar-rich-text'),
      contains('axisLabel.rich 未实现（富文本/图标按纯文本）'),
    );

    // visualMap multiple controllers: bar / scatter / heatmap already draw each one and each range;
    // both of AQI's control bars are wired up, so multi-map consumption / controller gaps are no longer reported.
    expect(
      gapsOf('scatter-aqi-color'),
      isNot(contains(
        'visualMap 多 map 消费未实现（非 bar / scatter / heatmap 只消费第一条）',
      )),
    );
    expect(
      gapsOf('scatter-aqi-color'),
      isNot(contains(
        'visualMap 多控制器布局未实现精确 box 自动避让（缺省位置可能重叠）',
      )),
    );
    final ChartCase aqi = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-scatter-aqi-color',
    );
    expect(aqi.degradationNote, isNot(contains('visualMap')));
    // The multi-map consumption range for radar / parallel is still a real gap; the official catalog has no
    // verified radar + multi-map case, so disclosure for synthesized options is covered by
    // `example/test/chart_support_test.dart`.

    final ChartCase pie = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-pie-labelLine-adjust',
    );
    // Rich-text width truncation is implemented, so generated output should no longer disclose that gap; maxSurfaceAngle is still not implemented.
    expect(
      pie.degradationNote,
      contains('pie labelLine.maxSurfaceAngle 未实现（显式忽略，引导线保持直线两段）'),
    );
    expect(
      pie.degradationNote,
      isNot(contains('pie label.rich 宽度截断未实现（富文本保留全文，仅纯文本截断）')),
    );

    // H8: bar / pictorialBar linear gradients are consumed; "falling back to solid color" is no longer disclosed.
    const String gradientGap = 'itemStyle.color 渐变未实现（回退纯色）';
    for (final String id in <String>[
      'bar-gradient',
      'pictorialBar-dotted',
      'pictorialBar-body-fill',
    ]) {
      expect(gapsOf(id), isNot(contains(gradientGap)), reason: id);
    }
    // H8: pictorialBar's markPoint / markLine / markArea are wired up, so generated output
    // must no longer say "not rendered".
    final ChartCase bodyFill = kAutoCases.firstWhere(
      (ChartCase item) => item.id == 'EX-pictorialBar-body-fill',
    );
    expect(bodyFill.degradationNote, isNot(contains('未渲染')));
    expect(bodyFill.degradationNote, contains('按子集渲染'));

    // H7: markArea borders are implemented, so scatter-weight's transparent dashed box no longer produces a gap.
    expect(gapsOf('scatter-weight'), isEmpty);
  });

  test('The fallback copy states no known unsupported items, while specific gaps are still listed one by one', () {
    const String fallbackNote = '未检测到已知未支持项';
    const String legacyNote = '未列出的样式/交互未逐项核对';

    bool hasMarkGap(Map<String, dynamic> option) {
      final dynamic series = option['series'];
      final List<dynamic> seriesList =
          series is List<dynamic> ? series : <dynamic>[series];
      return seriesList.any(
        (dynamic item) =>
            item is Map<String, dynamic> &&
            (item['markPoint'] != null ||
                item['markLine'] != null ||
                item['markArea'] != null),
      );
    }

    bool hasCrossPointer(Map<String, dynamic> option) {
      final Map<String, dynamic>? tooltip =
          option['tooltip'] as Map<String, dynamic>?;
      final Map<String, dynamic>? axisPointer =
          option['axisPointer'] as Map<String, dynamic>?;
      return (tooltip?['axisPointer'] as Map<String, dynamic>?)?['type'] ==
              'cross' ||
          axisPointer?['type'] == 'cross';
    }

    final List<String> fallbackIds = <String>[];
    final List<String> gapIds = <String>[];
    for (final ChartCase item in kAutoCases) {
      final String? id = _officialId(item.link);
      if (id == null) continue;
      final Map<String, dynamic> entry = uniqueEntries.firstWhere(
        (Map<String, dynamic> candidate) => candidate['id'] == id,
        orElse: () => <String, dynamic>{},
      );
      expect(entry, isNotEmpty, reason: 'report is missing $id');
      final List<String> gaps = (entry['gaps'] as List<dynamic>? ??
              const <dynamic>[])
          .whereType<String>()
          .where((String gap) => gap.isNotEmpty)
          .toList();

      // When there are gaps, list each one in the note; they must not be swallowed by the fallback wording.
      for (final String gap in gaps) {
        expect(item.degradationNote, contains(gap),
            reason: '${item.id} does not list gap: $gap');
      }
      if (gaps.isNotEmpty) {
        gapIds.add(item.id);
        expect(item.degradationNote, isNot(contains(fallbackNote)),
            reason: '${item.id} has specific gaps and cannot use the fallback copy');
        continue;
      }

      final Map<String, dynamic> option = _readJson(
        File('${root.path}/example/assets/options/${item.id}.json'),
      );
      final bool hasOtherGap = option['toolbox'] != null ||
          option['graphic'] != null ||
          option['brush'] != null ||
          hasCrossPointer(option) ||
          hasMarkGap(option) ||
          (entry['handlerCount'] ?? 0) > 0 ||
          (entry['zrHandlerCount'] ?? 0) > 0 ||
          ((entry['stripped'] as List<dynamic>?) ?? const <dynamic>[])
              .whereType<Map<String, dynamic>>()
              .any((Map<String, dynamic> strip) =>
                  strip['kind'] == 'presentation');
      if (hasOtherGap) continue;

      // With no known gaps at all, the note must explicitly say "未检测到", not imply unlisted items remain.
      fallbackIds.add(item.id);
      expect(item.degradationNote, contains(fallbackNote), reason: item.id);
      expect(item.degradationNote, isNot(contains(legacyNote)), reason: item.id);
    }

    expect(fallbackIds, isNotEmpty, reason: 'Fallback copy branch is not covered');
    expect(gapIds, isNotEmpty, reason: 'Specific gap branch is not covered');
  });

  test('PIE-01 / CALENDAR-01 stay handwritten degraded and are not promoted by auto cases', () {
    for (final String id in <String>['PIE-01', 'CALENDAR-01']) {
      final ChartCase item = kAllCases.firstWhere((ChartCase c) => c.id == id);
      expect(item.catalogSupport, CatalogSupport.degraded, reason: id);
      final String? official = _officialId(item.link);
      expect(official, isNotNull, reason: id);
      expect(
        kAutoCases.any((ChartCase c) => _officialId(c.link) == official),
        isFalse,
        reason: '$id already has a handwritten case; no EX case may be generated',
      );
    }
  });

  test('Local case groups sum up with unique IDs, and excluded ones stay out of the catalog', () {
    expect(kAutoCases.length, 65);
    expect(kAllCases.length, 136);
    expect(kAllCases.length,
        kLineCases.length + kSeriesCases.length + kAutoCases.length);
    final List<String> ids =
        kAllCases.map((ChartCase item) => item.id).toList();
    expect(ids.toSet().length, ids.length);

    final Set<String> excludedIds = <String>{
      for (final Map<String, dynamic> entry in uniqueEntries)
        if (entry['excluded'] == true) entry['id'] as String,
    };
    final List<String> leaked = <String>[];
    for (final ChartCase item in kAllCases) {
      final String? id = _officialId(item.link);
      if (id != null && excludedIds.contains(id)) {
        leaked.add('${item.id} -> $id');
      }
    }
    expect(leaked, isEmpty,
        reason: 'excluded id appears in kAllCases: ${leaked.join(', ')}');
  });
}

Map<String, dynamic> _readJson(File file) {
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

Directory _repoRoot() {
  Directory current = Directory.current;
  for (var i = 0; i < 5; i++) {
    if (File('${current.path}/tools/coverage/report.json').existsSync()) {
      return current;
    }
    final Directory parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }
  fail('tools/coverage/report.json not found');
}

String? _officialId(String? link) {
  if (link == null) return null;
  return Uri.tryParse(link)?.queryParameters['c'];
}

CatalogSupport _supportOf(ChartCase item) => displaySupportOf(item);

int _rank(CatalogSupport support) {
  switch (support) {
    case CatalogSupport.unsupported:
      return 0;
    case CatalogSupport.degraded:
      return 1;
    case CatalogSupport.full:
      return 2;
  }
}

CatalogSupport _bestSupport(List<ChartCase> candidates) {
  CatalogSupport best = CatalogSupport.unsupported;
  for (final ChartCase item in candidates) {
    final CatalogSupport status = _supportOf(item);
    if (_rank(status) > _rank(best)) best = status;
  }
  return best;
}

/// Count clearly different pixels using the top-left pixel as the background color; same rule as the screenshot generation script.
Future<int> _nonBackgroundPixels(Uint8List bytes) async {
  final ui.Codec codec = await ui.instantiateImageCodec(bytes);
  final ui.FrameInfo frame = await codec.getNextFrame();
  final ui.Image image = frame.image;
  final ByteData? rgba =
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (rgba == null) {
    image.dispose();
    codec.dispose();
    return 0;
  }
  final int backgroundR = rgba.getUint8(0);
  final int backgroundG = rgba.getUint8(1);
  final int backgroundB = rgba.getUint8(2);
  var count = 0;
  for (var offset = 0; offset < rgba.lengthInBytes; offset += 4) {
    final int deltaR = (rgba.getUint8(offset) - backgroundR).abs();
    final int deltaG = (rgba.getUint8(offset + 1) - backgroundG).abs();
    final int deltaB = (rgba.getUint8(offset + 2) - backgroundB).abs();
    if (deltaR > 12 || deltaG > 12 || deltaB > 12) count += 1;
  }
  image.dispose();
  codec.dispose();
  return count;
}

String _fnv1aHex(List<int> bytes) {
  var hash = 0x811c9dc5;
  for (final int byte in bytes) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return 'fnv1a32:${hash.toRadixString(16).padLeft(8, '0')}';
}

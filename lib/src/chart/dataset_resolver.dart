import 'dart:math' as math;

import 'visual_map.dart' show VisualMap;

/// Parser for the ECharts `dataset` subset.
///
/// **Internal API**: this file is not publicly exported by
/// `package:echarts_flutter`; callers should use `ChartModel.parse` (which
/// runs this parser internally). Only tests / same-package implementations
/// may reference it directly.
///
/// Parsing happens before `ChartModel.parse` builds `SeriesModel`: it
/// materializes `dataset.source` + `dimensions` + `sourceHeader` +
/// `seriesLayoutBy` + `encode` (plus the `filter` / `sort` transforms) into
/// the `series.data` shape existing renderers already understand, and writes
/// the category axis labels back to `xAxis.data` / `yAxis.data`.
///
/// References (local `.refs/echarts`):
/// - `src/data/Source.ts`: source format detection, the `sourceHeader: 'auto'` probing rules
/// - `src/data/helper/sourceHelper.ts`: the "column-first / value-first" assignment of the dataset default encode
/// - `src/component/transform/filterTransform.ts`
/// - `src/component/transform/sortTransform.ts`
/// - `src/data/helper/dataValueHelper.ts`: the comparison and sorting rules for filter / sort
///
/// **Invariants**
/// - [resolveDatasetOption] is a pure function: it never mutates the
///   caller-provided Map / List and returns a new option (returning the
///   input unchanged when there is nothing to parse).
/// - Only series "without an explicit `series.data`" are handled: when
///   `series.data` is non-empty the dataset is ignored (matching ECharts
///   `querySeriesUpstreamDatasetModel`).
/// - With no `dataset`, an empty `dataset`, or a non-array `series`, the
///   input is returned unchanged and existing `ChartModel.parse` behavior
///   is preserved.
/// - Unsupported transforms (`ecStat:*`, `boxplot`, `fromTransformResult`,
///   etc.) throw [UnsupportedError]; invalid configuration throws
///   [ArgumentError]. Never silently draws wrong data.
/// - Only consumes the `x` / `y` / `value` / `itemName` / `seriesName`
///   `encode` channels; other encode channels (`tooltip` / `label` etc.)
///   are kept as-is but not interpreted at this layer.
Map<String, dynamic> resolveDatasetOption(Map<String, dynamic> option) {
  final datasetOption = option['dataset'];
  if (datasetOption == null) return option;

  final rawSeries = option['series'];
  if (rawSeries is! List || rawSeries.isEmpty) return option;

  final rawDatasets = _asDatasetList(datasetOption);
  if (rawDatasets.isEmpty) return option;

  return _DatasetResolver(option, rawDatasets).resolve() ?? option;
}

List<Object?> _asDatasetList(Object? value) {
  if (value is List) return value;
  if (value is Map) return <Object?>[value];
  throw ArgumentError.value(
    value,
    'dataset',
    'dataset must be a Map or a List of Maps',
  );
}

/// **Internal read-only metadata** attached to a series after dataset materialization.
///
/// ECharts `series.data` keeps the complete source rows, so column-based
/// configs such as `visualMap.dimension: 0` read directly from the rows.
/// This implementation's `series.data` keeps only "category + value" pairs
/// for compatibility with existing renderers (see [SeriesModel.valueIndex]
/// / stacking / axis ranges), so a source row's third column (e.g. the
/// `score` of `dataset-encode0`) is dropped. Series hit by a visualMap
/// therefore additionally carry this object: the original dimension names +
/// the column data the visualMap actually references.
///
/// **Invariants**
/// - Written only when the option configures a `visualMap` and that
///   visualMap hits this series; charts without a visualMap pay zero cost
///   and their `series.data` shape is completely unchanged.
/// - [columns] only contains the dimension indexes referenced by the
///   visualMap; row order matches `series.data` one-to-one (`itemName` /
///   sorting / filter already applied to the same table).
/// - Read-only: never modified after materialization; stored as the raw
///   object in `SeriesModel.raw` under [DatasetSeriesMeta.optionKey].
class DatasetSeriesMeta {
  /// Creates metadata; normally constructed internally by the dataset parser.
  const DatasetSeriesMeta({
    required this.dimensionNames,
    required this.columns,
    this.xDim,
    this.yDim,
    this.itemNameDim,
    this.horizontal = false,
  });

  /// Internal key name inside the series option (underscore prefix, to avoid clashing with user configuration).
  static const String optionKey = '_datasetMeta';

  /// The original dataset's dimension names (in declaration order; anonymous columns are `null`).
  final List<String?> dimensionNames;

  /// Dimension index → column data (row order = the materialized dataIndex).
  final Map<int, List<Object?>> columns;

  /// The x dimension index in a cartesian coordinate system; `null` for non-cartesian series.
  final int? xDim;

  /// The y dimension index in a cartesian coordinate system; `null` for non-cartesian series.
  final int? yDim;

  /// The data item name dimension index.
  final int? itemNameDim;

  /// Horizontal (y category) layout; consistent with how [SeriesModel.valueIndex] is derived.
  final bool horizontal;
}

/// A dataset's `sourceLayout` / `seriesLayoutBy`.
enum _Layout { column, row }

enum _SourceFormat { arrayRows, objectRows }

/// The definition of one dimension: the name is optional, and the type is used for the ordinal decision of the default encode.
class _DimensionDef {
  const _DimensionDef({this.name, this.type});

  final String? name;
  final String? type;
}

/// A unified view of dimension values + row access.
///
/// - Raw array rows (column layout): `rows` are the data rows with the
///   header removed, `cell(dim, row) = rows[row][dim]`.
/// - Raw array rows (row layout): `rows` are all source rows, `dim` is the
///   row number, `cell(dim, row) = rows[dim][valueStart + row]` (transposed
///   access).
/// - Object rows: `rows` are normalized `Map<String, Object?>`, looked up by
///   dimension name.
/// - Transform output: always accessed as column layout.
class _Table {
  _Table({
    required this.format,
    required this.layout,
    required this.dimensions,
    required this.rows,
    required this.rowCount,
    this.valueStart = 0,
  });

  final _SourceFormat format;
  final _Layout layout;
  final List<_DimensionDef> dimensions;
  final List<Object?> rows;
  final int rowCount;

  /// The starting index of the data columns inside source rows under row layout (skipping the header column).
  final int valueStart;

  int get dimensionCount => dimensions.length;

  String? dimensionName(int index) {
    if (index < 0 || index >= dimensions.length) return null;
    return dimensions[index].name;
  }

  Object? cell(int dimension, int row) {
    if (dimension < 0 || dimension >= dimensions.length) return null;
    if (row < 0 || row >= rowCount) return null;

    switch (format) {
      case _SourceFormat.objectRows:
        final name = dimensions[dimension].name;
        if (name == null) return null;
        final item = rows[row];
        return item is Map ? item[name] : null;
      case _SourceFormat.arrayRows:
        if (layout == _Layout.column) {
          final item = rows[row];
          if (item is! List) return null;
          final index = dimension;
          return index < item.length ? item[index] : null;
        }
        final item = rows[dimension];
        if (item is! List) return null;
        final index = valueStart + row;
        return index < item.length ? item[index] : null;
    }
  }

  /// A transform chain only does "filtering / sorting"; dimension definitions and access patterns stay unchanged.
  _Table withRows(List<Object?> newRows) {
    return _Table(
      format: format,
      layout: _Layout.column,
      dimensions: dimensions,
      rows: newRows,
      rowCount: newRows.length,
    );
  }
}

/// The raw configuration and parse cache of one `dataset` entry.
class _DatasetEntry {
  _DatasetEntry(this.index, this.raw, this.id);

  final int index;
  final Map<String, dynamic> raw;
  final String? id;

  final Map<_Layout, _Table> rootViews = <_Layout, _Table>{};
  _Table? transformed;

  bool get hasTransform => raw['transform'] != null;
  bool get hasSource => raw['source'] != null;
}

/// Default encode assignment cursor (same rules as ECharts `datasetMap`).
class _DimensionCursor {
  int valueWayDim = 0;
  int categoryWayDim = 1;
}

/// The dimension mapping result for a single series.
class _Mapping {
  _Mapping({
    required this.valueDims,
    this.xDim,
    this.yDim,
    this.horizontal = false,
    this.itemNameDim,
    this.seriesNameDim,
  });

  final List<int> valueDims;

  /// The x / y dimensions in a cartesian coordinate system; `null` for non-cartesian series.
  final int? xDim;
  final int? yDim;

  /// The y axis is a category axis (horizontal bars), so data items are ordered as `[y category, x value]`.
  final bool horizontal;
  final int? itemNameDim;
  final int? seriesNameDim;
}

class _DatasetResolver {
  _DatasetResolver(this.option, List<Object?> rawDatasets)
      : _entries = _buildEntries(rawDatasets);

  final Map<String, dynamic> option;
  final List<_DatasetEntry> _entries;
  final Set<int> _resolving = <int>{};
  final Map<String, _DimensionCursor> _cursors = <String, _DimensionCursor>{};
  final Map<String, _AxisState> _axisStates = <String, _AxisState>{};
  final Map<String, List<Object?>> _axisDomains = <String, List<Object?>>{};

  late final List<Object?> _rawXAxes = _axisList(option['xAxis']);
  late final List<Object?> _rawYAxes = _axisList(option['yAxis']);
  List<Object?>? _outXAxes;
  List<Object?>? _outYAxes;
  bool _axesChanged = false;

  late final bool _hasScatterSeries = (option['series'] as List)
      .any((item) => item is Map && item['type'] == 'scatter');

  static List<_DatasetEntry> _buildEntries(List<Object?> rawDatasets) {
    final entries = <_DatasetEntry>[];
    final ids = <String>{};
    for (var i = 0; i < rawDatasets.length; i++) {
      final raw = rawDatasets[i];
      if (raw is! Map) {
        throw ArgumentError.value(
          raw,
          'dataset',
          'dataset[$i] must be a Map',
        );
      }
      final map =
          raw is Map<String, dynamic> ? raw : Map<String, dynamic>.from(raw);
      final id = map['id'];
      if (id != null && id is! String) {
        throw ArgumentError.value(
          id,
          'dataset[$i].id',
          'dataset id must be a String',
        );
      }
      if (id is String) {
        if (!ids.add(id)) {
          throw ArgumentError.value(
            id,
            'dataset',
            'duplicate dataset id "$id"',
          );
        }
      }
      entries.add(_DatasetEntry(i, map, id as String?));
    }
    return entries;
  }

  Map<String, dynamic>? resolve() {
    final rawSeries = option['series'] as List;
    final outSeries = <Object?>[];
    var changed = false;

    for (var i = 0; i < rawSeries.length; i++) {
      final raw = rawSeries[i];
      if (raw is! Map) {
        outSeries.add(raw);
        continue;
      }
      final series = Map<String, dynamic>.from(raw);

      // ECharts: `series.data` takes priority over dataset; `data: null` counts as not provided.
      if (series['data'] != null) {
        outSeries.add(series);
        continue;
      }

      final entry = _datasetForSeries(series, i);
      if (entry == null) {
        outSeries.add(series);
        continue;
      }

      final layout = _layoutForSeries(series, entry);
      final table = _tableForEntry(entry, layout);
      final mapping = _mappingForSeries(series, table, entry, layout);
      final built = _buildData(series, table, mapping, entry);

      series['data'] = built.data;
      _attachDatasetMeta(series, i, table, mapping);
      final nameDim = mapping.seriesNameDim;
      if (series['name'] == null &&
          nameDim != null &&
          _shouldAutoSeriesName(series)) {
        final name = table.dimensionName(nameDim);
        if (name != null && name.isNotEmpty) series['name'] = name;
      }

      final xAxisIndex = _axisIndexOf(series, 'xAxisIndex');
      final yAxisIndex = _axisIndexOf(series, 'yAxisIndex');
      if (built.xLabels != null) {
        _writeAxisData(
          'x',
          xAxisIndex,
          built.xLabels!,
          pairedIndex: yAxisIndex,
        );
      }
      if (built.yLabels != null) {
        _writeAxisData(
          'y',
          yAxisIndex,
          built.yLabels!,
          pairedIndex: xAxisIndex,
        );
      }
      if (built.ensureAxisTypes) {
        _ensureAxisTypes(series);
      }

      outSeries.add(series);
      changed = true;
    }

    if (!changed) return null;

    final result = Map<String, dynamic>.from(option);
    result['series'] = outSeries;
    if (_axesChanged) {
      final xAxis = _axisOutput('x');
      final yAxis = _axisOutput('y');
      if (xAxis != null) result['xAxis'] = xAxis;
      if (yAxis != null) result['yAxis'] = yAxis;
    }
    return result;
  }

  /// Auto-names only when ECharts would generate a default encode:
  /// - No `encode` (the default encode produces a seriesName dimension);
  /// - Or `encode.seriesName` is explicitly set.
  ///
  /// When `encode` exists but has no `seriesName`, ECharts does not
  /// generate a default encode, and auto-naming would give multiple series
  /// the same dimension name (duplicate legend names).
  bool _shouldAutoSeriesName(Map<String, dynamic> series) {
    final encode = series['encode'];
    if (encode == null) return true;
    if (encode is Map) return encode['seriesName'] != null;
    return true;
  }

  /// When a visualMap hits this series, attaches the original dimension
  /// columns to the materialized series.
  ///
  /// ECharts `series.data` keeps complete rows, so `visualMap.dimension`
  /// can reach any source column; this implementation's pair shape drops the
  /// third column. Only the columns the visualMap actually references are
  /// kept here (including the "last dimension" for the default dimension);
  /// with no visualMap / no hit, nothing is written — charts not
  /// materialized from a dataset are completely unaffected.
  void _attachDatasetMeta(
    Map<String, dynamic> series,
    int seriesIndex,
    _Table table,
    _Mapping mapping,
  ) {
    final columns = _visualMapColumns(seriesIndex, table);
    if (columns.isEmpty) return;
    final columnData = <int, List<Object?>>{};
    for (final dim in columns) {
      columnData[dim] = List<Object?>.unmodifiable(<Object?>[
        for (var row = 0; row < table.rowCount; row++) table.cell(dim, row),
      ]);
    }
    series[DatasetSeriesMeta.optionKey] = DatasetSeriesMeta(
      dimensionNames: List<String?>.unmodifiable(<String?>[
        for (var dim = 0; dim < table.dimensionCount; dim++)
          table.dimensionName(dim),
      ]),
      columns: Map<int, List<Object?>>.unmodifiable(columnData),
      xDim: mapping.xDim,
      yDim: mapping.yDim,
      itemNameDim: mapping.itemNameDim,
      horizontal: mapping.horizontal,
    );
  }

  /// The set of original dimension indexes referenced by a visualMap; empty
  /// when no visualMap hits this series.
  ///
  /// Targeting reuses [VisualMap.targetSeriesIndexes]: the rules for
  /// `seriesIndex` / `seriesId` / `'all'` / default-applies-to-all-series
  /// match the render layer. A missing `dimension` takes the **last
  /// non-calculated dimension** per ECharts
  /// `VisualMapModel#getDataDimensionIndex` (here, the last column).
  Set<int> _visualMapColumns(int seriesIndex, _Table table) {
    final raw = option['visualMap'];
    if (raw == null) return const <int>{};
    final entries = raw is List ? raw : <Object?>[raw];
    final columns = <int>{};
    for (final entry in entries) {
      final map = entry is Map<String, dynamic>
          ? entry
          : (entry is Map ? Map<String, dynamic>.from(entry) : null);
      if (map == null) continue;
      final targets = VisualMap.targetSeriesIndexes(
        map,
        series: option['series'],
      );
      if (targets != null && !targets.contains(seriesIndex)) continue;
      final dimension = map['dimension'];
      if (dimension == null) {
        if (table.dimensionCount > 0) columns.add(table.dimensionCount - 1);
        continue;
      }
      final index = _dimensionIndex(dimension, table);
      if (index != null) columns.add(index);
    }
    return columns;
  }

  /// Preserves the input shape: a single-object axis still returns a Map, an array axis returns a List.
  Object? _axisOutput(String channel) {
    final out = channel == 'x' ? _outXAxes : _outYAxes;
    if (out == null) return null;
    final raw = option[channel == 'x' ? 'xAxis' : 'yAxis'];
    if ((raw == null || raw is Map) && out.length == 1) return out.single;
    return out;
  }

  // ---------------------------------------------------------------------------
  // dataset references / layout
  // ---------------------------------------------------------------------------

  _DatasetEntry? _datasetForSeries(Map<String, dynamic> series, int index) {
    final datasetId = series['datasetId'];
    if (datasetId != null) {
      if (datasetId is! String) {
        throw ArgumentError.value(
          datasetId,
          'series[$index].datasetId',
          'datasetId must be a String',
        );
      }
      final entry = _entryById(datasetId, 'series[$index].datasetId');
      return entry;
    }

    final rawIndex = series['datasetIndex'];
    if (rawIndex == null) {
      return _entries.isEmpty ? null : _entries[0];
    }
    final datasetIndex = _asInt(rawIndex);
    if (datasetIndex == null ||
        datasetIndex < 0 ||
        datasetIndex >= _entries.length) {
      throw ArgumentError.value(
        rawIndex,
        'series[$index].datasetIndex',
        'no dataset at this index (dataset count: ${_entries.length})',
      );
    }
    return _entries[datasetIndex];
  }

  _DatasetEntry _entryById(String id, String field) {
    for (final entry in _entries) {
      if (entry.id == id) return entry;
    }
    throw ArgumentError.value(id, field, 'dataset id "$id" not found');
  }

  _Layout _layoutForSeries(Map<String, dynamic> series, _DatasetEntry entry) {
    final raw = series['seriesLayoutBy'] ?? entry.raw['seriesLayoutBy'];
    if (raw == null) return _Layout.column;
    if (raw == 'column') return _Layout.column;
    if (raw == 'row') return _Layout.row;
    throw ArgumentError.value(
      raw,
      'series.seriesLayoutBy',
      'seriesLayoutBy must be "row" or "column"',
    );
  }

  _Table _tableForEntry(_DatasetEntry entry, _Layout layout) {
    if (entry.raw['fromTransformResult'] != null) {
      throw UnsupportedError(
        'dataset.fromTransformResult is not supported '
        '(dataset #${entry.index}); only the first transform result is used',
      );
    }
    if (entry.hasTransform) {
      if (layout == _Layout.row) {
        throw UnsupportedError(
          'dataset transform is only supported with '
          'seriesLayoutBy: "column" (dataset #${entry.index})',
        );
      }
      return _transformedTable(entry);
    }
    return _rootTable(entry, layout);
  }

  _Table _rootTable(_DatasetEntry entry, _Layout layout) {
    final cached = entry.rootViews[layout];
    if (cached != null) return cached;

    final source = entry.raw['source'];
    if (source == null) {
      throw ArgumentError(
        'dataset #${entry.index} needs either "source" or "transform"',
      );
    }
    if (source is! List) {
      throw ArgumentError.value(
        source,
        'dataset[${entry.index}].source',
        'dataset.source must be a List',
      );
    }

    final rawDimensions = entry.raw['dimensions'];
    final dimensions = _normalizeDimensions(
      rawDimensions,
      'dataset[${entry.index}].dimensions',
    );

    final table = _parseSource(
      source: source,
      layout: layout,
      sourceHeader: entry.raw['sourceHeader'],
      dimensions: dimensions,
      context: 'dataset[${entry.index}]',
    );
    entry.rootViews[layout] = table;
    return table;
  }

  _Table _transformedTable(_DatasetEntry entry) {
    final cached = entry.transformed;
    if (cached != null) return cached;
    if (entry.raw['seriesLayoutBy'] == 'row') {
      throw UnsupportedError(
        'dataset transform is only supported with '
        'seriesLayoutBy: "column" (dataset #${entry.index})',
      );
    }
    if (_resolving.contains(entry.index)) {
      throw ArgumentError(
        'dataset transform cycle detected at dataset #${entry.index}',
      );
    }
    _resolving.add(entry.index);
    try {
      final upstream = _upstreamEntry(entry);
      if (upstream.index != entry.index &&
          upstream.raw['seriesLayoutBy'] == 'row') {
        throw UnsupportedError(
          'dataset transform upstream #${upstream.index} declares '
          'seriesLayoutBy: "row"; transforms only support column layout',
        );
      }
      final upstreamTable = upstream.index == entry.index
          ? _rootTable(entry, _Layout.column)
          : _canonicalTable(upstream);

      if (upstreamTable.layout != _Layout.column) {
        throw UnsupportedError(
          'dataset transform is only supported on column layout '
          '(dataset #${upstream.index})',
        );
      }

      var table = upstreamTable;
      for (final transform in _normalizeTransforms(
        entry.raw['transform'],
        'dataset[${entry.index}].transform',
      )) {
        table = _applyTransform(table, transform, 'dataset[${entry.index}]');
      }
      entry.transformed = table;
      return table;
    } finally {
      _resolving.remove(entry.index);
    }
  }

  /// The input table of a transform: `fromDatasetIndex: 0` by default
  /// (matching ECharts `queryDatasetUpstreamDatasetModels` SINGLE_REFERRING).
  ///
  /// When one dataset declares both `source` and `transform`, ECharts still
  /// defaults `fromDatasetIndex` to 0 (a self-reference); here it is handled
  /// as "transform its own source first" to avoid a meaningless cycle — a
  /// deliberate small deviation.
  _DatasetEntry _upstreamEntry(_DatasetEntry entry) {
    final fromId = entry.raw['fromDatasetId'];
    if (fromId != null) {
      if (fromId is! String) {
        throw ArgumentError.value(
          fromId,
          'dataset[${entry.index}].fromDatasetId',
          'fromDatasetId must be a String',
        );
      }
      return _entryById(fromId, 'dataset[${entry.index}].fromDatasetId');
    }
    final fromIndex = entry.raw['fromDatasetIndex'];
    if (fromIndex != null) {
      final index = _asInt(fromIndex);
      if (index == null || index < 0 || index >= _entries.length) {
        throw ArgumentError.value(
          fromIndex,
          'dataset[${entry.index}].fromDatasetIndex',
          'no dataset at this index (dataset count: ${_entries.length})',
        );
      }
      return _entries[index];
    }
    if (entry.hasSource) return entry;
    return _entries[0];
  }

  _Table _canonicalTable(_DatasetEntry entry) {
    if (entry.hasTransform) return _transformedTable(entry);
    return _rootTable(entry, _Layout.column);
  }

  // ---------------------------------------------------------------------------
  // source parsing
  // ---------------------------------------------------------------------------

  _Table _parseSource({
    required List<Object?> source,
    required _Layout layout,
    required Object? sourceHeader,
    required List<_DimensionDef>? dimensions,
    required String context,
  }) {
    final format = _detectFormat(source, context);
    if (format == _SourceFormat.objectRows) {
      return _parseObjectRows(source, dimensions, context);
    }
    return _parseArrayRows(
      source: source,
      layout: layout,
      sourceHeader: sourceHeader,
      dimensions: dimensions,
      context: context,
    );
  }

  _SourceFormat _detectFormat(List<Object?> source, String context) {
    for (final item in source) {
      if (item == null) continue;
      if (item is List) return _SourceFormat.arrayRows;
      if (item is Map) return _SourceFormat.objectRows;
      throw ArgumentError.value(
        item,
        '$context.source',
        'dataset.source items must be arrays or objects',
      );
    }
    return _SourceFormat.arrayRows;
  }

  _Table _parseArrayRows({
    required List<Object?> source,
    required _Layout layout,
    required Object? sourceHeader,
    required List<_DimensionDef>? dimensions,
    required String context,
  }) {
    for (var i = 0; i < source.length; i++) {
      final item = source[i];
      if (item != null && item is! List) {
        throw ArgumentError.value(
          item,
          '$context.source[$i]',
          'array rows must not mix objects and arrays',
        );
      }
    }

    final startIndex = _resolveStartIndex(
      source,
      layout,
      sourceHeader,
      context,
    );
    final headerNames = startIndex == 1 && dimensions == null
        ? _headerNames(source, layout)
        : null;

    final dims = dimensions ??
        <_DimensionDef>[
          for (final name in headerNames ?? const <String>[])
            _DimensionDef(name: name),
        ];

    var dimCount = dimensions?.length ?? headerNames?.length ?? 0;
    if (dimensions == null && headerNames == null) {
      if (layout == _Layout.row) {
        dimCount = source.length;
      } else if (source.isNotEmpty && source[0] is List) {
        dimCount = (source[0] as List).length;
      }
    }

    final resolvedDims = <_DimensionDef>[
      for (var i = 0; i < dimCount; i++)
        i < dims.length ? dims[i] : const _DimensionDef(),
    ];

    final List<Object?> rows;
    final int rowCount;
    if (layout == _Layout.row) {
      rows = List<Object?>.unmodifiable(source);
      final first = source.isNotEmpty && source[0] is List
          ? (source[0] as List).length
          : 0;
      rowCount = math.max(0, first - startIndex);
    } else {
      final skip = math.min(startIndex, source.length);
      rows = List<Object?>.unmodifiable(source.sublist(skip));
      rowCount = rows.length;
    }

    return _Table(
      format: _SourceFormat.arrayRows,
      layout: layout,
      dimensions: List<_DimensionDef>.unmodifiable(resolvedDims),
      rows: rows,
      rowCount: rowCount,
      valueStart: layout == _Layout.row ? startIndex : 0,
    );
  }

  _Table _parseObjectRows(
    List<Object?> source,
    List<_DimensionDef>? dimensions,
    String context,
  ) {
    final rows = <Object?>[];
    for (var i = 0; i < source.length; i++) {
      final item = source[i];
      if (item == null) {
        rows.add(const <String, Object?>{});
        continue;
      }
      if (item is! Map) {
        throw ArgumentError.value(
          item,
          '$context.source[$i]',
          'object rows must not mix arrays and objects',
        );
      }
      rows.add(<String, Object?>{
        for (final entry in item.entries) entry.key.toString(): entry.value,
      });
    }

    final dims = dimensions ?? _objectRowDimensions(rows);
    return _Table(
      format: _SourceFormat.objectRows,
      layout: _Layout.column,
      dimensions: List<_DimensionDef>.unmodifiable(dims),
      rows: List<Object?>.unmodifiable(rows),
      rowCount: rows.length,
    );
  }

  List<_DimensionDef> _objectRowDimensions(List<Object?> rows) {
    final names = <String>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Map) continue;
      for (final key in row.keys) {
        final name = key.toString();
        if (seen.add(name)) names.add(name);
      }
    }
    return <_DimensionDef>[
      for (final name in names) _DimensionDef(name: name),
    ];
  }

  int _resolveStartIndex(
    List<Object?> source,
    _Layout layout,
    Object? sourceHeader,
    String context,
  ) {
    if (sourceHeader == null || sourceHeader == 'auto') {
      return _autoHeader(source, layout) ? 1 : 0;
    }
    if (sourceHeader is bool) return sourceHeader ? 1 : 0;
    if (sourceHeader is num) {
      final value = sourceHeader.toInt();
      return value < 0 ? 0 : value;
    }
    throw ArgumentError.value(
      sourceHeader,
      '$context.sourceHeader',
      'sourceHeader must be bool, "auto" or an integer',
    );
  }

  /// ECharts `Source.ts` auto-detection: looks at the first 10 values of the
  /// first "line"; any non-string value means it is not a header, and a
  /// header is only detected when at least one string is seen.
  bool _autoHeader(List<Object?> source, _Layout layout) {
    var sawString = false;
    bool probe(Object? value) {
      if (value == null || value == '-') return true;
      if (value is! String) return false;
      sawString = true;
      return true;
    }

    if (layout == _Layout.row) {
      final count = math.min(source.length, 10);
      for (var i = 0; i < count; i++) {
        final row = source[i];
        if (row is! List || row.isEmpty) continue;
        if (!probe(row[0])) return false;
      }
    } else {
      if (source.isEmpty || source[0] is! List) return false;
      final row = source[0] as List;
      final count = math.min(row.length, 10);
      for (var i = 0; i < count; i++) {
        if (!probe(row[i])) return false;
      }
    }
    return sawString;
  }

  List<String> _headerNames(List<Object?> source, _Layout layout) {
    if (layout == _Layout.row) {
      return <String>[
        for (final row in source)
          row is List && row.isNotEmpty && row[0] != null
              ? row[0].toString()
              : '',
      ];
    }
    if (source.isEmpty || source[0] is! List) return const <String>[];
    return <String>[
      for (final value in source[0] as List)
        value == null ? '' : value.toString(),
    ];
  }

  List<_DimensionDef>? _normalizeDimensions(Object? raw, String field) {
    if (raw == null) return null;
    if (raw is! List) {
      throw ArgumentError.value(raw, field, 'dimensions must be a List');
    }
    return <_DimensionDef>[
      for (var i = 0; i < raw.length; i++)
        _normalizeDimension(raw[i], '$field[$i]'),
    ];
  }

  _DimensionDef _normalizeDimension(Object? raw, String field) {
    if (raw is String) return _DimensionDef(name: raw);
    if (raw is num) return _DimensionDef(name: raw.toString());
    if (raw is Map) {
      final name = raw['name'];
      final type = raw['type'];
      if (name != null && name is! String && name is! num) {
        throw ArgumentError.value(
          name,
          '$field.name',
          'dimension name must be a String',
        );
      }
      if (type != null && type is! String) {
        throw ArgumentError.value(
          type,
          '$field.type',
          'dimension type must be a String',
        );
      }
      return _DimensionDef(
        name: name?.toString(),
        type: type as String?,
      );
    }
    throw ArgumentError.value(
      raw,
      field,
      'dimension must be a String, number or {name, type} map',
    );
  }

  // ---------------------------------------------------------------------------
  // series mapping
  // ---------------------------------------------------------------------------

  _Mapping _mappingForSeries(
    Map<String, dynamic> series,
    _Table table,
    _DatasetEntry entry,
    _Layout layout,
  ) {
    final type = series['type'];
    final encode = series['encode'];
    final hasEncode = encode is Map && encode.isNotEmpty;
    final isCartesian =
        type != 'pie' && type != 'radar' && type != 'gauge' && type != 'funnel';

    if (!isCartesian) {
      return _nameBasedMapping(type as String, table, encode);
    }

    final xAxisIndex = _axisIndexOf(series, 'xAxisIndex');
    final yAxisIndex = _axisIndexOf(series, 'yAxisIndex');
    final xCategory =
        _axisType('x', xAxisIndex, pairedIndex: yAxisIndex) == 'category';
    final yCategory =
        _axisType('y', yAxisIndex, pairedIndex: xAxisIndex) == 'category';

    if (type == 'candlestick') {
      if (!xCategory) {
        throw UnsupportedError(
          'dataset candlestick requires a category xAxis '
          '(series "${series['name'] ?? ''}"); value/time x axes are not '
          'supported by the candlestick renderer',
        );
      }
      final int xDim;
      final List<int> yDims;
      if (hasEncode) {
        final explicitX = _resolveEncodeDim(encode, 'x', table);
        final explicitY = _resolveEncodeDims(encode, 'y', table);
        final used = <int>{if (explicitX != null) explicitX};
        if (explicitY != null) used.addAll(explicitY);
        xDim = explicitX ?? _requireUnusedDim(table, used, 'x');
        used.add(xDim);
        if (explicitY != null) {
          if (explicitY.length != 4 || explicitY.toSet().length != 4) {
            throw ArgumentError.value(
              encode,
              'encode.y',
              'candlestick needs exactly four distinct value dimensions '
                  '(open, close, lowest, highest)',
            );
          }
          yDims = explicitY;
        } else {
          yDims = _takeUnusedDims(table, used, 4);
        }
      } else {
        xDim = 0;
        yDims = _allocateCandlestickDims(table, entry, layout);
      }
      return _Mapping(
        valueDims: yDims,
        xDim: xDim,
        itemNameDim: _resolveEncodeDim(encode, 'itemName', table) ?? xDim,
        seriesNameDim: _resolveEncodeDim(encode, 'seriesName', table) ??
            (yDims.isEmpty ? null : yDims.first),
      );
    }

    if (type == 'heatmap') {
      final int xDim;
      final int yDim;
      final int valueDim;
      if (hasEncode) {
        final explicitX = _resolveEncodeDim(encode, 'x', table);
        final explicitY = _resolveEncodeDim(encode, 'y', table);
        final explicitValue = _resolveEncodeDim(encode, 'value', table);
        final used = <int>{
          if (explicitX != null) explicitX,
          if (explicitY != null) explicitY,
          if (explicitValue != null) explicitValue,
        };
        xDim = explicitX ?? _requireUnusedDim(table, used, 'x');
        used.add(xDim);
        yDim = explicitY ?? _requireUnusedDim(table, used, 'y');
        used.add(yDim);
        valueDim = explicitValue ?? _requireUnusedDim(table, used, 'value');
      } else {
        xDim = 0;
        yDim = 1;
        valueDim = 2;
      }
      return _Mapping(
        valueDims: <int>[valueDim],
        xDim: xDim,
        yDim: yDim,
        itemNameDim: _resolveEncodeDim(encode, 'itemName', table) ??
            (xCategory ? xDim : (yCategory ? yDim : null)),
        seriesNameDim:
            _resolveEncodeDim(encode, 'seriesName', table) ?? valueDim,
      );
    }

    if (xCategory && yCategory) {
      throw UnsupportedError(
        'dataset mapping for series type "$type" with two category axes is '
        'not supported',
      );
    }

    if (hasEncode) {
      final explicitX = _resolveEncodeDim(encode, 'x', table);
      final explicitY = _resolveEncodeDim(encode, 'y', table);
      final used = <int>{
        if (explicitX != null) explicitX,
        if (explicitY != null) explicitY,
      };
      final xDim = explicitX ?? _requireUnusedDim(table, used, 'x');
      used.add(xDim);
      final yDim = explicitY ?? _requireUnusedDim(table, used, 'y');
      final itemName = _resolveEncodeDim(encode, 'itemName', table) ??
          (xCategory ? xDim : (yCategory ? yDim : null));
      return _Mapping(
        valueDims: <int>[yDim],
        xDim: xDim,
        yDim: yDim,
        horizontal: yCategory,
        itemNameDim: itemName,
        seriesNameDim: _resolveEncodeDim(encode, 'seriesName', table) ??
            (yCategory ? xDim : yDim),
      );
    }

    final cursor = _cursorFor(entry, layout);
    final int xDim;
    final int yDim;
    if (!xCategory && !yCategory) {
      xDim = cursor.valueWayDim++;
      yDim = cursor.valueWayDim++;
    } else if (xCategory) {
      xDim = 0;
      yDim = cursor.categoryWayDim++;
    } else {
      yDim = 0;
      xDim = cursor.categoryWayDim++;
    }
    return _Mapping(
      valueDims: <int>[yDim],
      xDim: xDim,
      yDim: yDim,
      horizontal: yCategory,
      itemNameDim: xCategory ? xDim : yDim,
      seriesNameDim: yCategory ? xDim : yDim,
    );
  }

  List<int> _allocateCandlestickDims(
    _Table table,
    _DatasetEntry entry,
    _Layout layout,
  ) {
    final cursor = _cursorFor(entry, layout);
    final start = cursor.categoryWayDim;
    if (start + 3 >= table.dimensionCount) {
      throw ArgumentError(
        'candlestick dataset needs one category x dimension plus four value '
        'dimensions (open/close/lowest/highest); dataset has '
        '${table.dimensionCount} dimension(s)',
      );
    }
    cursor.categoryWayDim += 4;
    return <int>[start, start + 1, start + 2, start + 3];
  }

  int? _firstUnusedDim(_Table table, Set<int> used) {
    for (var i = 0; i < table.dimensionCount; i++) {
      if (!used.contains(i)) return i;
    }
    return null;
  }

  /// Missing channels of a partial encode must get their own dimension.
  ///
  /// Throws directly when no unused dimension is left: reusing x / y would
  /// produce silently wrong data such as `[20, 20]`, which is harder to
  /// debug than an explicit failure.
  int _requireUnusedDim(_Table table, Set<int> used, String channel) {
    final dim = _firstUnusedDim(table, used);
    if (dim == null) {
      throw ArgumentError(
        'dataset encode is missing "$channel", but no unused dimension is '
        'available (dataset has ${table.dimensionCount} dimension(s)); '
        'mapping it would reuse an existing dimension',
      );
    }
    return dim;
  }

  List<int> _takeUnusedDims(_Table table, Set<int> used, int count) {
    final dims = <int>[];
    for (var i = 0; i < table.dimensionCount && dims.length < count; i++) {
      if (used.contains(i)) continue;
      used.add(i);
      dims.add(i);
    }
    if (dims.length != count) {
      throw ArgumentError(
        'candlestick dataset needs four value dimensions '
        '(open/close/lowest/highest); only ${dims.length} unused '
        'dimension(s) available',
      );
    }
    return dims;
  }

  _DimensionCursor _cursorFor(_DatasetEntry entry, _Layout layout) {
    final key = '${entry.index}:${layout.name}';
    return _cursors.putIfAbsent(key, () => _DimensionCursor());
  }

  _Mapping _nameBasedMapping(
    String type,
    _Table table,
    Object? encode,
  ) {
    final guessed = _guessNameBasedEncode(table);
    final explicitValue = _resolveEncodeDims(encode, 'value', table);
    final explicitName = _resolveEncodeDim(encode, 'itemName', table);
    final explicitSeriesName = _resolveEncodeDim(encode, 'seriesName', table);

    final itemNameDim = explicitName ?? guessed?.nameDim;
    List<int> valueDims;
    if (explicitValue != null) {
      valueDims = explicitValue;
    } else if (type == 'radar') {
      valueDims = _nameBasedNumericDims(table, itemNameDim);
    } else {
      valueDims = guessed == null ? const <int>[] : <int>[guessed.valueDim];
    }
    if (type != 'radar' && valueDims.length > 1) {
      valueDims = <int>[valueDims.first];
    }
    return _Mapping(
      valueDims: valueDims,
      itemNameDim: itemNameDim,
      seriesNameDim: explicitSeriesName ?? itemNameDim,
    );
  }

  /// Ported from ECharts `makeSeriesEncodeForNameBased` `idxRes0` / `idxRes1`:
  ///
  /// - `idxRes0`: the first `Not` (purely numeric) dimension is the value;
  ///   itemName prefers a non-numeric dimension;
  /// - When there are only numeric strings (`Might`, e.g. `'10'` / `'20'`),
  ///   `idxRes1` uses the first `Might` dimension that is not a
  ///   `potentialName` as the value, and prefers another non-numeric
  ///   dimension as the itemName.
  ///
  /// Only scans the first 5 dimensions, matching the ECharts heuristic.
  ({int valueDim, int? nameDim})? _guessNameBasedEncode(_Table table) {
    final limit = math.min(5, table.dimensionCount);
    if (limit == 0) return null;

    final guesses = <_Ordinal>[
      for (var i = 0; i < limit; i++) _guessOrdinal(table, i),
    ];
    int? potentialName;
    if (table.format == _SourceFormat.objectRows) {
      for (var i = 0; i < limit; i++) {
        if (table.dimensionName(i) == 'name') {
          potentialName = i;
          break;
        }
      }
    }

    int? value0;
    int? name0;
    for (var i = 0; i < limit; i++) {
      final isPureNumber = guesses[i] == _Ordinal.not;
      if (isPureNumber && value0 == null && i != potentialName) {
        value0 = i;
      }
      if (name0 == null ||
          name0 == value0 ||
          (!isPureNumber && guesses[name0] == _Ordinal.not)) {
        name0 = i;
      }
      if (value0 != null && guesses[name0] != _Ordinal.not) {
        return (valueDim: value0, nameDim: potentialName ?? name0);
      }
    }

    int? value1;
    int? name1;
    for (var i = 0; i < limit; i++) {
      final guess = guesses[i];
      if (guess == _Ordinal.not) continue;
      if (guess == _Ordinal.might && value1 == null && i != potentialName) {
        value1 = i;
      }
      if (name1 == null || name1 == value1) {
        name1 = i;
      }
    }
    if (value1 != null && name1 != null) {
      return (valueDim: value1, nameDim: potentialName ?? name1);
    }
    return null;
  }

  /// Radar's default value channels: all purely numeric dimensions; falls
  /// back to `Might` (numeric-string) dimensions when there is no `Not`,
  /// so `['10','20']` does not end up entirely empty.
  List<int> _nameBasedNumericDims(_Table table, int? exclude) {
    final limit = math.min(5, table.dimensionCount);
    final not = <int>[];
    final might = <int>[];
    for (var i = 0; i < limit; i++) {
      if (i == exclude) continue;
      switch (_guessOrdinal(table, i)) {
        case _Ordinal.not:
          not.add(i);
        case _Ordinal.might:
          might.add(i);
        case _Ordinal.must:
          break;
      }
    }
    return not.isNotEmpty ? not : might;
  }

  _Ordinal _guessOrdinal(_Table table, int dim) {
    final type = table.dimensions[dim].type;
    if (type != null) {
      return type == 'ordinal' ? _Ordinal.must : _Ordinal.not;
    }
    final limit = math.min(5, table.rowCount);
    for (var row = 0; row < limit; row++) {
      final value = table.cell(dim, row);
      if (value == null || value == '-') continue;
      if (value is num) return _Ordinal.not;
      if (value is String) {
        return _isNumericString(value) ? _Ordinal.might : _Ordinal.must;
      }
      return _Ordinal.not;
    }
    return _Ordinal.not;
  }

  int? _resolveEncodeDim(Object? encode, String key, _Table table) {
    if (encode is! Map) return null;
    final raw = encode[key];
    if (raw == null) return null;
    final token = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
    if (token == null) return null;
    final index = _dimensionIndex(token, table);
    if (index == null) {
      throw ArgumentError.value(
        token,
        'encode.$key',
        'unknown dataset dimension; available: '
            '${_dimensionNames(table)}',
      );
    }
    return index;
  }

  List<int>? _resolveEncodeDims(Object? encode, String key, _Table table) {
    if (encode is! Map) return null;
    final raw = encode[key];
    if (raw == null) return null;
    final tokens = raw is List ? raw : <Object?>[raw];
    if (tokens.isEmpty) return null;
    return <int>[
      for (final token in tokens)
        _dimensionIndex(token, table) ??
            (throw ArgumentError.value(
              token,
              'encode.$key',
              'unknown dataset dimension; available: '
                  '${_dimensionNames(table)}',
            )),
    ];
  }

  int? _dimensionIndex(Object? token, _Table table) {
    if (token == null) return null;
    if (token is num) {
      final index = token.toInt();
      return index >= 0 && index < table.dimensionCount ? index : null;
    }
    if (token is String) {
      for (var i = 0; i < table.dimensionCount; i++) {
        if (table.dimensionName(i) == token) return i;
      }
      final index = int.tryParse(token.trim());
      if (index != null && index >= 0 && index < table.dimensionCount) {
        return index;
      }
    }
    return null;
  }

  String _dimensionNames(_Table table) {
    final names = <String>[];
    for (var i = 0; i < table.dimensionCount; i++) {
      names.add(table.dimensionName(i) ?? '#$i');
    }
    return names.join(', ');
  }

  // ---------------------------------------------------------------------------
  // data materialization
  // ---------------------------------------------------------------------------

  _BuiltData _buildData(
    Map<String, dynamic> series,
    _Table table,
    _Mapping mapping,
    _DatasetEntry entry,
  ) {
    final type = series['type'];
    final xAxisIndex = _axisIndexOf(series, 'xAxisIndex');
    final yAxisIndex = _axisIndexOf(series, 'yAxisIndex');
    final xCategory =
        _axisType('x', xAxisIndex, pairedIndex: yAxisIndex) == 'category';
    final yCategory =
        _axisType('y', yAxisIndex, pairedIndex: xAxisIndex) == 'category';

    if (type == 'pie' ||
        type == 'radar' ||
        type == 'gauge' ||
        type == 'funnel') {
      return _BuiltData(data: _buildNameBased(table, mapping, type as String));
    }
    if (type == 'candlestick') {
      return _BuiltData(
        data: _buildCandlestick(table, mapping),
        xLabels: _labels(table, mapping.xDim ?? mapping.itemNameDim ?? 0),
        ensureAxisTypes: true,
      );
    }
    if (type == 'heatmap') {
      return _BuiltData(
        data: _buildHeatmap(table, mapping),
        xLabels: xCategory ? _labels(table, mapping.xDim ?? 0) : null,
        yLabels: yCategory ? _labels(table, mapping.yDim ?? 1) : null,
        ensureAxisTypes: true,
      );
    }
    if (xCategory) {
      return _BuiltData(
        data: _buildCartesian(table, mapping),
        xLabels: _labels(table, mapping.xDim ?? mapping.itemNameDim ?? 0),
        ensureAxisTypes: true,
      );
    }
    if (yCategory) {
      return _BuiltData(
        data: _buildCartesian(table, mapping),
        yLabels: _labels(table, mapping.yDim ?? mapping.itemNameDim ?? 0),
        ensureAxisTypes: true,
      );
    }
    return _BuiltData(
      data: _buildCartesian(table, mapping),
      ensureAxisTypes: true,
    );
  }

  /// Non-cartesian series (pie / radar / gauge / funnel): `{name, value}`
  /// shape; radar's value is a dimension list.
  List<Object?> _buildNameBased(
    _Table table,
    _Mapping mapping,
    String type,
  ) {
    final rows = <Object?>[];
    for (var row = 0; row < table.rowCount; row++) {
      final name = _nameValue(table, mapping.itemNameDim, row);
      final values = <Object?>[
        for (final dim in mapping.valueDims) table.cell(dim, row),
      ];
      if (type == 'radar') {
        rows.add(<String, Object?>{
          if (name != null) 'name': name,
          'value': List<Object?>.unmodifiable(values),
        });
      } else {
        final value = values.isEmpty ? null : values.first;
        if (name == null) {
          rows.add(value);
        } else {
          rows.add(<String, Object?>{'name': name, 'value': value});
        }
      }
    }
    return List<Object?>.unmodifiable(rows);
  }

  /// Ordinary cartesian series: the order inside a data item is fixed as
  /// "category first, value second".
  ///
  /// - x category: `[x category, y value]`;
  /// - y category (horizontal bars): `[y category, x value]`, so
  ///   `SeriesModel.valueIndex == 1` always gets the value;
  /// - Two numeric axes: `[x, y]`.
  List<Object?> _buildCartesian(_Table table, _Mapping mapping) {
    final xDim = mapping.xDim ?? 0;
    final yDim = mapping.yDim ??
        (mapping.valueDims.isEmpty ? 1 : mapping.valueDims.first);
    final categoryDim = mapping.itemNameDim;
    final rows = <Object?>[];
    for (var row = 0; row < table.rowCount; row++) {
      final name = _nameValue(table, categoryDim, row);
      final Object payload;
      if (mapping.horizontal) {
        payload = <Object?>[
          table.cell(yDim, row),
          table.cell(xDim, row),
        ];
      } else {
        payload = <Object?>[
          table.cell(xDim, row),
          table.cell(yDim, row),
        ];
      }
      rows.add(_withName(name, payload));
    }
    return List<Object?>.unmodifiable(rows);
  }

  List<Object?> _buildCandlestick(_Table table, _Mapping mapping) {
    final dims = mapping.valueDims;
    final rows = <Object?>[];
    for (var row = 0; row < table.rowCount; row++) {
      final values = <Object?>[
        for (final dim in dims) table.cell(dim, row),
      ];
      rows.add(_withName(_nameValue(table, mapping.itemNameDim, row), values));
    }
    return List<Object?>.unmodifiable(rows);
  }

  List<Object?> _buildHeatmap(_Table table, _Mapping mapping) {
    final valueDim = mapping.valueDims.isEmpty ? 2 : mapping.valueDims.first;
    final xDim = mapping.xDim ?? 0;
    final yDim = mapping.yDim ?? 1;
    final rows = <Object?>[];
    for (var row = 0; row < table.rowCount; row++) {
      final values = <Object?>[
        table.cell(xDim, row),
        table.cell(yDim, row),
        table.cell(valueDim, row),
      ];
      rows.add(_withName(_nameValue(table, mapping.itemNameDim, row), values));
    }
    return List<Object?>.unmodifiable(rows);
  }

  List<Object?> _labels(_Table table, int dim) {
    return List<Object?>.unmodifiable(<Object?>[
      for (var row = 0; row < table.rowCount; row++) table.cell(dim, row),
    ]);
  }

  Object? _nameValue(_Table table, int? dim, int row) {
    if (dim == null) return null;
    final value = table.cell(dim, row);
    if (value == null || value == '-') return null;
    if (value is String || value is num) return value;
    return null;
  }

  Object? _withName(Object? name, Object payload) {
    if (name == null) return payload;
    final label = name is String ? name : name.toString();
    return <String, Object?>{'name': label, 'value': payload};
  }

  // ---------------------------------------------------------------------------
  // axes
  // ---------------------------------------------------------------------------

  int _axisIndexOf(Map<String, dynamic> series, String key) {
    final raw = series[key];
    if (raw == null) return 0;
    final index = _asInt(raw);
    return index ?? 0;
  }

  _AxisState _axisState(
    String channel,
    int index, {
    required int pairedIndex,
  }) {
    final key = '$channel:$index:$pairedIndex';
    final cached = _axisStates[key];
    if (cached != null) return cached;

    final rawAxes = channel == 'x' ? _rawXAxes : _rawYAxes;
    final exists = channel == 'x'
        ? _axisExists(option['xAxis'], rawAxes, index)
        : _axisExists(option['yAxis'], rawAxes, index);
    final map = exists && index < rawAxes.length && rawAxes[index] is Map
        ? Map<String, dynamic>.from(rawAxes[index] as Map)
        : null;
    final type = _resolveAxisType(channel, index, map, pairedIndex);
    final state = _AxisState(
      channel: channel,
      index: index,
      exists: exists,
      map: map,
      type: type,
    );
    _axisStates[key] = state;
    return state;
  }

  static List<Object?> _axisList(Object? raw) {
    if (raw == null) return const <Object?>[];
    if (raw is List) return List<Object?>.from(raw);
    return <Object?>[raw];
  }

  static bool _axisExists(Object? raw, List<Object?> axes, int index) {
    if (index < 0) return false;
    if (raw == null) return index == 0;
    if (raw is List) return index < axes.length;
    return index == 0;
  }

  String _resolveAxisType(
    String channel,
    int index,
    Map<String, dynamic>? map,
    int pairedIndex,
  ) {
    final explicit = map?['type'];
    if (explicit is String) return explicit;
    if (map?['data'] is List) return 'category';

    // ECharts defaults axis types to value (category only when there is
    // data). This project's ChartModel defaults a typeless x axis to
    // category; in a dataset scenario, when the **paired** y / x axis is
    // already clearly a category (typically: horizontal-bar yAxis category +
    // xAxis value), this axis must be explicitly set to value, or it would
    // be parsed as two category axes and fail to draw.
    final otherChannel = channel == 'x' ? 'y' : 'x';
    final otherMap = _rawAxisMap(otherChannel, pairedIndex);
    final otherType = otherMap?['type'];
    if (otherType == 'category' ||
        (otherType == null && otherMap?['data'] is List)) {
      return 'value';
    }

    if (channel == 'x') return _hasScatterSeries ? 'value' : 'category';
    return 'value';
  }

  Map<String, dynamic>? _rawAxisMap(String channel, int index) {
    final axes = channel == 'x' ? _rawXAxes : _rawYAxes;
    if (index < 0 || index >= axes.length) return null;
    final item = axes[index];
    return item is Map ? item as Map<String, dynamic> : null;
  }

  String _axisType(String channel, int index, {required int pairedIndex}) =>
      _axisState(channel, index, pairedIndex: pairedIndex).type;

  void _ensureAxisTypes(Map<String, dynamic> series) {
    final xIndex = _axisIndexOf(series, 'xAxisIndex');
    final yIndex = _axisIndexOf(series, 'yAxisIndex');
    _ensureAxisType('x', xIndex, pairedIndex: yIndex);
    _ensureAxisType('y', yIndex, pairedIndex: xIndex);
  }

  void _ensureAxisType(
    String channel,
    int index, {
    required int pairedIndex,
  }) {
    final state = _axisState(channel, index, pairedIndex: pairedIndex);
    if (!state.exists) return;
    final fallback = _chartModelFallbackType(channel);
    if (state.type == fallback) return;
    final map = _writableAxisMap(state);
    if (map == null) return;
    map['type'] = state.type;
    _axesChanged = true;
  }

  String _chartModelFallbackType(String channel) {
    if (channel == 'x') return _hasScatterSeries ? 'value' : 'category';
    return 'value';
  }

  Map<String, dynamic>? _writableAxisMap(_AxisState state) {
    final channel = state.channel;
    final out = _ensureAxisOut(channel);
    if (out == null) return null;
    if (state.index < 0) return null;
    while (out.length <= state.index) {
      out.add(null);
    }
    final current = out[state.index];
    final map = current is Map
        ? Map<String, dynamic>.from(current)
        : state.map == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(state.map!);
    out[state.index] = map;
    return map;
  }

  List<Object?>? _ensureAxisOut(String channel) {
    if (channel == 'x') {
      _outXAxes ??= List<Object?>.from(_rawXAxes);
      return _outXAxes;
    }
    _outYAxes ??= List<Object?>.from(_rawYAxes);
    return _outYAxes;
  }

  void _writeAxisData(
    String channel,
    int index,
    List<Object?> labels, {
    required int pairedIndex,
  }) {
    final state = _axisState(channel, index, pairedIndex: pairedIndex);
    if (!state.exists) return;
    if (labels.isEmpty) return;

    final key = '$channel:$index';
    final known = _axisDomains[key];
    if (known != null) {
      if (!_sameLabels(known, labels)) {
        throw UnsupportedError(
          'dataset category domain mismatch on $channel axis #$index: '
          'materialized domain ${_labelPreview(known)} differs from '
          '${_labelPreview(labels)}; merging datasets on one category axis '
          'is not supported',
        );
      }
      return;
    }

    // Explicit axis.data takes priority; but the category order in data must
    // match the dimensions materialized from the dataset, or the second
    // series would draw under the wrong category labels.
    final explicit = state.map?['data'];
    if (explicit is List) {
      if (!_sameLabels(explicit, labels)) {
        throw UnsupportedError(
          'dataset category domain mismatch on $channel axis #$index: '
          'explicit axis.data ${_labelPreview(explicit)} differs from '
          'dataset dimension ${_labelPreview(labels)}; reorder the dataset '
          'or axis.data, or omit axis.data',
        );
      }
      _axisDomains[key] = List<Object?>.unmodifiable(explicit);
      return;
    }

    _axisDomains[key] = List<Object?>.unmodifiable(labels);
    final map = _writableAxisMap(state);
    if (map == null) return;
    map['data'] = List<Object?>.unmodifiable(labels);
    if (state.type == 'category') {
      map['type'] = 'category';
    } else if (state.type == 'value') {
      map['type'] = 'value';
    }
    _axesChanged = true;
  }

  static bool _sameLabels(List<Object?> left, List<Object?> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      final a = left[i];
      final b = right[i];
      if (a == b) continue;
      if (a != null && b != null && a.toString() == b.toString()) continue;
      return false;
    }
    return true;
  }

  static String _labelPreview(List<Object?> labels) {
    final shown = labels.take(5).map((value) => '$value').join(', ');
    return labels.length > 5 ? '[$shown, ...]' : '[$shown]';
  }

  // ---------------------------------------------------------------------------
  // transform
  // ---------------------------------------------------------------------------

  List<Map<String, dynamic>> _normalizeTransforms(
    Object? raw,
    String field,
  ) {
    if (raw == null) return const <Map<String, dynamic>>[];
    if (raw is List && raw.isEmpty) {
      throw ArgumentError.value(
        raw,
        field,
        'transform must not be an empty List',
      );
    }
    final list = raw is List ? raw : <Object?>[raw];
    final transforms = <Map<String, dynamic>>[];
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! Map) {
        throw ArgumentError.value(
          item,
          '$field[$i]',
          'transform must be a Map',
        );
      }
      final map =
          item is Map<String, dynamic> ? item : Map<String, dynamic>.from(item);
      final type = map['type'];
      if (type is! String || type.isEmpty) {
        throw ArgumentError.value(
          type,
          '$field[$i].type',
          'transform.type must be a non-empty String',
        );
      }
      transforms.add(map);
    }
    return transforms;
  }

  _Table _applyTransform(
    _Table table,
    Map<String, dynamic> transform,
    String context,
  ) {
    final rawType = transform['type'] as String;
    final type = rawType.startsWith('echarts:')
        ? rawType.substring('echarts:'.length)
        : rawType;
    final config = transform['config'];

    switch (type) {
      case 'filter':
        return _applyFilter(table, config, '$context.transform(filter)');
      case 'sort':
        return _applySort(table, config, '$context.transform(sort)');
    }
    throw UnsupportedError(
      'dataset transform "$rawType" is not supported; '
      'only "filter" and "sort" are implemented',
    );
  }

  _Table _applyFilter(_Table table, Object? config, String context) {
    final predicate = _parseFilterExpression(config, table, context);
    final rows = <Object?>[
      for (var row = 0; row < table.rowCount; row++)
        if (predicate(row)) _rawRow(table, row),
    ];
    return table.withRows(rows);
  }

  _Table _applySort(_Table table, Object? config, String context) {
    if (config == null) {
      throw ArgumentError('$context: config is required');
    }
    final rawExpressions = config is List ? config : <Object?>[config];
    if (rawExpressions.isEmpty) {
      throw ArgumentError('$context: config must not be empty');
    }

    final expressions = <_SortExpression>[];
    for (var i = 0; i < rawExpressions.length; i++) {
      final raw = rawExpressions[i];
      if (raw is! Map) {
        throw ArgumentError.value(
          raw,
          '$context.config[$i]',
          'sort expression must be a Map',
        );
      }
      final dimension = raw['dimension'];
      if (dimension == null) {
        throw ArgumentError('$context: sort expression needs "dimension"');
      }
      final dim = _dimensionIndex(dimension, table);
      if (dim == null) {
        throw ArgumentError.value(
          dimension,
          '$context.config[$i].dimension',
          'unknown dataset dimension; available: ${_dimensionNames(table)}',
        );
      }
      final order = raw['order'];
      if (order != 'asc' && order != 'desc') {
        throw ArgumentError.value(
          order,
          '$context.config[$i].order',
          'order must be "asc" or "desc"',
        );
      }
      final parserName = raw['parser'];
      final parser = _valueParser(parserName, '$context.config[$i].parser');
      final incomparable = raw['incomparable'];
      if (incomparable != null &&
          incomparable != 'min' &&
          incomparable != 'max') {
        throw ArgumentError.value(
          incomparable,
          '$context.config[$i].incomparable',
          'incomparable must be "min" or "max"',
        );
      }
      expressions.add(_SortExpression(
        dimension: dim,
        descending: order == 'desc',
        parser: parser,
        incomparable: incomparable as String?,
      ));
    }

    final indexed = <({int index, Object? row})>[
      for (var row = 0; row < table.rowCount; row++)
        (index: row, row: _rawRow(table, row)),
    ];
    indexed.sort((a, b) {
      for (final expression in expressions) {
        final left = expression.parser(
          table.cell(expression.dimension, a.index),
        );
        final right = expression.parser(
          table.cell(expression.dimension, b.index),
        );
        final result = _compareForSort(
          left,
          right,
          descending: expression.descending,
          incomparable: expression.incomparable,
        );
        if (result != 0) return result;
      }
      // Array#sort is a stable sort; Dart's List.sort does not guarantee stability, so fall back to the original index.
      return a.index.compareTo(b.index);
    });
    return table.withRows(<Object?>[
      for (final item in indexed) item.row,
    ]);
  }

  Object? _rawRow(_Table table, int row) => table.rows[row];

  _FilterPredicate _parseFilterExpression(
    Object? option,
    _Table table,
    String context,
  ) {
    if (option == true) return (_) => true;
    if (option == false) return (_) => false;
    if (option is! Map) {
      throw ArgumentError.value(
        option,
        context,
        'filter config must be a Map, true or false',
      );
    }

    final and = option['and'];
    if (and != null) {
      final list = _conditionList(and, '$context.and');
      final children = <_FilterPredicate>[
        for (var i = 0; i < list.length; i++)
          _parseFilterExpression(list[i], table, '$context.and[$i]'),
      ];
      return (row) => children.every((child) => child(row));
    }

    final or = option['or'];
    if (or != null) {
      final list = _conditionList(or, '$context.or');
      final children = <_FilterPredicate>[
        for (var i = 0; i < list.length; i++)
          _parseFilterExpression(list[i], table, '$context.or[$i]'),
      ];
      return (row) => children.any((child) => child(row));
    }

    final not = option['not'];
    if (not != null) {
      final child = _parseFilterExpression(not, table, '$context.not');
      return (row) => !child(row);
    }

    final dimension = option['dimension'];
    if (dimension == null) {
      throw ArgumentError('$context: filter condition needs "dimension"');
    }
    final dim = _dimensionIndex(dimension, table);
    if (dim == null) {
      throw ArgumentError.value(
        dimension,
        '$context.dimension',
        'unknown dataset dimension; available: ${_dimensionNames(table)}',
      );
    }
    final parser = _valueParser(option['parser'], '$context.parser');

    final comparators = <_FilterComparator>[];
    for (final entry in option.entries) {
      final key = entry.key;
      if (key == 'dimension' || key == 'parser') continue;
      final rawValue = entry.value;
      final value = parser(rawValue);
      switch (key) {
        case 'value':
        case 'eq':
        case '=':
          comparators.add(_EqualityComparator(value, isEquality: true));
        case 'ne':
        case '!=':
        case '<>':
          comparators.add(_EqualityComparator(value, isEquality: false));
        case '>':
        case 'gt':
          comparators.add(_OrderComparator(_OrderOp.gt, value, key, context));
        case '>=':
        case 'gte':
          comparators.add(_OrderComparator(_OrderOp.gte, value, key, context));
        case '<':
        case 'lt':
          comparators.add(_OrderComparator(_OrderOp.lt, value, key, context));
        case '<=':
        case 'lte':
          comparators.add(_OrderComparator(_OrderOp.lte, value, key, context));
        case 'reg':
          comparators.add(_RegExpComparator(value, key, context));
        default:
          throw ArgumentError.value(
            key,
            context,
            'unsupported filter operator "$key"',
          );
      }
    }
    if (comparators.isEmpty) {
      throw ArgumentError(
          '$context: filter condition needs at least one operator');
    }
    return (row) {
      final cell = table.cell(dim, row);
      final value = parser(cell);
      return comparators.every((comparator) => comparator.evaluate(value));
    };
  }

  List<Object?> _conditionList(Object? raw, String field) {
    if (raw is! List || raw.isEmpty) {
      throw ArgumentError.value(
        raw,
        field,
        '"and"/"or" condition must be a non-empty List',
      );
    }
    return raw;
  }

  _ValueParser _valueParser(Object? name, String field) {
    if (name == null || name == '') return (value) => value;
    if (name is! String) {
      throw ArgumentError.value(name, field, 'parser must be a String');
    }
    switch (name) {
      case 'trim':
        return (value) => value is String ? value.trim() : value;
      case 'number':
        return _parseFloatPrefix;
    }
    throw UnsupportedError(
      'dataset transform parser "$name" is not supported; '
      'only "trim" and "number" are implemented',
    );
  }
}

/// Data + the category axis labels to write back.
class _BuiltData {
  const _BuiltData({
    required this.data,
    this.xLabels,
    this.yLabels,
    this.ensureAxisTypes = false,
  });

  final List<Object?> data;
  final List<Object?>? xLabels;
  final List<Object?>? yLabels;
  final bool ensureAxisTypes;
}

class _AxisState {
  const _AxisState({
    required this.channel,
    required this.index,
    required this.exists,
    required this.map,
    required this.type,
  });

  final String channel;
  final int index;
  final bool exists;
  final Map<String, dynamic>? map;
  final String type;
}

enum _Ordinal { must, might, not }

typedef _FilterPredicate = bool Function(int row);
typedef _ValueParser = Object? Function(Object? value);

abstract class _FilterComparator {
  bool evaluate(Object? value);
}

class _SortExpression {
  const _SortExpression({
    required this.dimension,
    required this.descending,
    required this.parser,
    required this.incomparable,
  });

  final int dimension;
  final bool descending;
  final _ValueParser parser;
  final String? incomparable;
}

enum _OrderOp { lt, lte, gt, gte }

class _EqualityComparator implements _FilterComparator {
  _EqualityComparator(this.right, {required this.isEquality});

  final Object? right;
  final bool isEquality;

  @override
  bool evaluate(Object? value) {
    final equal = _looseEquals(value, right);
    return isEquality ? equal : !equal;
  }
}

class _OrderComparator implements _FilterComparator {
  _OrderComparator(this.op, this.right, this.key, this.context) {
    if (right is! num) {
      throw ArgumentError.value(
        right,
        '$context.$key',
        'right side of "<", ">", "<=", ">=" must be a number',
      );
    }
    _right = (right as num).toDouble();
  }

  final _OrderOp op;
  final Object? right;
  final String key;
  final String context;
  late final double _right;

  @override
  bool evaluate(Object? value) {
    final left = _toNumber(value);
    if (left == null) return false;
    switch (op) {
      case _OrderOp.lt:
        return left < _right;
      case _OrderOp.lte:
        return left <= _right;
      case _OrderOp.gt:
        return left > _right;
      case _OrderOp.gte:
        return left >= _right;
    }
  }
}

class _RegExpComparator implements _FilterComparator {
  _RegExpComparator(Object? pattern, String key, String context) {
    if (pattern is! String) {
      throw ArgumentError.value(
        pattern,
        '$context.$key',
        'reg condition must be a String pattern',
      );
    }
    try {
      _regExp = RegExp(pattern);
    } on FormatException catch (error) {
      throw ArgumentError.value(
        pattern,
        '$context.$key',
        'invalid regular expression: ${error.message}',
      );
    }
  }

  late final RegExp _regExp;

  @override
  bool evaluate(Object? value) {
    if (value is String) return _regExp.hasMatch(value);
    if (value is num) return _regExp.hasMatch(value.toString());
    return false;
  }
}

bool _looseEquals(Object? left, Object? right) {
  if (identical(left, right)) return true;
  if (left is num && right is num) return left == right;
  if (left is num && right is String) {
    final parsed = _toNumber(right);
    return parsed != null && left == parsed;
  }
  if (right is num && left is String) {
    final parsed = _toNumber(left);
    return parsed != null && right == parsed;
  }
  return left == right;
}

int _compareForSort(
  Object? left,
  Object? right, {
  required bool descending,
  required String? incomparable,
}) {
  final leftNumber = _toNumber(left);
  final rightNumber = _toNumber(right);

  int compare;
  if (leftNumber != null && rightNumber != null) {
    compare = leftNumber.compareTo(rightNumber);
  } else if (leftNumber == null && rightNumber == null) {
    final leftIsString = left is String;
    final rightIsString = right is String;
    if (leftIsString && rightIsString) {
      compare = left.compareTo(right);
    } else if (!leftIsString && !rightIsString) {
      return 0;
    } else {
      // ECharts SortOrderComparator: when both sides are non-numeric, the
      // string side participates in the comparison as 0, and the non-string
      // side as incomparable (asc defaults to +∞, desc to -∞).
      final incomparableValue = _incomparableValue(descending, incomparable);
      final leftValue = leftIsString ? 0.0 : incomparableValue;
      final rightValue = rightIsString ? 0.0 : incomparableValue;
      compare = leftValue.compareTo(rightValue);
    }
  } else {
    final incomparableValue = _incomparableValue(descending, incomparable);
    compare = (leftNumber ?? incomparableValue)
        .compareTo(rightNumber ?? incomparableValue);
  }
  if (compare == 0) return 0;
  return descending ? -compare.sign : compare.sign;
}

double _incomparableValue(bool descending, String? incomparable) {
  return (incomparable ?? (descending ? 'min' : 'max')) == 'min'
      ? double.negativeInfinity
      : double.infinity;
}

double? _toNumber(Object? value) {
  if (value is num) {
    return value.isFinite ? value.toDouble() : null;
  }
  if (value is String) {
    final text = value.trim();
    if (text.isEmpty || text == '-') return null;
    final number = double.tryParse(text);
    if (number == null || !number.isFinite) return null;
    return number;
  }
  return null;
}

Object? _parseFloatPrefix(Object? value) {
  if (value is num) return value;
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty || text == '-') return null;
  final match =
      RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?').firstMatch(text);
  if (match == null) return null;
  return double.tryParse(match.group(0)!);
}

bool _isNumericString(String value) {
  final text = value.trim();
  if (text.isEmpty || text == '-') return false;
  return double.tryParse(text)?.isFinite ?? false;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

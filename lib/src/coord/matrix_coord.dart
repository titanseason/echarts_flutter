import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../util/debug_warn.dart';

/// A dimension node (one cell / one subtree of x or y) in the `matrix` component.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/matrix/MatrixDim.ts#traverseInitCells` (leaves contiguous, parent nodes count spans by
///   subtree leaf count)
/// - `src/coord/matrix/MatrixDim.ts#postInitCells` (ordinal ordering: leaves first)
///
/// **Invariants**
/// [firstLeaf] is the index of the subtree's first leaf within the dimension; [span] is the number of leaves the subtree contains
///   (>= 1). A leaf itself has `span == 1`.
/// [level] is the tree depth (root is 0). A node with no `children` / empty `children` is a leaf.
/// [ordinal] aligns with ECharts' `OrdinalNumber`: first sorted ascending by [firstLeaf], and within the same
///   `firstLeaf`, leaves are ordered **deepest first**, then non-leaves. Numeric coordinate values look up the table by this
///   index (the 3rd category in `matrix.x.data` = index 2).
/// [value] is the display text; illegal / missing items are `null` but still occupy a cell (consistent with ECharts'
///   `matrix.x.data: [null]`), only they cannot be queried by text.
class MatrixDimCell {
  /// Creates a dimension node; normally constructed by [MatrixDimensionModel.parse].
  const MatrixDimCell({
    required this.value,
    required this.level,
    required this.firstLeaf,
    required this.span,
    required this.ordinal,
    required this.isLeaf,
    this.raw = const <String, dynamic>{},
  });

  /// Display text; `null` means the item has no `value`.
  final String? value;

  /// Tree depth (root is 0).
  final int level;

  /// Index of the subtree's first leaf.
  final int firstLeaf;

  /// Number of leaves in the subtree (>= 1).
  final int span;

  /// ECharts `OrdinalNumber` (numeric coordinate values look up the table with it).
  final int ordinal;

  /// Whether it is a leaf node.
  final bool isLeaf;

  /// The raw option (`{value, children, size, ...}` or a Map wrapped from a string).
  final Map<String, dynamic> raw;

  /// Index of the subtree's last leaf (inclusive).
  int get lastLeaf => firstLeaf + span - 1;
}

/// The configuration of one dimension (`matrix.x` or `matrix.y`) + the expanded node table.
///
/// **Invariants**
/// - [cells] are ordered by [MatrixDimCell.ordinal]; [leaves] are ordered by [firstLeaf],
///   with the same elements in a different order.
/// - [levelCount] is the maximum tree depth + 1; 0 when there is no data.
/// - Duplicate text / empty text are both allowed: a text query only hits the **first** node with the same value (ECharts likewise
///   keeps text lookup only for the first duplicate value); other nodes can still be located by numeric index.
class MatrixDimensionModel {
  MatrixDimensionModel._({
    required this.dim,
    required this.cells,
    required this.leaves,
    required this.levelCount,
    required this.raw,
    required this.show,
    required this.label,
    required this.itemStyle,
    required this.formatter,
  });

  /// `'x'` / `'y'`.
  final String dim;

  /// All nodes, sorted in ECharts ordinal order.
  final List<MatrixDimCell> cells;

  /// Leaf nodes, ordered by leaf index.
  final List<MatrixDimCell> leaves;

  /// Tree depth + 1; 0 when there is no data.
  final int levelCount;

  /// The raw `matrix.x` / `matrix.y` option.
  final Map<String, dynamic> raw;

  /// Whether the dimension (header) is shown; when `false`, the header width / height shrink to 0.
  final bool show;

  /// `label` configuration (normalized); `null` by default.
  final Map<String, dynamic>? label;

  /// `itemStyle` configuration (normalized); `null` by default.
  final Map<String, dynamic>? itemStyle;

  /// `label.formatter` string template; non-strings return `null`.
  final String? formatter;

  /// Number of leaves.
  int get leafCount => leaves.length;

  /// Looks up a node by text / numeric index; returns `null` on a miss.
  ///
  /// - Strings: exactly match the **first** node whose [MatrixDimCell.value] matches;
  /// - Numbers: rounded to an integer, then looked up in the table by [MatrixDimCell.ordinal];
  /// - Other types / out of range: `null`.
  ///
  /// Strings are not parsed as numbers (same convention as ECharts' `OrdinalScale.parse`):
  /// `'1'` looks up the category whose text is `'1'`, not index 1.
  MatrixDimCell? cellFor(Object? value) {
    if (value == null) return null;
    if (value is num) {
      // `NaN.round()` / `Infinity.round()` throw UnsupportedError; exclude non-finite values first.
      if (!value.isFinite) return null;
      final index = value.round();
      if (index < 0 || index >= cells.length) return null;
      return cells[index];
    }
    final text = value.toString();
    for (final cell in cells) {
      if (cell.value == text) return cell;
    }
    return null;
  }

  /// The [index]-th leaf; out of range returns `null`.
  MatrixDimCell? leafAt(int index) =>
      index >= 0 && index < leaves.length ? leaves[index] : null;

  /// Parses `matrix.x` / `matrix.y`.
  static MatrixDimensionModel parse(Object? value, {required String dim}) {
    final raw = _asMap(value) ?? const <String, dynamic>{};
    final data = raw['data'];
    if (raw['levels'] != null) {
      debugWarn(
        'matrix.$dim.levels is not implemented: every tree level gets an '
        'equal share of the header band.',
        key: 'matrix.$dim.levels',
      );
    }
    if (raw['length'] != null && data == null) {
      debugWarn(
        'matrix.$dim.length is not implemented: provide matrix.$dim.data '
        'with the leaf values.',
        key: 'matrix.$dim.length',
      );
    }
    if (data != null && data is! List) {
      debugWarn(
        'matrix.$dim.data must be a list; the value was ignored.',
        key: 'matrix.$dim.data',
      );
    }
    final entries = data is List ? data : const <Object?>[];
    final parsed = _parseNodes(entries, dim);
    final builder = _OrdinalBuilder();
    builder.addAll(parsed);
    final cells = builder.build();
    final leaves = <MatrixDimCell>[
      for (final cell in cells)
        if (cell.isLeaf) cell,
    ]..sort((a, b) => a.firstLeaf.compareTo(b.firstLeaf));
    var levelCount = 0;
    for (final cell in cells) {
      if (cell.level + 1 > levelCount) levelCount = cell.level + 1;
    }
    final label = _asMap(raw['label']);
    if (label?['rich'] != null) {
      debugWarn(
        'matrix.$dim.label.rich is not implemented; the header label is '
        'rendered as plain text.',
        key: 'matrix.$dim.label.rich',
      );
    }
    final formatter = label?['formatter'];
    if (formatter != null && formatter is! String) {
      debugWarn(
        'matrix.$dim.label.formatter only supports a string template; the '
        'callback was ignored and raw values are used.',
        key: 'matrix.$dim.label.formatter',
      );
    }
    return MatrixDimensionModel._(
      dim: dim,
      cells: List<MatrixDimCell>.unmodifiable(cells),
      leaves: List<MatrixDimCell>.unmodifiable(leaves),
      levelCount: levelCount,
      raw: raw,
      show: raw['show'] != false,
      label: label,
      itemStyle: _asMap(raw['itemStyle']),
      formatter: formatter is String && formatter.isNotEmpty ? formatter : null,
    );
  }

  /// DFS expansion: returns all nodes in pre-order, with leaves contiguous within their own subtree.
  static List<_ParsedNode> _parseNodes(List<Object?> entries, String dim) {
    final out = <_ParsedNode>[];
    var nextLeaf = 0;

    int walk(List<Object?> list, int level) {
      var total = 0;
      for (var i = 0; i < list.length; i++) {
        final entry = list[i];
        final map = _asMap(entry);
        String? value;
        List<Object?> children = const <Object?>[];
        Map<String, dynamic> raw;
        if (entry is String) {
          value = entry;
          raw = <String, dynamic>{'value': entry};
        } else if (map != null) {
          raw = map;
          final rawValue = map['value'];
          if (rawValue == null) {
            value = null;
          } else if (rawValue is String) {
            value = rawValue;
          } else {
            value = '$rawValue';
            debugWarn(
              'matrix.$dim.data[$i].value should be a string; '
              '"${map['value']}" was converted to text.',
              key: 'matrix.$dim.dataValue',
            );
          }
          final rawChildren = map['children'];
          if (rawChildren is List) children = rawChildren;
          if (map['size'] != null) {
            debugWarn(
              'matrix.$dim.data[$i].size is not implemented; all leaves share '
              'the remaining space equally.',
              key: 'matrix.$dim.dataSize',
            );
          }
        } else if (entry == null) {
          value = null;
          raw = const <String, dynamic>{};
        } else {
          value = '$entry';
          raw = <String, dynamic>{'value': value};
          debugWarn(
            'matrix.$dim.data[$i] must be a string or '
            '{value, children}; the value was treated as text.',
            key: 'matrix.$dim.dataItem',
          );
        }
        final firstLeaf = nextLeaf;
        // Placeholder first; the span is filled in after the child nodes are traversed.
        final node = _ParsedNode(
          value: value,
          level: level,
          firstLeaf: firstLeaf,
          raw: raw,
        );
        out.add(node);
        if (children.isEmpty) {
          nextLeaf += 1;
          node.span = 1;
          node.isLeaf = true;
          total += 1;
        } else {
          final childrenSpan = walk(children, level + 1);
          final span = childrenSpan > 0 ? childrenSpan : 1;
          node.span = span;
          total += span;
        }
      }
      return total;
    }

    walk(entries, 0);
    return out;
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }
}

/// Leaf index → ordinal: within the same `firstLeaf`, deepest first, then non-leaves.
///
/// Equivalent to ECharts' `postInitCells` `sameLocatorCellsLists[locator].pop()`.
class _OrdinalBuilder {
  final List<List<_ParsedNode>> _byLeaf = <List<_ParsedNode>>[];

  void addAll(List<_ParsedNode> nodes) {
    for (final node in nodes) {
      while (_byLeaf.length <= node.firstLeaf) {
        _byLeaf.add(<_ParsedNode>[]);
      }
      _byLeaf[node.firstLeaf].add(node);
    }
  }

  List<MatrixDimCell> build() {
    final out = <MatrixDimCell>[];
    var remaining = 0;
    for (final group in _byLeaf) {
      remaining += group.length;
    }
    // Each round pops one per locator (deepest first) until all nodes are assigned; exactly matching ECharts’
    // loop of “leaves occupy ordinals first, then non-leaves”.
    while (remaining > 0) {
      for (final group in _byLeaf) {
        if (group.isEmpty) continue;
        final node = group.removeAt(group.length - 1);
        remaining--;
        out.add(MatrixDimCell(
          value: node.value,
          level: node.level,
          firstLeaf: node.firstLeaf,
          span: node.span,
          ordinal: out.length,
          isLeaf: node.isLeaf,
          raw: node.raw,
        ));
      }
    }
    return out;
  }
}

class _ParsedNode {
  _ParsedNode({
    required this.value,
    required this.level,
    required this.firstLeaf,
    required this.raw,
  });

  final String? value;
  final int level;
  final int firstLeaf;
  final Map<String, dynamic> raw;
  int span = 1;
  bool isLeaf = false;
}

/// The `matrix` component configuration: two dimensions + layout insets.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/matrix/MatrixModel.ts#defaultOption`（`left/top/right/bottom:
///   '10%'`, `x/y.show: true`, `label.show: true`)
/// - `src/coord/matrix/Matrix.ts#_resize` (`getLayoutRect` relative to the whole canvas)
///
/// **Invariants**
/// - Only a **single** `matrix` component is supported: an array longer than 1 fails explicitly instead of silently taking the first item.
/// - Four-side insets and `width/height` support px numbers and percentage strings; default is `10%`.
///   With an explicit `width` / `height`, the corresponding `right` / `bottom` are ignored (same convention as ECharts’
///   `getLayoutRect`).
/// - `matrix.levels` / cell `size` / `body.data` / `corner.data` / `clip`
///   are outside the subset: a de-duplicated debug log is emitted at parse time, and geometry degrades to equal divisions.
class MatrixModel {
  MatrixModel._({
    required this.x,
    required this.y,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.width,
    required this.height,
    required this.raw,
  });

  /// ECharts `matrix` default four-side inset.
  static const String defaultInset = '10%';

  /// x dimension (columns + top header).
  final MatrixDimensionModel x;

  /// y dimension (rows + left header).
  final MatrixDimensionModel y;

  /// Four-side inset / explicit size raw values (px or percentage).
  final Object? left;
  final Object? top;
  final Object? right;
  final Object? bottom;
  final Object? width;
  final Object? height;

  /// The raw `matrix` option.
  final Map<String, dynamic> raw;

  /// Parses `option['matrix']`; missing / non-Map values return `null`.
  static MatrixModel? parse(Object? value) {
    if (value == null) return null;
    Object? first = value;
    if (value is List) {
      if (value.isEmpty) return null;
      first = value.first;
      if (value.length > 1) {
        throw UnsupportedError(
          'ChartBuilder supports a single `matrix` component only: the option '
          'declares ${value.length} entries. Use one `matrix` object.',
        );
      }
    }
    final raw = _asMap(first);
    if (raw == null) {
      debugWarn(
        '`matrix` must be an object or an array with one object; the value '
        'was ignored.',
        key: 'matrix.invalid',
      );
      return null;
    }
    final body = _asMap(raw['body']);
    final corner = _asMap(raw['corner']);
    if (raw['levels'] != null) {
      debugWarn(
        'matrix.levels is not implemented: every tree level gets an equal '
        'share of the header band.',
        key: 'matrix.levels',
      );
    }
    if (body?['data'] is List && (body!['data'] as List).isNotEmpty) {
      debugWarn(
        'matrix.body.data (merged body cells) is not implemented; the body is '
        'drawn as a uniform cell grid.',
        key: 'matrix.body.data',
      );
    }
    if (corner?['data'] is List && (corner!['data'] as List).isNotEmpty) {
      debugWarn(
        'matrix.corner.data (merged corner cells) is not implemented; the '
        'corner is left empty.',
        key: 'matrix.corner.data',
      );
    }
    if (body?['clip'] != null ||
        corner?['clip'] != null ||
        raw['clip'] != null) {
      debugWarn(
        'matrix body clip is not implemented; series cells are clipped to the '
        'matrix body rect only.',
        key: 'matrix.clip',
      );
    }
    return MatrixModel._(
      x: MatrixDimensionModel.parse(raw['x'], dim: 'x'),
      y: MatrixDimensionModel.parse(raw['y'], dim: 'y'),
      left: raw['left'] ?? defaultInset,
      top: raw['top'] ?? defaultInset,
      right: raw['right'] ?? defaultInset,
      bottom: raw['bottom'] ?? defaultInset,
      width: raw['width'],
      height: raw['height'],
      raw: raw,
    );
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }
}

/// The laid-out matrix coordinate system: pixel rectangle + leaf / header geometry of the two dimensions.
///
/// Reference implementation: `src/coord/matrix/Matrix.ts#layOutUnitsOnDimension` (whole width divided equally by
/// `xLeaves + yLevels`, whole height divided equally by `yLeaves + xLevels`).
///
/// **Invariants**
/// - [rect] is the whole rectangle after the `matrix.left/top/right/bottom/width/height` insets
///   (including headers); [bodyRect] contains only the data area.
/// - Column width `cellWidth = rect.width / (x leaf count + y header levels)`; row height
///   `cellHeight = rect.height / (y leaf count + x header levels)`. When a dimension has `show: false`,
///   its header level count is 0 (the header shrinks and the data area fills the space).
/// - Leaf headers carry a band stretching from their own level to the edge of the data area (ECharts leaf `span` stretching),
///   while non-leaves occupy only their own level.
/// - A data rectangle = x subtree leaf span ∩ y subtree leaf span; a non-leaf coordinate value yields
///   the rectangle covering all descendant leaves (the merged look of `heatmap`, the center point of `scatter`).
class MatrixCoord {
  MatrixCoord._({
    required this.rect,
    required this.bodyRect,
    required this.model,
    required this.cellWidth,
    required this.cellHeight,
    required this.xHeaderLevels,
    required this.yHeaderLevels,
  });

  /// The whole matrix rectangle (including headers).
  final Rect rect;

  /// The data-area rectangle (excluding headers).
  final Rect bodyRect;

  /// The component configuration.
  final MatrixModel model;

  /// Data-area unit column width (px).
  final double cellWidth;

  /// Data-area unit row height (px).
  final double cellHeight;

  /// The number of x header levels actually occupied (0 when `x.show == false`).
  final int xHeaderLevels;

  /// The number of y header levels actually occupied (0 when `y.show == false`).
  final int yHeaderLevels;

  /// The x dimension.
  MatrixDimensionModel get x => model.x;

  /// The y dimension.
  MatrixDimensionModel get y => model.y;

  /// Number of data-area columns (x leaf count).
  int get columnCount => x.leafCount;

  /// Number of data-area rows (y leaf count).
  int get rowCount => y.leafCount;

  /// Coordinate value pair → data rectangle; unknown text / out-of-range index / no data returns `null`.
  Rect? cellRect(Object? xValue, Object? yValue) {
    final xCell = x.cellFor(xValue);
    final yCell = y.cellFor(yValue);
    if (xCell == null || yCell == null) return null;
    return _bodyRectOf(xCell, yCell);
  }

  /// Coordinate value pair → data rectangle center; returns `null` when it cannot be located.
  Offset? pointOf(Object? xValue, Object? yValue) =>
      cellRect(xValue, yValue)?.center;

  /// Leaf indices → data rectangle; out of range returns `null`.
  Rect? cellRectAt(int column, int row) {
    final xCell = x.leafAt(column);
    final yCell = y.leafAt(row);
    if (xCell == null || yCell == null) return null;
    return _bodyRectOf(xCell, yCell);
  }

  /// The header rectangle (background band / label) of an x-dimension node. Returns `null` when `x.show == false`.
  Rect? xHeaderRect(MatrixDimCell cell) {
    if (!x.show || xHeaderLevels <= 0) return null;
    final top = bodyRect.top - (xHeaderLevels - cell.level) * cellHeight;
    final height =
        cell.isLeaf ? (xHeaderLevels - cell.level) * cellHeight : cellHeight;
    return Rect.fromLTWH(
      bodyRect.left + cell.firstLeaf * cellWidth,
      top,
      cell.span * cellWidth,
      height,
    );
  }

  /// The header rectangle (background band / label) of a y-dimension node. Returns `null` when `y.show == false`.
  Rect? yHeaderRect(MatrixDimCell cell) {
    if (!y.show || yHeaderLevels <= 0) return null;
    final left = bodyRect.left - (yHeaderLevels - cell.level) * cellWidth;
    final width =
        cell.isLeaf ? (yHeaderLevels - cell.level) * cellWidth : cellWidth;
    return Rect.fromLTWH(
      left,
      bodyRect.top + cell.firstLeaf * cellHeight,
      width,
      cell.span * cellHeight,
    );
  }

  /// The rectangle a certain x / y subtree node occupies in the data area (single dimension).
  Rect xSpanRect(MatrixDimCell cell) => Rect.fromLTWH(
        bodyRect.left + cell.firstLeaf * cellWidth,
        bodyRect.top,
        cell.span * cellWidth,
        bodyRect.height,
      );

  /// The rectangle a certain y subtree node occupies in the data area (single dimension).
  Rect ySpanRect(MatrixDimCell cell) => Rect.fromLTWH(
        bodyRect.left,
        bodyRect.top + cell.firstLeaf * cellHeight,
        bodyRect.width,
        cell.span * cellHeight,
      );

  Rect _bodyRectOf(MatrixDimCell xCell, MatrixDimCell yCell) {
    final left = bodyRect.left + xCell.firstLeaf * cellWidth;
    final top = bodyRect.top + yCell.firstLeaf * cellHeight;
    return Rect.fromLTRB(
      left,
      top,
      left + xCell.span * cellWidth,
      top + yCell.span * cellHeight,
    );
  }

  /// Builds the coordinate system from [MatrixModel]'s insets and the canvas.
  ///
  /// Returns `null` when either x / y dimension has no leaves, the rectangle degrades to zero size, or is non-finite; the caller
  /// skips the whole matrix pipeline (so it never draws a wrong chart of “headers but no data”).
  static MatrixCoord? layout({
    required MatrixModel model,
    required Rect chartRect,
  }) {
    if (!chartRect.width.isFinite || !chartRect.height.isFinite) return null;
    if (chartRect.width <= 0 || chartRect.height <= 0) return null;
    if (model.x.leafCount == 0) {
      debugWarn(
        'matrix.x.data is empty: the matrix coordinate has no columns and is '
        'skipped. Provide matrix.x.data (column labels).',
        key: 'matrix.emptyX',
      );
      return null;
    }
    if (model.y.leafCount == 0) {
      debugWarn(
        'matrix.y.data is empty: the matrix coordinate has no rows and is '
        'skipped. Provide matrix.y.data (row labels).',
        key: 'matrix.emptyY',
      );
      return null;
    }
    final rect = _rectOf(model, chartRect);
    if (rect.width <= 0 || rect.height <= 0) return null;
    final xHeaderLevels = model.x.show ? model.x.levelCount : 0;
    final yHeaderLevels = model.y.show ? model.y.levelCount : 0;
    final cellWidth =
        rect.width / (model.x.leafCount + yHeaderLevels).toDouble();
    final cellHeight =
        rect.height / (model.y.leafCount + xHeaderLevels).toDouble();
    if (!cellWidth.isFinite ||
        !cellHeight.isFinite ||
        cellWidth <= 0 ||
        cellHeight <= 0) {
      return null;
    }
    final bodyRect = Rect.fromLTRB(
      rect.left + yHeaderLevels * cellWidth,
      rect.top + xHeaderLevels * cellHeight,
      rect.right,
      rect.bottom,
    );
    return MatrixCoord._(
      rect: rect,
      bodyRect: bodyRect,
      model: model,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      xHeaderLevels: xHeaderLevels,
      yHeaderLevels: yHeaderLevels,
    );
  }

  /// Insets / explicit sizes → whole rectangle; same convention as ECharts' `getLayoutRect`.
  static Rect _rectOf(MatrixModel model, Rect chartRect) {
    final width = chartRect.width;
    final height = chartRect.height;
    final left = _insetOrWarn(model.left, 'left', width) ?? width * 0.1;
    final top = _insetOrWarn(model.top, 'top', height) ?? height * 0.1;
    final right = _insetOrWarn(model.right, 'right', width) ?? width * 0.1;
    final bottom = _insetOrWarn(model.bottom, 'bottom', height) ?? height * 0.1;
    final explicitWidth = _sizeOrWarn(model.width, 'width', width);
    final explicitHeight = _sizeOrWarn(model.height, 'height', height);
    final w = explicitWidth ?? (width - left - right);
    final h = explicitHeight ?? (height - top - bottom);
    // ECharts' `getLayoutRect` does not clamp explicit width/height into the canvas: a matrix can be larger than the canvas,
    // with the overflow naturally clipped by the canvas. Clamping would squeeze a 500px-high matrix into 468px,
    // shrinking every cell and misaligning the whole heatmap cell by cell.
    final l = math.max(0.0, left).toDouble();
    final t = math.max(0.0, top).toDouble();
    final r = l + (w.isFinite ? math.max(0, w) : 0);
    final b = t + (h.isFinite ? math.max(0, h) : 0);
    return Rect.fromLTRB(
      chartRect.left + l,
      chartRect.top + t,
      chartRect.left + r,
      chartRect.top + b,
    );
  }

  /// Four-side insets: on a parse failure (e.g. ECharts' `'center'` / `'right'` keywords),
  /// emit one de-duplicated debug log, then fall back to the default `10%`, without silently changing the layout.
  static double? _insetOrWarn(Object? value, String name, double extent) {
    final parsed = _inset(value, extent);
    if (parsed == null && value != null) {
      _warnUnsupportedLength('matrix.$name', value);
    }
    return parsed;
  }

  /// Explicit `width` / `height`: non-positive / non-finite values are treated as unset (falling back to the two-side insets).
  ///
  /// Keywords / illegal strings likewise log: `width: 'center'` is a legal
  /// size description in ECharts; this subset only implements px and percentages.
  static double? _sizeOrWarn(Object? value, String name, double extent) {
    if (value == null) return null;
    final parsed = _size(value, extent);
    if (parsed == null) {
      _warnUnsupportedLength('matrix.$name', value);
    }
    return parsed;
  }

  static void _warnUnsupportedLength(String name, Object? value) {
    debugWarn(
      '$name "$value" is not supported (only positive px numbers and '
      'percentage strings are implemented); the value was ignored and the '
      'default layout is used.',
      key: 'matrix.inset',
    );
  }

  static double? _inset(Object? value, double extent) {
    final parsed = _length(value, extent);
    if (parsed == null || !parsed.isFinite) return null;
    return parsed < 0 ? 0 : parsed;
  }

  static double? _size(Object? value, double extent) {
    final parsed = _length(value, extent);
    if (parsed == null || !parsed.isFinite || parsed <= 0) return null;
    return parsed;
  }

  static double? _length(Object? value, double extent) {
    if (value is num) {
      final number = value.toDouble();
      return number.isFinite ? number : null;
    }
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.endsWith('%')) {
      final percent =
          double.tryParse(text.substring(0, text.length - 1).trim());
      if (percent == null || !percent.isFinite) return null;
      return percent / 100 * extent;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }
}

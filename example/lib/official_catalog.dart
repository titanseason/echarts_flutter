import 'official_examples_data.dart';

/// Official example catalog entry (order and names match echarts.apache.org/examples).
class OfficialExample {
  const OfficialExample({
    required this.id,
    required this.title,
    required this.category,
    required this.categoryLabel,
    required this.thumb,
  });

  /// Official example id, e.g. `line-stack`.
  final String id;

  /// Official Chinese title.
  final String title;

  /// Official category id (`bar` / `line` / ...).
  final String category;

  /// Official category Chinese name (`柱状图` / `折线图` / ...).
  final String categoryLabel;

  /// Thumbnail file name (`assets/official/thumbs/<thumb>`).
  final String thumb;

  String get thumbnailPath => 'assets/official/thumbs/$thumb';

  /// Official option source (`<id>.js`).
  ///
  /// Must be built from the id, not the thumb: GL/3D examples have no official thumbnail and their thumbs are all
  /// `_placeholder.webp`, so building from thumbs would make 50 examples share one source file.
  String get optionPath => 'assets/official/options/$id.js';

  String get officialLink =>
      'https://echarts.apache.org/examples/zh/editor.html?c=$id';
}

/// Official example catalog (365 entries, keeping the official site's order).
Future<List<OfficialExample>> loadOfficialExamples() async =>
    kOfficialExamples;

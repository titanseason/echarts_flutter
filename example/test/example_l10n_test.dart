import 'package:echarts_flutter_example/chart_case.dart';
import 'package:echarts_flutter_example/example_l10n.dart';
import 'package:echarts_flutter_example/official_titles_en.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ChartCase line = ChartCase(
    id: 'LINE-01',
    title: '基础折线图',
    titleEn: 'Basic Line Chart',
    priority: 'P0',
    summary: '7 个类目、1 条折线、7 个拐点',
    summaryEn: '7 categories, 1 line series, 7 points',
  );
  const ChartCase untranslated = ChartCase(
    id: 'LINE-03',
    title: '基础平滑折线图',
    priority: 'P0',
    summary: 'smooth 插值曲线经过全部拐点且不过冲',
  );

  test('?lang=en starts in English; default / ?lang=zh starts in Chinese', () {
    expect(appLocale.value, const Locale('zh'));
    expect(
      localeForUri(Uri.parse('http://localhost:8080/?lang=en')),
      const Locale('en'),
    );
    expect(
      localeForUri(Uri.parse('http://localhost:8080/?lang=zh')),
      const Locale('zh'),
    );
    expect(
        localeForUri(Uri.parse('http://localhost:8080/')), const Locale('zh'));
  });

  test('t / officialTitle / categoryLabel switch between Chinese and English and fall back to Chinese', () {
    const ExampleL10n zh = ExampleL10n(Locale('zh'));
    const ExampleL10n en = ExampleL10n(Locale('en'));

    expect(zh.t('完整支持', 'Full support'), '完整支持');
    expect(en.t('完整支持', 'Full support'), 'Full support');

    expect(zh.officialTitle('line-simple', '基础折线图'), '基础折线图');
    expect(en.officialTitle('line-simple', '基础折线图'), 'Basic Line Chart');
    // IDs missing from the generated table fall back to Chinese.
    expect(en.officialTitle('not-a-real-id', '某标题'), '某标题');

    expect(zh.categoryLabel('line', '折线图'), '折线图');
    expect(en.categoryLabel('line', '折线图'), 'Line');
    expect(en.categoryLabel('not-a-category', '未知分类'), '未知分类');

    // Regression: `$` in the generated table must be escaped, otherwise the analyzer fails outright.
    expect(kOfficialTitlesEn['treemap-obama'], r'How $3.7 Trillion is Spent');
  });

  test('caseTitle / caseSummary use the optional English fields and fall back to Chinese by default', () {
    const ExampleL10n zh = ExampleL10n(Locale('zh'));
    const ExampleL10n en = ExampleL10n(Locale('en'));

    expect(zh.caseTitle(line), '基础折线图');
    expect(en.caseTitle(line), 'Basic Line Chart');
    expect(en.caseSummary(line), '7 categories, 1 line series, 7 points');

    // Untranslated cases stay in Chinese (expected behavior of incremental i18n).
    expect(en.caseTitle(untranslated), '基础平滑折线图');
    expect(en.caseSummary(untranslated), 'smooth 插值曲线经过全部拐点且不过冲');
  });
}

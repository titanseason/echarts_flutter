import 'package:echarts_flutter_example/chart_case.dart';
import 'package:echarts_flutter_example/example_l10n.dart';
import 'package:echarts_flutter_example/official_auto_cases.dart';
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

  test(
      't / officialTitle / categoryLabel switch between Chinese and English and fall back to Chinese',
      () {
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

  test(
      'caseTitle / caseSummary use the optional English fields and fall back to Chinese by default',
      () {
    const ExampleL10n zh = ExampleL10n(Locale('zh'));
    const ExampleL10n en = ExampleL10n(Locale('en'));

    expect(zh.caseTitle(line), '基础折线图');
    expect(en.caseTitle(line), 'Basic Line Chart');
    expect(en.caseSummary(line), '7 categories, 1 line series, 7 points');

    // Untranslated cases stay in Chinese (expected behavior of incremental i18n).
    expect(en.caseTitle(untranslated), '基础平滑折线图');
    expect(en.caseSummary(untranslated), 'smooth 插值曲线经过全部拐点且不过冲');
  });

  test(
      'auto cases (EX- ids) resolve English title / summary / degradation note',
      () {
    const ExampleL10n zh = ExampleL10n(Locale('zh'));
    const ExampleL10n en = ExampleL10n(Locale('en'));
    const ChartCase auto = ChartCase(
      id: 'EX-area-pieces',
      title: '折线图区域高亮',
      priority: 'P2',
      summary: '官方 option 自动接入，按当前渲染子集对比。',
      degradationNote: '自动接入：数据与坐标可构型；markPoint/markLine/markArea 按子集渲染。',
    );

    // Title comes from the official table by id without the EX- prefix.
    expect(en.caseTitle(auto), 'Area Pieces');
    expect(zh.caseTitle(auto), '折线图区域高亮');
    // The single auto summary template is translated as a whole.
    expect(
      en.caseSummary(auto),
      'Official option, auto-onboarded; compared against the current '
      'rendering subset.',
    );
    expect(zh.caseSummary(auto), '官方 option 自动接入，按当前渲染子集对比。');
    // Degradation note translates via the exact-match template table.
    expect(
      en.degradationNote(auto),
      'Auto-onboarded: data and coordinates build; '
      'markPoint/markLine/markArea rendered per the subset.',
    );
    expect(zh.degradationNote(auto), auto.degradationNote);
  });

  test('auto-case fallbacks: titleEn wins, unknown EX- id / note stay Chinese',
      () {
    const ExampleL10n en = ExampleL10n(Locale('en'));
    const ChartCase withEn = ChartCase(
      id: 'EX-area-pieces',
      title: '折线图区域高亮',
      titleEn: 'Custom English Title',
      priority: 'P2',
      summary: '官方 option 自动接入，按当前渲染子集对比。',
      summaryEn: 'Custom English summary.',
      degradationNote: '自动接入：数据与坐标可构型；toolbox 未实现。',
      degradationNoteEn: 'Custom English note.',
    );
    expect(en.caseTitle(withEn), 'Custom English Title');
    expect(en.caseSummary(withEn), 'Custom English summary.');
    expect(en.degradationNote(withEn), 'Custom English note.');

    const ChartCase unknown = ChartCase(
      id: 'EX-not-a-real-example',
      title: '不存在的示例',
      priority: 'P2',
      summary: '自定义摘要',
      degradationNote: '自动接入：某种未收录的新模板。',
    );
    expect(en.caseTitle(unknown), '不存在的示例');
    expect(en.caseSummary(unknown), '自定义摘要');
    expect(en.degradationNote(unknown), '自动接入：某种未收录的新模板。');

    const ChartCase noNote = ChartCase(
      id: 'EX-area-pieces',
      title: '折线图区域高亮',
      priority: 'P2',
      summary: '官方 option 自动接入，按当前渲染子集对比。',
    );
    expect(en.degradationNote(noNote), isNull);
  });

  test('every generated auto case renders without Chinese in English mode', () {
    const ExampleL10n zh = ExampleL10n(Locale('zh'));
    const ExampleL10n en = ExampleL10n(Locale('en'));
    final RegExp cjk = RegExp(r'[\u4e00-\u9fff]');
    expect(kAutoCases, hasLength(65));
    for (final ChartCase item in kAutoCases) {
      expect(en.caseTitle(item), isNot(matches(cjk)), reason: item.id);
      expect(en.caseSummary(item), isNot(matches(cjk)), reason: item.id);
      expect(en.degradationNote(item), isNot(matches(cjk)), reason: item.id);
      // Chinese mode returns the generated originals untouched.
      expect(zh.caseTitle(item), item.title, reason: item.id);
      expect(zh.caseSummary(item), item.summary, reason: item.id);
      expect(zh.degradationNote(item), item.degradationNote, reason: item.id);
    }
  });
}

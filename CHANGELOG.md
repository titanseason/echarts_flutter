## 1.0.1

- README images now use absolute `raw.githubusercontent.com` URLs.
  pub.dev resolves relative README image paths against the published
  archive, and `.pubignore` keeps `assets/readme/` out of the archive,
  so the 1.0.0 page dropped every image. No code changes.

## 1.0.0

First stable release. No API changes since 0.1.1; this release collects
documentation and packaging updates:

- `LICENSE` is now the unmodified Apache License 2.0 text so pub.dev
  recognizes it; the Apache ECharts subcomponent notices moved to
  `THIRD_PARTY_NOTICES.md`.
- README gains a teaser chart grid and a per-family examples gallery
  (17 chart families), in English and Chinese.
- `SUPPORT.md` / `SUPPORT.zh-CN.md` merged into the READMEs and removed.
- README images are no longer shipped in the package (`.pubignore`);
  pub.dev serves them from the GitHub repository.

## 0.1.1

- Repository renamed to `titanseason/echarts_flutter`; homepage and repository links updated.
- README now points to the pub.dev install and the hosted ECharts gallery on GitHub Pages.
- Regenerated the offline coverage snapshots (`tools/coverage/manifest.json`, `tools/coverage/report.json`) in English.

## 0.1.0

- Initial release: Dart-native ECharts option subset renderer for Flutter.

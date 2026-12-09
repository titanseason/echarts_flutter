# echarts_flutter example gallery

A Flutter web / desktop / mobile gallery for `echarts_flutter`.

The home page mirrors the official Apache ECharts example catalog (365 entries,
same order and thumbnails) and shows the current support level for each entry:
**66 full / 66 degraded / 233 unsupported**. The detail page compares the
Flutter rendering with the ECharts rendering (live iframe on Web, static
screenshot elsewhere).

- **Full support** (green): a local comparison case exists and the option is the
  official one.
- **Degraded support** (blue): the chart renders, but some styles or
  interactions are not covered.
- **Unsupported** (red): only the official preview and link are shown.

## Run

```bash
flutter pub get
flutter run -d chrome     # or macos / a connected device
flutter analyze
flutter test
```

## Live comparison

On Web, the ECharts side loads a same-origin iframe (`web/echarts_host.html`)
that renders the same option with `echarts@6.1.0`. If the iframe fails or times
out, it falls back to the committed light/dark screenshot.

This live view is only a gallery comparison feature. It is **not** the package
rendering path; `echarts_flutter` itself is Dart/Flutter-only.

## Assets

- `assets/options/` — option fixtures used by local cases.
- `assets/echarts/` — 800×520 light/dark screenshots generated from the same
  fixtures.
- `assets/official/` — official ECharts example metadata and options.

Screenshots and official examples are derived from Apache ECharts and retain
their Apache-2.0 license. See `../THIRD_PARTY_NOTICES.md`.

## Coverage pipeline

The official option scan and coverage artifacts live under `tools/coverage/`.
See `../tools/coverage/README.md` for how the catalog is converted and checked.

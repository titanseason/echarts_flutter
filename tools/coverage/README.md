# 官方示例覆盖率流水线（C1）

把官方 option 源码变成**可复核**的覆盖数据：转换 → 试构型 → 验证 → 自动接入 → 截图契约。

```
example/assets/official/options/*.js
  → tools/scan_official_coverage.mjs        Node vm 沙箱转 JSON（离线）
  → example/test/tools/coverage_scan_test.dart
                                            真实渲染器逐条 buildable / verified
  → tools/coverage/report.json              提交到 git
  → tools/gen_auto_cases.mjs                只接入 verified 且未手写映射的 id
  → tools/gen_echarts_screenshots.mjs       800x520 浅/暗截图 + manifest
  → example/test/tools/coverage_guard_test.dart
                                            CI 契约测试（不跑 Chrome / 网络）
```

## 文件

| 路径 | 是否提交 | 说明 |
|---|---|---|
| `tools/coverage/manifest.json` | 是 | 329 个唯一 id 的转换结论：`converted` / `blocked` / `stripped` / `captureMode` / `optionHash` |
| `tools/coverage/report.json` | 是 | 每条唯一 id + 365 条目录 entry 的 `buildable` / `verified` / `reason` / `gaps` / 交互 handler 计数 |
| `tools/coverage/options/<id>.json` | 否 | 沙箱转换结果；体积大，按需生成（已 gitignore） |
| `tools/coverage/cache/<id>-<key>.json` | 否 | 扫描结果缓存；key = 官方源码字节 + 分类 + scanner 内容指纹 + vm timeout（已 gitignore） |
| `example/lib/official_auto_cases.dart` | 是 | 从 verified 结果生成；手写用例不覆盖 |
| `example/assets/options/EX-<id>.json` | 是 | 自动用例 fixture |
| `example/assets/echarts/EX-<id>{,_dark}.png` | 是 | 800×520 截图 |
| `example/assets/echarts/manifest.json` | 是 | 每个 case 的 option FNV-1a hash、浅/暗文件与尺寸 |

## 命令

```bash
# 1. 官方 option → JSON（离线，不访问网络；输出 options/ 到 gitignore）
#    默认复用 tools/coverage/cache；--no-cache 强制全量 vm 扫描。
node tools/scan_official_coverage.mjs

# 2. 试构型 + 验证，写 tools/coverage/report.json；连扫两次断言字节一致
cd example && flutter test test/tools/coverage_scan_test.dart && cd ..

# 3. 生成 official_auto_cases.dart + fixture，删除失效的 EX-*（只保留 verified）
node tools/gen_auto_cases.mjs

# 4. 生成 800x520 浅/暗截图，校验非空白，原子替换，清理孤儿
cd tools && node gen_echarts_screenshots.mjs --prune && cd ..

# 5. CI 契约：每个 verified 都有 ChartCase + fixture + 两套截图 + hash 匹配
tools/check_coverage.sh

# 6. 可选离线审计：扫描到 RUNNER_TEMP，diff 已提交的 manifest/report/自动用例
tools/check_coverage.sh --scan

# 6b. 跳过缓存的全量审计（用于确认缓存没有掩盖源码变化）
tools/check_coverage.sh --scan --no-cache
```

扫描缓存以「官方源码内容 + 分类 + scanner 源码指纹 + vm timeout」为 key，命中时不执行 vm；源码或 timeout 任何变化都会 miss。CI 用 `actions/cache` 恢复 `tools/coverage/cache`，key 由 `tools/scan_official_coverage.mjs`、`examples.json` 和全部官方 option 源码的 `hashFiles` 计算。

第 2 步在没有 `tools/coverage/options/` 时会自动 skip，所以普通 `cd example && flutter test` 不依赖本地扫描产物；CI 的契约测试只读已提交的 report 和截图 manifest，不跑 Chrome / 网络。

截图脚本支持：

```bash
node gen_echarts_screenshots.mjs --only LINE-01,BAR-01   # 只重生成指定 case
node gen_echarts_screenshots.mjs --prune                 # 删除没有 fixture 的 PNG
```

## 报告口径

- `excluded`：分类为 3D / GL / 地图 / geo 的 id，永久排除。按「任一 entry 属于排除分类」算，共 **66 个唯一 id**。另有 4 个范围内分类的源码使用 geo / registerMap，不进入自动接入，也不改变 66 这个分类排除计数：`watermark` 为 `blocked:content`，`custom-wind`、`geo-svg-custom-effect`、`matrix-mini-bar-geo` 为 `blocked:data`。
- `captureMode`：`option`（顶层赋值）或 `setOption`（恰好一次 `myChart.setOption`）。多次 setOption / 定时器 = `blocked:dynamic`。
- `blocked`：
  - `data`：`$.get` / `$.getJSON` / `$.when` / XHR / fetch 等远程数据。**不 stub、不造假数据**。
  - `library`：ecStat / d3 / Leaflet 等运行时库。
  - `dynamic`：setTimeout / setInterval / rAF / 多次 setOption。
  - `content`：timeline / geo / graphic 主内容、dataset.transform、空/全零数据、超大 option，以及数组 / typed array / 静态声明数据点超过确定性上限。
  - `function`：剥离了数据/几何相关函数（如 `symbolSize`），可 buildable 但不可 verified。
  - `parse`：执行失败、非有限数值（NaN/Infinity）。
- `buildable`：`chartUnsupportedReason(option) == null`，当前渲染器能解析 + 构型。
- `verified`：buildable + 捕获完整 + seriesCount > 0 + 有非零数据 + 无 data/geometry 函数剥离 + 无 timeline/geo/graphic 主内容 + 无 transform。只有 verified 才能自动接入。
- `gaps`：渲染器已知会静默忽略、但 option 仍然完整的字段（如 `visualMap.inRange.symbolSize`、`xAxis.breaks`、分段 visualMap 点击筛选、calendar 连续型 visualMap 控制器）。这些条目仍可接入，但必须写进降级说明；`verified` 不表示逐字段等价。
- 自动用例默认 `CatalogSupport.degraded`；显式列入 `UNSUPPORTED_IDS`（当前仅 `gauge-car`）的条目发为 `CatalogSupport.unsupported`。`verified` 只代表「够做对比」，不代表完整消费官方 option。手写用例的 `full` 不会被自动用例覆盖，自动用例也不会覆盖任何手写用例的 official id。
- 自动用例的 `degradationNote` 由 option 特征生成：toolbox / graphic 覆盖层 / axisPointer.cross / brush / markPoint·markLine·markArea / report `gaps` / 点击交互 / 被剥离的 formatter path。每一条已知缺口都逐条列出；没有任何已知缺口时写「未检测到已知未支持项（样式/交互未逐项人工核对）」，明确表示没有未列出的缺口，不再用「未列出的样式/交互未逐项核对」这类易被误读为仍有隐藏缺口的泛化文案。

## 当前快照（2026-11-09，确定性扫描 + 缓存后）

| 指标 | 数值 |
|---|---:|
| 官方目录 entry | 365 |
| 唯一官方 id | 329 |
| 排除唯一 id | 66 |
| 排除 entry | 71 |
| 范围内 entry（manifest `inScopeEntries`，按分类计、未按 ID 去重） | 299 |
| 范围内 entry（catalog 非 excluded，按 ID 排除后，与 report 一致） | 294 |
| 范围内唯一 id（按 ID 排除后） | 263 |
| 有范围内分类的唯一 id | 268（5 个 id 同时出现在范围内/排除分类，按 ID 排除） |
| 转换成功唯一 id | 169 |
| buildable 唯一 id | 124 |
| verified 唯一 id | 118 |
| 自动接入用例 | 65 |
| 本地用例 | 136（24 折线 + 47 非折线 + 65 自动） |
| 目录可对比 | **132**（66 完整 + 66 降级） |

> `294` / `299` 是两套口径：`294` = **catalog 非 excluded** entry 数（按 ID 排除后，与 `report.json` 一致）；`299` = `manifest.inScopeEntries`，按分类计且未去重（5 个 id 同时出现在范围内 / 排除分类）。不要混用。
>
> `report.json` 的 `summary.catalog.verified` 是 **option 级**计数（129）；目录实际可对比数还包含手写用例覆盖的降级项，所以契约测试/目录口径是 **132**。两者不要混用。

与旧口径的差异：

- 旧基线（b8bd2f0）：**20 完整 + 100 降级 = 120 条可对比**，245 条未接入，本地 123 条用例。
- 这 120 条包含 **24 条 entry / 20 个自动用例**，在新契约下不合格：14 条动态/定时器、3 条 `symbolSize` 几何函数、1 条 transform、1 条 timer 数据、1 条 graphic 主内容。清理后基线为 **96 条**。
- C1 新增 **12 个 verified 自动 id / 15 条 catalog entry**，所以 verified 可对比从 96 → **111（+15）**。
- C2 新增 8 条目录 entry：boxplot 2 条手写（dataset.transform 预计算）、pictorialBar 4 条（2 手写 + 2 自动）、themeRiver 2 条手写；catalog verified 109 → 115。
- C3 新增 11 条目录 entry：parallel 2 条手写、matrix 5 条（2 手写 + 3 自动）、chord 4 条（2 手写 + 2 自动）；catalog verified 115 → 126。
- 支持度产品化（2026-11-09）：目录标签改为按真实功能缺口判定，自动用例在「未检测到已知未支持项」时提升为 full（+14），本地变体不再因 `isVariant` 默认降级（+14）；`full` 从 **21 → 66**、`degraded` 从 **111 → 66**，可对比总数仍 **132**。`PIE-01` 仍因 `emphasis.itemStyle.shadow*` 未实现保持 degraded。
- `gauge-car` 由 degraded 改为显式不支持：目录可对比 **133 → 132**（degraded -1、unsupported +1）；此后产品化只调整 full / degraded 拆分，132 不变。
- 本地用例从 123 → 115：删除 20 条不合格自动用例（24 条目录 entry），增加 12 条 verified 自动用例（15 条目录 entry）；后续自动接入扩到 65 条，当前本地用例 **136**。

## 确定性

- 每个 id 用独立 FNV-1a seed 的 mulberry32 替换 `Math.random`。
- `new Date()` 冻结在 `2026-01-01T00:00:00Z`，进程时区 UTC，`toLocaleTimeString` 固定。
- 浮点数在写 JSON / 计算 hash 前统一量化到 14 位**有效数字**（整数保持；超出安全整数范围的整数同样走有效数字量化），大幅降低 `Math.sin` / `Math.cos` 在不同 V8 版本上的末位差异；`-0` 归一为 `0`，NaN / Infinity 统一按 `parse` 拒绝。**不是数学保证**：已知 `line-function` 的生成数据在 macOS 与 Linux 上会落在 14 位的舍入边界两侧（详见「已知限制」）。
- 大数据量用确定性上限拦截，不以运行时长分类：静态声明的 `dataCount >= 100000` 直接 `content`；沙箱内数组 / typed array 超过 100000 项、option 节点超过 300000 个也在执行中确定性命中。**vm timeout（默认 30s）只是未知病理源码的兜底**，静态预检（`preflightLargeData`）与沙箱内分配 guard 才是确定性分类依据；分类结果不得依赖机器速度（`COVERAGE_VM_TIMEOUT_MS` 可调整兜底值）。
- 不执行定时器；每个 case 新建 vm context；ID 按 code unit 排序。
- 官方日历示例的 `calendar.dayLabel` / `monthLabel` 在源码里不写 `nameMap`，官网靠 ZH locale 渲染；扫描器**不再**注入 `nameMap`，截图生成器用 `echarts.init(..., { locale: 'ZH' })` 显式模拟官网 zh 站点。fixture 保持官方原版，Flutter 端由 `EChartsChart.locale` 决定（库缺省仍是英文）。
- manifest / report / 截图 manifest 原子写入；扫描器连跑两次、Dart 报告连扫两次都要求字节一致。
- 扫描结果缓存以源码字节 + 分类 + scanner 内容指纹 + vm timeout 为 key；缓存命中时仍会校验 optionText 的 FNV-1a hash，损坏条目按 miss 处理。缓存只能跳过重复计算，不能掩盖源码或 timeout 变化。
- 截图使用同一份 option JSON；manifest 记录 option hash，fixture 变更但截图未重生成会被契约测试发现。

## 已知限制

- 47 个 id 依赖远程数据，47 个被标记 `blocked:data`，不接入；要支持必须先 vendor 真实数据并校验 hash。
- 7 个 id 依赖 ecStat/d3，标记 `blocked:library`。
- 24 个 id 使用定时器/动态更新，首帧不能代表完整图表，标记 `blocked:dynamic`。
- 15 个 id 主内容依赖 timeline / geo / graphic / transform / 全零或超大 option，标记 `blocked:content`；其中 `bar-large` / `candlestick-large` / `scatter-large` 由确定性数据量上限拦截，不依赖机器速度。
- 19 个 id 剥离了数据/几何函数，标记 `blocked:function`；其中 5 个 scatter/bubble 的 `symbolSize` 能 buildable 但不 verified，没有伪造固定尺寸，其余连构型都失败。
- 1 个 id 含 NaN（`intraday-breaks-1`），统一按 `blocked:parse` 拒绝，不伪造空值。
- 3D / GL / 地图 / geo 永久排除，不进入目标。
- pie 富文本标签在显式宽度约束（`overflow:'truncate'`、`alignTo`、`edgeDistance` / `bleedMargin`、`label.width`）下按 token 逐行截断并补省略号；没有任何显式约束的缺省饼图仍保留全文（历史行为，与 ECharts 缺省 `overflow:'truncate'` 的差异）。
- 截图非空白检查是 0.2% 非背景像素阈值；它只能拦住完全空白，拦不住「画了但语义错」——后者由逐字段手写用例 + golden 负责。
- **跨平台扫描漂移**：`line-function` 的 `Math.sin` 生成数据在 macOS 与 Linux 上相差约 1 ULP，14 位量化后仍会落到舍入边界两侧（macOS `fnv1a32:d1201dab`，Linux 基线 `fnv1a32:20f3eed6`）。已提交的 manifest / fixture / 截图基线按 Linux 生成；在 macOS 上跑 `tools/check_coverage.sh --scan` 只会在这一条上失败。本地两次干净缓存 + 一次缓存命中的输出彼此逐字一致，属于平台库差异，不是缓存或扫描器不确定。根治需要跨平台确定性三角函数实现。

# Puro 石墨灰配色修改计划

**已采用石墨灰作为默认主题。** 同时交付浅色与深色模式。以本文的 sRGB 色值为准，保持现有 SwiftUI 布局、字号、圆角、阴影、动画和交互。

首页应先看到净资产数字，再看到涨跌。五类资产用灰阶区分，红绿用于涨跌、收支和状态提示。保留分类名称、金额正负号和负债的减号图标。

## 一、实施范围与默认行为

已确认的视觉范围覆盖净资产首页、资产分配、投资、净资产走势及记一笔。其余页面沿用同一套语义色。以下是预览未规定的兼容策略，建议按此实施。

- 首次安装、未保存主题或读到未知值时，**默认使用石墨灰**。在「设置 → 外观与主题」中把它放在首位。保留「跟随系统 / 浅色 / 深色」和涨跌颜色两个独立设置。
- **保留用户已选的强调色**。沿用 `puro.accentTheme` 及原有五个存储值。已选其他强调色的用户继续在操作控件和趋势线看到该颜色，可手动切回石墨灰。全局中性色和资产分类灰阶对所有主题生效。
- 保留应用图标、机构品牌色、已有账户和分组颜色。**无需迁移 SwiftData**、重写偏好或修改 CSV 格式。保留现有汇率、动态字体、隐私遮罩和账本逻辑。

## 二、配色表

### 2.1 界面语义色

在 [Theme.swift](../Puro/DesignSystem/Theme.swift) 复用 `Color(light:dark:)`。下表中的 `appOnAccent` 是建议新增的环境值，表示实心强调色按钮上的文字和图标颜色。

| 用途 | 对应属性 | 浅色 | 深色 |
| --- | --- | --- | --- |
| 页面、导航栏、弹窗底色 | `appBackground` | `#F4F4F4` | `#121314` |
| 卡片、抽屉、分段选中项 | `appCard` | `#FFFFFF` | `#212224` |
| 输入框、键盘、分段底板 | `appElevated` | `#E8E9EA` | `#2E3033` |
| 分隔线、图表网格基色 | `appStroke` | `#D9DBDC` | `#393A3D` |
| 标题、净资产、金额 | `appPrimaryText` | `#1B1C1E` | `#F4F4F4` |
| 次要说明、账户信息 | `appSecondaryText` | `#54575A` | `#BDBFC2` |
| 辅助图标、弱提示 | `appTertiaryText` | `#6A6D70` | `#A0A1A3` |
| 石墨灰主按钮、链接、趋势线 | `appAccent` | `#252628` | `#E5E5E6` |
| 石墨灰实心按钮前景 | `appOnAccent` | `#FFFFFF` | `#1B1C1E` |
| 绿色 | `appPositive` | `#26634F` | `#8AD1AE` |
| 红色 | `appNegative` | `#9D3C41` | `#E49A9D` |

**叠色规则**

- `ChangeChip` 用实际涨跌色作文字，同色 **14% 不透明度**作底。先按涨跌设置取色，再生成背景。记一笔的账户图标底也沿用强调色的 14%。
- 走势周期选中项用强调色文字和同色 **16%** 底。未选中项用次文字和控件底色。现有 `appSelection` 只有定义，清理旧蓝色常量，避免与分段控件的卡片色选中态混用。
- 保留卡片 5% 黑色阴影、抽屉 8% 黑色阴影和完全展开时 24% 黑色蒙层。保留系统材质与原生禁用态。

### 2.2 五类资产

每类分别提供细色条、分配图底色和图内前景。首页卡片的 4 pt 竖条与抽屉的 6 pt 占比条共用细色条。图内名称、占比、金额均用最后一列，明暗模式相同。

| 顺序与类别 | 浅色色条 | 深色色条 | 浅色图块 | 深色图块 | 图内文字 |
| --- | --- | --- | --- | --- | --- |
| 1 投资 `investment` | `#27292C` | `#E0E1E2` | `#343638` | `#424447` | `#FFFFFF` |
| 2 流动资金 `liquid` | `#6E7379` | `#A4A7AA` | `#969B9F` | `#979A9C` | `#14191E` |
| 3 固定资产 `fixed` | `#929598` | `#83878B` | `#C1C4C6` | `#B7BABC` | `#14191E` |
| 4 应收款 `receivable` | `#808184` | `#C4C5C6` | `#E1E2E2` | `#D6D7D7` | `#14191E` |
| 5 负债 `liability` | `#515254` | `#959594` | `#606266` | `#595B5D` | `#FFFFFF` |

- **细色条使用 100% 不透明度**。浅色模式下，固定资产色条 `#929598` 与白卡的对比度约为 3.01∶1，再降低不透明度可能低于 3∶1。
- **总资产**按类别固定映射。缺少某一类时，其余类别仍取各自的颜色。负债用灰底白字，保留负债标识。
- **投资组合**沿用余额降序，按上表顺序循环使用五组图块与文字配对。第六项复用第一组。保持原有金额、占比口径、面积算法及点击目标。

## 三、实施顺序

### 1. 分开主题、分类和存储用色

当前 [Enums.swift](../Puro/Models/Enums.swift) 的 `AccentTheme` 同时用于主题选择、资产分类和数据写入。先消除下面的依赖，再增加主题选项，避免第六个主题改变已有顺序。

- [x] 在设计系统集中定义五组分类颜色，例如 `AssetColors` 包含 `stripe`、`tile`、`onTile`。按 `AssetCategory` 取值，另提供投资组合按序取值的入口。保留类别的持久化名称和顺序。
- [x] [AllocationView.swift](../Puro/Features/Overview/AllocationView.swift) 的两种模式都传递图块与文字色。[TreemapView.swift](../Puro/DesignSystem/Components/TreemapView.swift) 的 `TreemapEntry` 移除对 `AccentTheme` 的依赖，替换仅 `.iris` 用白字的判断。保持 `TreemapLayout` 不变。
- [x] [GroupsView.swift](../Puro/Features/Settings/GroupsView.swift) 新建分组沿用独立的原五色顺序。[AccountEditorView.swift](../Puro/Features/Accounts/AccountEditorView.swift) 和 [CSVService.swift](../Puro/Services/CSVService.swift) 提取共享的固定品牌色回退值。按上表类别顺序保留原值 `#556DEA`、`#FD8D6A`、`#E6DAAE`、`#F4F5EB`、`#A99E8E`。禁止用当前显示模式解析出的灰色写库。
- [x] 核对 `AddInvestmentView`、`AssetGroup` 中的 `#556DEA` 用途。数据默认值保持原样。保留 `InstitutionCatalog` 和 `PreviewSeeder` 的原始颜色，后者还用于 `LegacyDemoCleanup` 匹配历史演示记录。

### 2. 接入动态颜色与偏好

- [x] 按表 2.1 更新 `Theme.swift`。在 `AccentTheme` 增加 `.graphite`，存储值 `graphite`，显示名「石墨灰」。主题样本、强调色和实心按钮前景都随明暗模式变化。旧主题保留 `purple / orange / green / blue / pink` 原值和各自的按钮配对。
- [x] 统一 [ContentView.swift](../Puro/ContentView.swift)、[SettingsView.swift](../Puro/Features/Settings/SettingsView.swift) 与 `AppAccentKey` 的默认值。根视图同时注入 `appAccent`、`appOnAccent` 并设置 `.tint`。确保导航、弹窗、隐私遮罩和单独的 `#Preview` 取到相同配对。审查预览中强制注入的 `.iris`。
- [x] 设置页只用主题列表展示可选强调色。图标底色与图标前景成对设置，移除各行写死的蓝、橙、褐色。保留选中勾、读屏选中状态和旧主题切换能力。

### 3. 逐屏替换和复查

以下文件均位于 `Puro/` 下，可按文件名定位。优先处理深色模式的浅灰按钮，避免白字或白色图标消失。

| 页面与文件 | 修改点与检查项 |
| --- | --- |
| 首页与抽屉 · `HomeOverviewView`、`Chrome`、`AllocationTriggerBar` | 加号用强调色底和配对前景。分类竖条与 `allocationSegments` 取同一色条。保留负债减号、空账本入口、拖动及安全区行为。 |
| 投资与走势 · `InvestmentView`、`InvestmentDetailView`、`SparklineView`、`TrendAndReportView` | 净资产折线和选中点用强调色。持仓走势线、涨跌胶囊和投资收益沿用 `ChangePalette.tint`。图表网格、坐标、提示浮层使用全局语义色。 |
| 记一笔与隐私锁 · `QuickActionSheet`、`CustomKeypadView`、`PrivacyOverlayView` | 更新余额和转账主按钮、解锁文字及加载圈均匹配按钮底色。键盘、备注框、光标按表 2.1。 |
| 资产明细与账户 · `LiquidAssetsView`、`GenericCategoryView`、`AccountEditorView`、`AddInvestmentView`、`InvestmentAccountsView`、`InstitutionPickerView` | 搜索、新建、更新余额、标的类型标签等移除旧主题硬编码。保留真实机构标识颜色。浅底图标用强调色前景，实心按钮用配对前景。 |
| 设置与自动记账 · `SettingsView`、`Chrome.swift` 中的 `SettingsRow`、`GroupsView`、`RecurringRulesView`、`RecurringRuleEditorView` | 检查图标、开关、分组新增按钮、规则图标及补记按钮。分别验证有到期规则、无到期规则和禁用状态。无到期时若沿用次文字色作底，前景也需跟随明暗切换。 |

**保留现有的涨跌规则。** 沿用 `ChangePalette.tint` 的调用范围，零值按上涨处理。切换红涨绿跌时，首页、持仓、区间涨跌和投资收益同步反转。本月净流入、较上次余额差额、规则收支及成功或错误信息保持原有语义。删除操作继续使用系统破坏性操作样式。

## 四、验收清单

- [ ] **对照画面**。使用 `PreviewSeeder.previewContainer()`、人民币、标准字号、金额可见、绿涨红跌。首页净资产应为 `¥428,650`，涨幅为 `+¥1,580 (+0.37%)`。同一数据分别截取首页、展开的总资产分配、投资列表、3M 走势和更新余额，共 10 张明暗截图。若附有前期对照 PDF，按每页「石墨灰」列核对。
- [ ] **深色重点**。主按钮浅灰底配深色前景。资产分配的投资、负债用白字，其余三类用深字。抽屉与独立分配页颜色一致。检查缺少类别、六个及以上持仓、无数据三种情况。
- [ ] **设置与兼容**。验证全新安装、五种旧值、未知值、主动选择石墨灰和重启恢复。浅色、深色、跟随系统均可切换，涨跌设置可独立反转。切换主题前后已有账户和分组颜色字段不变，新建、编辑与 CSV 导入不受当前外观影响。
- [ ] **可读性**。按实际合成底色核算，常规文字、图块标签、涨跌胶囊文字与主按钮文字至少 4.5∶1，分类色条与卡片至少 3∶1。检查正负号、分类名和选中勾在灰阶下仍可辨认。
- [ ] **回归**。检查真实空账本、小屏 iPhone、iPad、特大字号、隐藏金额、外币显示与隐私锁。保持金额格式和布局行为，勿将示例数据写入正式账本。
- [ ] **测试与交付**。建议在 `PuroTests` 增加配色测试，覆盖明暗色值、图块前景配对、分类映射、持仓轮换和旧主题解码。在装有 Xcode 和 iOS 18+ 模拟器的 Mac 上运行 `bash Scripts/test-ios.sh`，随实现提交测试结果与对照截图。

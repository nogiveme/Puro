# Puro

个人净资产与资产配置 App，iPhone / iPad，iOS 18+。SwiftUI + SwiftData + Swift Charts，Swift 6 严格并发。界面设计概念来自 "Percento"。

- Bundle ID：`com.hanwei.puro`
- 当前版本：v1.3（Phase 4）
- 首次启动会注入与设计稿一致的 ¥428,650 演示数据（删除 App 可重置）

## 当前进度

| Phase | 内容 | 状态 |
| --- | --- | --- |
| 1 | 数据模型 + 设计系统 + 8 屏明暗 UI 复刻 + 演示数据 | ✅ 已完成 |
| 2 | 账户新建/编辑/归档、自动记账补记、26 个单元测试 | ✅ 已完成 |
| 3 | 腾讯 A股/ETF + 东财 5 日 K 线 + 天天基金估值、下拉刷新 | ✅ 已完成 |
| 4 | CSV 导入导出、分组/规则管理、涨跌颜色、设置中心闭环 | ✅ 已完成 |
| 5 | Face ID、iCloud 同步、后台刷新、entitlements | ⏳ 待开始 |

已实现的页面：首页净资产、资产分配色块图、流动资金、投资列表、持仓详情、固定资产/应收款/负债通用页、净资产走势与月报、更新余额/转账弹窗、设置中心、账户编辑表单、自定义分组管理、自动记账规则增删改与手动补记。首页与投资页支持下拉刷新真实行情；设置里可切换绿涨红跌/红涨绿跌，并通过系统分享导出 CSV、从文件 App 导入 CSV。

### 行情数据源（免 Key）

- 腾讯 `qt.gtimg.cn`：A 股/ETF 实时价格与涨跌幅（GB18030 解码）
- 东财 `push2his.eastmoney.com`：5 日 K 线；不可达时自动回退腾讯 `ifzq.gtimg.cn` K 线
- 天天基金 `fundgz.1234567.com.cn`：场外基金估值；不可用时回退东财基金净值历史
- 刷新后按“现价 × 份额”更新持仓市值并刷新今日快照；解析失败不会中断其他标的

## 工程结构

```text
Puro/
├── PuroApp.swift                 # SwiftData 容器 + 首启演示数据
├── ContentView.swift             # NavigationStack、路由、快捷弹窗
├── Core/                         # AppRouter、Route、容器工厂、金额格式化、CSV 编解码
├── Models/                       # @Model：账户、流水、快照、分组、规则 + PreviewSeeder
├── Services/                     # LedgerEngine、SnapshotService、RecurringEngine、QuoteService/QuoteStore、CSVService
├── DesignSystem/                 # Theme 明暗色 token + 比例色带/走势线/键盘/Treemap
└── Features/                     # Overview / CategoryDetail / Analytics / QuickAction / Accounts / Settings

PuroTests/
├── PuroTests.swift               # bundle id、最低系统版本、根视图冒烟测试
├── SeedDataTests.swift           # 演示数据净值/分类/快照锚点、格式化、Treemap 面积守恒
├── LedgerEngineTests.swift       # 余额更新、复式转账净值不变、余额不足、归档与历史快照、行情写回
├── SnapshotServiceTests.swift    # 同日幂等、断档补全、区间筛选
├── RecurringEngineTests.swift    # 到期补记、跨期补记、停用/未来规则跳过
├── QuoteParserTests.swift        # 腾讯 GBK 报码、东财/腾讯 K 线、基金估值与净值历史、异常报文
└── CSVServiceTests.swift         # BOM/CRLF/引号转义、表头校验、导入落库与快照、异常行跳过
```

工程使用 Xcode 文件系统同步组：**新增 `.swift` 直接放进 `Puro/` 或 `PuroTests/` 即可，不要手动改 `project.pbxproj`**。

## 在 Windows 上开发

安装 [Git for Windows](https://git-scm.com/download/win) 和任意编辑器，克隆仓库后直接改代码。Windows 无法编译 SwiftUI 或运行 iOS 模拟器，编译与测试交给云端。

```powershell
git clone https://github.com/nogiveme/Puro.git
cd Puro
code .
```

编辑后提交并推送：

```powershell
git status
git add Puro PuroTests
git diff --cached
git commit -m "Add asset overview screen"
git push origin main
```

每个分支 push、PR 或手动触发都会运行 [GitHub Actions](https://github.com/nogiveme/Puro/actions/workflows/ios.yml)：在 macOS 上选择最新的 iOS 18+ iPhone 模拟器并执行 `xcodebuild test`。纯文档提交可以加 `[skip ci]` 跳过。

## 在 Mac 上本地验证

装有 Xcode 的 Mac 可以直接跑：

```bash
bash Scripts/test-ios.sh
```

或打开 `Puro.xcodeproj`，选择 Puro scheme，按 Command-U。

## Apple 分发配置（只需一次）

1. 用付费 [Apple Developer Program](https://developer.apple.com/programs/) 账号登录 Xcode，打开 `Puro.xcodeproj`，选择共享的 Puro scheme。
2. Signing & Capabilities 里为 Puro 和 PuroTests 选择团队，保持自动签名；确认 `com.hanwei.puro` 这个 App ID 可用。把工程设置提交到 main。
3. 在 Xcode 里 Product → Xcode Cloud → Create Workflow，授权 nogiveme/Puro，为 `com.hanwei.puro` 选择或创建 App Store 记录。
4. 配置 iOS Archive 动作 + TestFlight 分发；删除默认的 Branch Changes 触发器以节省额度；Tag Changes 选择以 `build-` 开头的 tag。
5. 在 TestFlight 建内部测试组并加入自己，处理出口合规问题；后续构建加 TestFlight Internal Testing post-action。
6. 手机安装 TestFlight，接受邀请，安装 Puro 验证启动。

参考：[配置首个 Xcode Cloud workflow](https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow)、[启动条件](https://developer.apple.com/documentation/xcode/configuring-start-conditions)。

## 把已验证的提交发到 TestFlight

等 GitHub 上目标提交的检查变绿，确认 commit 一致后打 tag：

```powershell
git switch main
git pull --ff-only
git log -1 --oneline
git tag build-1
git push origin build-1
```

GitHub Actions 只做模拟器验证，从不上传 Apple；tag 会触发 Xcode Cloud 打包，在 App Store Connect → Xcode Cloud 里查看进度。

## 安全约定

仓库是公开的：不要提交签名证书、provisioning profile、密码、API token。Phase 1～4 仅使用本地 SwiftData 与免 Key 公开接口；需要 iCloud / App Groups / Face ID 权限的配置统一在 Phase 5 收口。

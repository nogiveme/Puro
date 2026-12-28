# Puro

个人净资产与资产配置 App，iPhone / iPad，iOS 18+。SwiftUI + SwiftData + Swift Charts，Swift 6 严格并发。界面设计概念来自 "Percento"。

- Bundle ID：`com.hanwei.puro`
- 当前版本：v1.6（build-8 设计稿对齐）
- 首次启动使用空账本，旧版可识别的演示记录在升级时自动清理。示例数据仅用于预览与测试。

## 当前进度

| Phase | 内容 | 状态 |
| --- | --- | --- |
| 1 | 数据模型 + 设计系统 + 8 屏明暗 UI 复刻 + 演示数据 | ✅ 已完成 |
| 2 | 账户新建/编辑/归档、自动记账补记 | ✅ 已完成 |
| 3 | 腾讯 A股/ETF + 东财 5 日 K 线 + 天天基金估值、下拉刷新 | ✅ 已完成 |
| 4 | CSV 导入、分组/规则管理、涨跌颜色、设置中心闭环 | ✅ 已完成 |
| 5 | Face ID 隐私锁、后台模糊、iCloud/App Groups 容器（含本地回退） | ✅ 已完成* |

已实现的页面：首页净资产、资产分配色块图、流动资金、投资列表、持仓详情、固定资产/应收款/负债通用页、净资产走势与月报、更新余额/转账弹窗、设置中心、账户编辑表单、自定义分组管理、自动记账规则增删改与手动补记。首页与投资页支持下拉刷新真实行情；涨跌颜色默认红涨绿跌，可在设置里切换。设置中的「导入 CSV」可从文件 App 选择文件。开启隐私锁后，退到后台/重新进入会用高斯模糊遮住资产数据并要求 Face ID 解锁。

> \* Phase 5 的 Face ID 与 iCloud 共享容器依赖签名能力，需要按下面「一次性配置」在 Mac 上完成。

### iOS 18 智能识别（首版开发中）

- 在首页点取景框，选付款详情或持仓截图。也可先在「设置双击背面记账」开启快捷指令暂存，在「快捷指令」里依次添加「截屏」和 Puro 的「识别记账截图」，再到「设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下」选中该指令。
- 识别在本机进行。Puro 不保留原图，未确认的字段草稿保留 24 小时。快捷指令只存草稿，核对账户变化并确认后才入账。微信和支付宝是支付渠道，付款账户另选。组合支付暂只记消费总额。
- 持仓支持合并同一账户的多张沪深 A 股或场内 ETF 截图。请核对证券代码、数量、成本、券商现金和已有总额。缺成本的持仓只计市值。

SwiftUI、快捷指令、SwiftData 迁移和真机 OCR 待在 Apple 环境验证。

### 交互与设计稿对齐

- **首页**右上角是设置按钮。点击分类卡片进入明细后可添加账户，在「投资 → 新增持仓」菜单可搜索标的或手动录入持仓。点击或拖动底部抽屉查看占比与分配图。
- **外观与主题**默认采用[石墨灰](Puro/DesignSystem/Theme.swift)，升级后保留已选强调色。首页色条和资产分配图共用[分类配色](Puro/DesignSystem/AssetColors.swift)，涨跌配色可独立切换。
- **字体大小** 在「设置 → 字体大小」中选择跟随系统、小、标准、大或特大。文字和金额统一使用[语义样式](Puro/DesignSystem/Typography.swift)，设置项和当前值在空间不足时分行显示。开发时运行 `python3 Scripts/check-typography.py` 检查字号规范。
- **主币种**默认人民币，另可选择美元、港币、欧元、日元、英镑、新加坡元、澳元、加元、韩元、瑞士法郎和新台币。设置中按英文缩写和旗帜选择币种，读屏时保留中文名称。当前资产与历史走势使用同一份参考汇率。金额录入、记账规则、持仓计价和 CSV 始终以人民币为准，录入时可预览折算结果。
- **投资页** 左上方胶囊用于切换账户，默认显示全部账户。持仓列表下方提供新增持仓、管理分组和管理投资账户。空间不足时先隐藏迷你走势图，再将金额移到标的名称下方。持仓详情右上角的编辑按钮可修改所属账户和分组。
- **添加投资标的**：独立 sheet，顶部选择所属账户，输入代码/名称即时搜索；结果展示代码、名称、类型与现价，点 + 添加后自动打开持仓编辑填写份额与成本。搜索按关键词磁盘缓存 7 天并做 250ms 去抖。
- **机构选择**支持搜索和自定义。七家银行和三家支付机构使用[本地品牌图标](docs/institution-icons.md)，无需联网加载。
- **银行卡识别**在设备上匹配卡面，用户核对后选用。模型、索引验证与发布步骤见[银行卡识别与卡库发布](docs/card-art-ppshitu-migration.md)。
- **投资账户**：持仓从属于投资账户（默认为空=默认账户）；演示数据使用华泰证券、蚂蚁财富、东方财富；支持新建/重命名/删除，删除后持仓回到默认账户。持仓名称取标的名称并自动获取。

### 行情数据源（免 Key）

- 外币显示使用 [Frankfurter v2](https://frankfurter.dev/) 的参考汇率。仅选择外币时请求，按人民币基准一次获取支持的外币汇率，不上传账户或金额。切换币种和回到前台时检查 6 小时缓存，可在设置里手动刷新或在首页下拉刷新。失败时沿用已缓存的汇率，缺少缓存时提示并显示人民币。
- 腾讯 `qt.gtimg.cn`：A 股/ETF 实时价格与涨跌幅（GB18030 解码）
- 东财 `push2his.eastmoney.com`：5 日 K 线；不可达时自动回退腾讯 `ifzq.gtimg.cn` K 线
- 天天基金 `fundgz.1234567.com.cn`：场外基金估值；不可用时回退东财基金净值历史
- 刷新后按“现价 × 份额”更新持仓市值并刷新今日快照；解析失败不会中断其他标的

### Phase 5 一次性配置（Mac）

代码已就绪，但 Face ID 与 iCloud 依赖签名能力，请在 Mac 上一次性完成：

1. Xcode 打开 `Puro.xcodeproj` → Puro target → Signing & Capabilities：
   - 添加 **iCloud**，勾选 CloudKit，容器填 `iCloud.com.hanwei.puro`
   - 添加 **App Groups**，勾选 `group.com.hanwei.puro`
   - 可选：Background Modes → Background fetch
2. Info → 添加 `NSFaceIDUsageDescription`，值例如“用于解锁 Puro 的资产数据”。
3. 将仓库里的 `Config/Puro.entitlements` 设为 Code Signing Entitlements（或让 Xcode 能力页自动生成）。
4. 提交 `Puro.xcodeproj` 与 entitlements 改动，再打一个 `build-N` tag。

行为说明：

- 检测到 App Group 容器时，SwiftData 使用共享容器并开启 CloudKit 自动同步；否则（CI、未配置签名）自动回退本地容器，不会崩溃。
- 缺少 `NSFaceIDUsageDescription` 时 Face ID 自动禁用（设置页会提示），后台模糊仍随隐私开关工作。
- 从本地容器切到共享容器会创建一份新的空库，首次启动保持空账本。

## 工程结构

```text
Puro/
├── PuroApp.swift                 # SwiftData 容器
├── ContentView.swift             # NavigationStack、路由、快捷弹窗
├── Core/                         # AppRouter、Route、容器工厂、金额格式化、CSV 解析
├── Models/                       # @Model：账户、流水、快照、分组、规则 + PreviewSeeder
├── Services/                     # LedgerEngine、SnapshotService、RecurringEngine、QuoteService/QuoteStore、CSVService、PrivacyManager
├── DesignSystem/                 # Theme 明暗色 token + 分配触发条/走势线/键盘/Treemap/隐私遮罩
└── Features/                     # Overview / CategoryDetail / Analytics / QuickAction / Accounts / Settings
                                  # Accounts 内含标的搜索、机构选择与投资账户管理

PuroTests/
├── PuroTests.swift               # bundle id、最低系统版本、根视图冒烟测试
├── SeedDataTests.swift           # 空账本启动、旧演示数据清理、格式化、Treemap 面积守恒
├── LedgerEngineTests.swift       # 分类汇总、投资盈亏、日变动、余额更新、转账、归档与行情写回
├── SnapshotServiceTests.swift    # 同日幂等、断档补全、区间筛选
├── RecurringEngineTests.swift    # 到期补记、跨期补记、停用/未来规则跳过
├── PrivacyManagerTests.swift     # 隐私开关、后台锁定、解锁成功/失败/异常
├── QuoteParserTests.swift        # 腾讯 GBK 报码、东财/腾讯 K 线、基金估值与净值历史、异常报文
└── CSVServiceTests.swift         # BOM/CRLF/引号转义、表头校验、导入落库与快照、异常行阻止整批导入
```

工程使用 Xcode 文件系统同步组：**新增 `.swift` 直接放进 `Puro/` 或 `PuroTests/` 即可，不要手动改 `project.pbxproj`**。

## 在 Windows 上开发

安装 [Git for Windows](https://git-scm.com/download/win) 和任意编辑器，克隆仓库后直接改代码。Windows 无法编译 SwiftUI 或运行 iOS 模拟器，编译与测试交给云端。

```powershell
git clone https://github.com/nogiveme/Puro.git
cd Puro
code .
```

提交前请先查看[发布检查清单](docs/release-checklist.md)，确认已选中的新 Logo 包含在本次提交中。

```powershell
git status
git add Puro PuroTests
git diff --cached
git commit -m "Add asset overview screen"
git push origin main
```

每个分支 push、PR 或手动触发都会运行 [GitHub Actions](https://github.com/nogiveme/Puro/actions/workflows/ios.yml)：在 macOS 上选择最新的 iOS 18+ iPhone 模拟器并执行 `xcodebuild test`。每次成功的测试会保存 `graphite-screenshots`，内含模拟器使用内存示例账本渲染的首页、资产分配、投资、走势和更新余额明暗对照图。纯文档提交可以加 `[skip ci]` 跳过。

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

## TestFlight 没有收到更新时

仓库侧能确认的是：`build-1` … `build-8` 这些 tag 都已推送到远端并指向对应提交。Xcode Cloud 的 workflow 存在 App Store Connect 里，不在仓库中，需要按下面顺序检查：

1. **先看有没有构建**：App Store Connect → Xcode Cloud → Builds，确认是否有 tag 对应的构建记录。
   - 一条都没有：workflow 尚未创建，或启动条件没开 Tags。编辑 workflow → Start Conditions → 勾选 **Tag Changes**，填写 `build-`，然后重新推一个 tag（例如 `build-9`）验证。
2. **构建失败**：打开该次构建日志。常见原因是团队/签名、App Store Connect 里没有 `com.hanwei.puro` 的 App 记录、或 scheme 不可用。
3. **构建成功但 TestFlight 没有**：
   - 检查 workflow 的 **Build Number** 是否为自动递增/计数器。工程里的 `CURRENT_PROJECT_VERSION` 固定为 `1`，若沿用源码版本，第二个包会因 build number 重复被 App Store Connect 拒收。
   - App Store Connect → TestFlight 里确认构建已处理完成，并且被分配到内部测试组；也可以在 workflow 里加 TestFlight Internal Testing post-action。
   - 首次构建需要在 App Store Connect 回答**出口合规（Encryption）**问题；未回答的构建会停在 “Missing Compliance”，无法安装。
   - 打开 iPhone 上的 TestFlight 下拉刷新；TestFlight 不会即时推送通知。
4. **等待处理**：Xcode Cloud 构建加 TestFlight 处理通常需要 15～60 分钟。

如果不想依赖 Xcode Cloud，也可以改成 tag 触发的 GitHub Actions 归档上传，但需要提供 App Store Connect API Key 与分发证书作为仓库 Secrets。

## 把已验证的提交发到 TestFlight

打标签前，按[发布检查清单](docs/release-checklist.md)核对目标提交中的图标。启用 GitHub Actions 时，等待该提交的检查通过。将下方的 `build-N` 替换为新的构建标签。

```powershell
git switch main
git pull --ff-only
git log -1 --oneline
git tag build-N
git push origin build-N
```

GitHub Actions 只做模拟器验证，从不上传 Apple；tag 会触发 Xcode Cloud 打包，在 App Store Connect → Xcode Cloud 里查看进度。

## 安全约定

仓库是公开的：不要提交签名证书、provisioning profile、密码、API token。Phase 1～4 仅使用本地 SwiftData 与免 Key 公开接口；需要 iCloud / App Groups / Face ID 权限的配置统一在 Phase 5 收口。

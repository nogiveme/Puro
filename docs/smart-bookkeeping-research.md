# 无感记账调研 · 从付款到对上余额

2026-12-28 · 以中国大陆、人民币、iPhone 为主。对照 26 个产品，另查系统文档、银行公告和公开反馈。配套的 [Puro 重构方案](smart-bookkeeping-refactor.md) 给出代码落点、交互和验收用例。

**建议把 Puro 的成功标准定为「平时不用打开记账页，偶尔只回答一个问题，月底能核对漏掉的交易」。** 先让明确的一笔在一张卡片上记完。再让指定银行的通知自动生成候选。只有用户单独授权、来源可靠且账本校验通过的交易，才考虑免确认写余额。

### 三个需要分别决定的问题

- **谁来触发**。iOS 27 可以让用户指定某个 App 的通知触发快捷指令。iOS 18 基线已有钱包轻触、信息、邮件和主动截图。只靠支付成功页，会漏掉没有停留在那一页的消费。[Apple 的新触发器](https://support.apple.com/zh-cn/149045) · [一木列出的漏记场景](https://www.yimuapp.com/doc/faq.html)
- **拿到证据后问几次**。MOZE 从通知草稿做到了按规则免确认。蜜蜂记账让主动截屏后的流程留在后台。两者分别省掉「想起来去记」和「再进一次 App」的成本。[MOZE 版本记录](https://apps.apple.com/tw/app/moze/id1460011387) · [蜜蜂操作指南](https://count.beejz.com/docs/record/auto-ios/)
- **哪一刻改变资产**。钱迹明确说批量导入不自动调整余额。YNAB 让银行待处理项暂不影响预算。Puro 还要尊重用户上一次手动校准的绝对余额。建议把补明细、改余额、确认分类分别处理。[钱迹导入说明](https://docs.qianjiapp.com/other/import_guide2.html) · [YNAB 待处理交易](https://support.ynab.com/en_us/pending-transactions-an-overview-Bk0WoOcA5)

## 1. 用同一笔交易比较「无感」

假设用户在便利店用微信扫了 18 元，实际从招行储蓄卡扣款。下面按首次设置完成后的日常路径比较。各行描述特定来源的能力上限，不能推算全量覆盖率。

| 路径 | 付款时的额外动作 | 要不要回记账 App | 这 18 元走到哪一步 | 容易漏掉什么 |
|---|---|---|---|---|
| 现有 Puro 快捷指令 | 停在页面，轻点背面 | 要 | 先存草稿，核对后才计消费或更新账户 | 用户忘了触发，草稿过期 |
| 钱迹 iOS 快捷弹窗 | 触发截图并确认 | 可不回 | 预填分类和账户，用户确认保存 | 成功页没写哪张卡 |
| 蜜蜂后台模式 | 触发一次截图 | 自动保存路径可不回 | 识别后可入账，也有待审分支 | 网络、任务执行或识别失败 |
| MOZE 通知 | 有合格通知时零动作 | 草稿需补，授权规则可不回 | 通知草稿、关联旧账或规则直记 | 无通知、内容残缺、两方各推一条 |
| 银行短信接醒山 | 收到匹配短信时零动作 | 等下次进前台 | 先暂存，回到前台处理 | 小额免发、银行改推送 |
| MoneyCoach 钱包轻触 | 这笔微信扫码不触发 | 符合条件的轻触可不回 | 换成已选卡的 Apple Pay 线下轻触才可能自动存支出 | 网购、扫码、非选中卡 |
| 微信账单批量导入 | 当场零动作 | 导出后集中处理 | 有机会找回这笔，是否重算余额取决于产品 | 统计口径不同、重复导入 |
| Percento 式盘点 | 当场零动作 | 定期核对资产 | 只需在下次更新时反映卡余额，未必有这笔消费明细 | 无法逐笔复盘 |

「自动入账」只说明产品会创建记录。除非文档明确说明，不能据此推定它正确处理了信用卡负债、退款、转账两端或净资产。本文把官方功能说明、可读源码、用户报告分开。没有安装每一款实测，厂商声称的速度、准确率和银行数量没有统一分母。反馈按故障形态选样，含历史版本和已修复问题，不能当故障率或当前质量排名。

## 2. 竞品如何做

### 收到信号后自动记，或只留例外给用户

| 产品与证据 | 入口和实际动作 | 做到的程度、代价及可借鉴之处 |
|---|---|---|
| 01 [MOZE 通知记账](https://apps.apple.com/cn/app/moze/id1460011387?eventid=6837171206) · [更新历史](https://apps.apple.com/tw/app/moze/id1460011387) | iOS 27 通知转草稿。首次指定关键词与账户，复用类别、项目、商家。可将两端通知记作一笔转账，草稿可连旧单。 | 4.4.3 加入逐条规则开启直记、保留相同通知、记住重复来源。通知格式分享开启后会发送原文。适合学它的授权粒度和纠错能力。 |
| 02 [Lode](https://lodefinance.com/zh/bank-notifications) | 每家银行配置自动化，传标题和正文，提取金额、币种、方向与对象。商家沿用最近一次更正的类别。 | 可直接写选定账户并通知。跳过预授权、提醒、本人互转和还款。未选账户可能用首个活跃账户，退款归收入。文档承认两分钟内同店同额会合并。对净资产产品，这几处都需另定规则。 |
| 03 [Ching](https://chikching.app/faq) | iOS 捷径或 Android 通知进入待确认列表。可确认、忽略。八达通自动增值可指定扣款户并单独处理。 | 微信支付、支付宝都标为有限格式支持。把充值转账和乘车支出分开尤其值得借鉴。其地区和支付工具组合不能直接外推到大陆。 |
| 04 [Topf](https://topfapp.com/zh-hans/guides/bank-notifications/) | 提供预制自动化，用户选银行并手动启用。区分等待首条通知和已经运行。 | 会询问能否把银行文本发给 OpenAI，拒绝时留在收件箱。连接向导值得学，云端处理不符合 Puro 现有的本机识别承诺。 |
| 05 [6pm](https://apps.apple.com/cn/app/6pm-记账与每日预算/id6504689878) | 通知、Apple Pay、转发邮件等多源记录，傍晚集中确认、修改或排除。 | 把核对移到用户有空的时候。公开介绍强调预算，未证明逐账户的余额对账能力。 |
| 06 [MoneyCoach](https://moneycoach.ai/apple-pay-import) · [配置教程](https://moneycoach.ai/guides/how-to-import-apple-pay-wallet-transactions-to-moneycoach) | iPhone 钱包交易触发，把卡或凭证、商家、金额与名称映射到 App Intent。 | 选中的合格线下轻触可直接写成对应账户的支出，随后编辑。配置变量有成本，覆盖不了任意支付 App。 |
| 07 [醒山记账](https://xingshan.personalassistant.top/index.html) | 银行短信经快捷指令本机暂存，App 回到前台自动识别入账。微信截图走预填再确认。 | 同一个产品按来源选择不同的确认时机。前台才处理的延迟要对用户可见。 |

#### 值得拆开看的两个通知方案

**MOZE 让用户逐步把决定交给规则。** 从[更新记录 4.4 至 4.4.4](https://apps.apple.com/tw/app/moze/id1460011387)可以还原它解决问题的顺序。以下是厂商记录，不能据此推算用户遇到问题的频率。

| 版本 | 用户多了什么选择 | 暴露出的难点 |
|---|---|---|
| 4.4 | 首次标关键词和账户，以后自动预填。能把两端通知合成一笔转账，也能连到已记的旧单 | 同一人有多张卡，支付平台和银行对同一次付款各报一次 |
| 4.4.1 | 关联错了可以换原单或改为新增。退款回到原消费处理。多笔订阅合扣时可合并、再拆开 | 几条消费和几笔实际扣款可能对不上。仅靠「一行对应一行」会漏单 |
| 4.4.2 | 可试跑自动化，查看为何没有草稿，拿已记的交易建立规则 | 同一 App 有多套模板，金额分隔符也有地区差异。该版修过两类问题 |
| 4.4.3 | 按规则免确认，既能记住重复来源，也能保留内容完全相同的两条通知 | 用户需要决定什么时候可以放心跳过确认，以及怎样推翻去重判断 |
| 4.4.4 | 可暂停某个来源再恢复。补上通知记账遗漏的回馈和境外手续费 | 付款提醒中的金额可能和真正入账的总成本不同 |

**Lode 用默认值换取更少动作。** [官方排错页](https://lodefinance.com/zh/bank-notifications)建议一张卡只开一种自动化。Apple Pay 与银行对同一商户写法不同，可能记两笔。反过来，同店同额两分钟内买两次，合并规则又会少记一笔。配置时漏选账户还会落到第一个活跃账户。Puro 可沿用「每张卡一个首选入口」，其他入口补证，缺账户就先只记消费。两分钟规则的反例见[本地复算](smart-bookkeeping-refactor.md#用一个可复算的反例检验打断次数)。

### 让每笔支付少几步

| 产品与证据 | 入口和实际动作 | 做到的程度、代价及可借鉴之处 |
|---|---|---|
| 08 钱迹 [iOS](https://docs.qianjiapp.com/auto/qianji_auto_ios.html) · [Android](https://docs.qianjiapp.com/auto/qianji_auto_android.html) · [鸿蒙](https://docs.qianjiapp.com/auto/qianji_auto_harmony.html) | iOS 背面或操作按钮，App Intents 与本地 Vision，选快捷弹窗或进 App。Android 读无障碍节点弹窗。鸿蒙点闪控球再确认。 | iOS 可匹配收支、分类、账户。可选 AI 路径会发送过滤后的文字。三个平台把相似的确认体验建立在不同入口上。 |
| 09 一木 [iOS](https://www.yimuapp.com/doc/bill/autoios.html) · [Android](https://www.yimuapp.com/doc/bill/auto.html) | iOS 识屏文字经剪贴板跳转，首笔设分类，重访商户复用。Android 支持页面识别、悬浮窗和极速直记。 | iOS 有粘贴授权摩擦。Android 给出服务状态和识别历史，同额一分钟仅提示疑似重复。商户习惯可编辑。 |
| 10 [挖财](https://jz.wacaijizhang.com/guide/autorecord/fast_record.html) | 截图预填，账户设置尾号帮助识别。账本、账户、备注等可单独选择是否每次询问。 | 适合学「只问我关心的字段」。识别不到时间会用当前时间，历史补录容易跨日或跨月。 |
| 11 [蜜蜂记账](https://count.beejz.com/docs/record/auto-ios/) · [任务处理代码](https://github.com/TNT-Likely/BeeCount/blob/1f2cd757c32cd1c848ab024299a9ef03bc50eda1/lib/services/automation/auto_billing_service.dart#L248-L364) | 截图后留在支付页，后台跑识别任务。源码区分待审、已自动记账、没有账单和失败，附件依设置处理。 | 通知可带回结果。文档提及自动附图，代码存在审核与附件选项，不假定所有版本默认一致。原图留存、网络和任务中断都是成本。 |
| 12 [HeyCost](https://apps.apple.com/cn/app/heycost记账-ai自动记账-语音记账-无广告/id6593691337) | 截图识别，支持在 App 外修改金额、时间与备注。版本记录增加通知触发、用户规则和一图多笔。 | 批量识别仍有确认环节。历史版本修过收入误识别。不能从「通知触发」推出每笔都免审。 |
| 13 [小花记账](https://home.xiaohuajizhang.com/docs/xi/ar/) | Android 通知栏和页面读取两种来源，弹窗一键记。按来源列支持范围，可更新识别规则。 | 适合借鉴逐渠道说明和规则版本管理。H5 页面可以不升级客户端就换布局，识别规则需独立维护。 |
| 14 [AutoAccounting](https://github.com/AutoAccountingOrg/AutoAccounting) · [重复识别反馈](https://github.com/AutoAccountingOrg/AutoAccounting/issues/895) | Android 多种采集方式，规则与可选 AI 解析，可把结果同步给其他记账工具。 | 采集、识别、写入可以分离。多次到达和规则失效都存在。这是独立开源项目，与钱迹官方功能分列。 |

### 事后补全、银行同步和资产盘点

| 产品与证据 | 入口和实际动作 | 做到的程度、代价及可借鉴之处 |
|---|---|---|
| 15 [随手记](https://apps.apple.com/cn/app/随手记-快捷自动记账/id372353614) | 神象云账本支持发截图批量识别，上传文件匹配分类和账户，退款能关联原支出。 | 批量导入省输入。文件上传与本机解析的隐私边界不同，版本记录未证明全量自动去重。 |
| 16 [小星记账](https://cxincx.com/support/common/import.html) | 首次导入映射账户和类别，后续复用，批改同类、选择明细，单独修复失败行。 | 两个外部账户映到同一本地账户会破坏转账。支付宝理财申赎可能虚增收支。微信导出格式变化还要求更新读取器。 |
| 17 [记问](https://github.com/topukk45-arch/jiwen) · [开发者说明](https://github.com/ruanyf/weekly/issues/12928) | 手记和月度微信、支付宝文件配对，先看需决定的几笔。支持关联退款、批次撤销。 | 开发者称撤销时保留手改项。可借鉴这一交互契约，未独立验证配对准确率。 |
| 18 [小青账](https://apps.apple.com/cn/app/小青账记账-无广告存钱记账本购物清单/id1565700187) | 一笔消费可使用多个资金账户，避免把组合支付拆成几笔消费。 | 这是记账模型支持，公开描述不足以证明能从截图自动分摊。 |
| 19 YNAB [直连](https://support.ynab.com/en_us/how-direct-import-works-H1IGYLgnxl) · [匹配](https://support.ynab.com/en_us/linked-accounts-in-ynab-B1991f2Cc) | 支持地区经数据服务商或特定钱包账户导入。手记与银行记录同额且日期相差十天内可匹配，也可手动配对。 | 官方说明清算后通常还需一两天，可能达 72 小时。待处理与已入账分开，小费导致金额变化时仍会失配。 |
| 20 Monarch [规则](https://help.monarch.com/hc/en-us/articles/360048393372-Transaction-Rules) · [核对](https://help.monarch.com/hc/en-us/articles/5528707082516-Reviewing-Transactions) | 同步后按账单描述、商户、金额等条件改分类、拆分、打标或指定谁核对。移动端滑动，网页可批量处理及预览规则。 | 已入账也可标待看。把「需要人检查」和「是否计入」分离。错误的批量规则会放大影响。 |
| 21 [Actual Budget](https://actualbudget.org/docs/transactions/importing/) · [匹配源码](https://github.com/actualbudget/actual/blob/b0ce4120ab3ffdd8c50d4d4de9d15eea4e2ddbe9/packages/loot-core/src/server/accounts/sync.ts#L843-L1058) | 文件或银行同步先找同账户外部 ID，随后按同额、前后七天找候选，优先同收款人，再处理剩余候选。 | 一批内先分配强匹配值得学。最低一档仍可能自动合并不同商家，详见下文。 |
| 22 [Percento](https://www.percento.app/cn/faq/) · [盘点教程](https://www.percento.app/cn/tutorial/) | 记录重要资产变化、固定收支自动记、启动更新价格。 | 粒度选在资产层，天然省掉逐笔录入。单靠余额差无法还原消费组成。Puro 应保留这种轻度用法。 |
| 23 [有知有行](https://youzhiyouxing.cn/n/lite-posts/3178) | 自有渠道买入长稳海可自动记到对应心理账户，家庭资产可导入持仓。跨平台能力按渠道区分。 | 按该说明，其他渠道及不同账本仍有手动环节。证明同一产品里的交易、持仓和家庭资产也有不同数据边界。 |
| 24 [财记 Folio](https://apps.apple.com/cn/app/财记-folio-个人资产管理与投资记账/id6763980794) | 券商持仓图识别代码、数量和成本，成交图另取买卖方向、价格与日期，配合自动行情。 | 明确区分「我有什么」与「刚才发生了什么」。未看到可验证的跨券商识别率或自动清仓保证。 |

### 银行通知模板如何积累和验证

| 产品与证据 | 入口和实际动作 | 做到的程度、代价及可借鉴之处 |
|---|---|---|
| 25 [REC 开发者内测说明，2026-11](https://linux.do/t/topic/3160506?tl=zh_CN) | 银行短信、邮件、iOS 27 银行推送进入本机规则。灵动岛或长按通知选分类。微信和支付宝可用背面截图。 | 未识别的进待处理，用户可以建模板。让熟悉自己银行的人现场纠正很有价值。仅据 TestFlight 招募说明，未验证正式发布、准确率及跨设备能力。 |
| 26 [Spenti 新加坡指南](https://spenti.app/zh-sg/blog/bank-notifications-to-expenses/) | 快捷指令把银行消息传给本机规则，提取商家、金额和时间。厂商列出三家银行体系及核对过的 12 条公开英文提醒，另列未测范围。 | 公开样本边界比只写「支持某银行」更有用。12 条只能证明测过部分模板，不能推算整家银行覆盖率。其云备份还可能包含消息文字，Puro 应分别审查识别、落盘和同步。 |

## 3. 用户究竟在哪一步受挫

下表是 **14 条具体反馈**。前两列是原帖或产品方回应的摘要，最后一列是对 Puro 的设计推论。商店评论会轮换，保留标题或关键词便于查找。未标年份的评论不根据抓取时间猜年份。

| 反馈及时间 | 用户经历和后续证据 | Puro 应怎样验收 |
|---|---|---|
| 01 [钱迹用户，V2EX，2025-02](https://v2ex.com/t/1110758) | 当时捷径只解决金额，写备注还要再开一次 App。后来的[官方指南](https://docs.qianjiapp.com/auto/qianji_auto_ios.html)已支持更多匹配和两种确认方式。 | 普通单按默认值直接走完，临时需要时原地展开备注。 |
| 02 [速记账单，2025-07-19，「很好，希望可以添加一个功能」](https://apps.apple.com/cn/app/速记账单-无广告自动记账软件/id6743996692?platform=iphone&see-all=reviews) | 喜欢快捷记账，但嫌后面确认过多，同时想手输备注。这两项诉求来自同一个人。 | 分开统计强制动作和可选编辑。把编辑入口保留在主操作旁。 |
| 03 [简记快捷记账，「快捷指令截图添加的时候不能备注」](https://apps.apple.com/cn/app/简记快捷记账-ai自动记账/id6742044212?platform=iphone&see-all=reviews) | 用户对账时找不到商户与备注。开发者称备注开关默认关闭，要到配置页开启。 | 设置可改变默认值，不能成为编辑这笔的唯一入口。 |
| 04 [速记账单，2025-08-08，「能不能更新下截屏时间」](https://apps.apple.com/cn/app/速记账单-无广告自动记账软件/id6743996692?platform=iphone&see-all=reviews) | 截图日期偏差数天，日汇总失真。开发者提到字体、对比度与系统识别精度。 | 标出「凭证时间」或「暂用识别时间」。老图、跨月、未来时间不能无提示写账。 |
| 05 [叮咚 AI 记账，「上次提了快捷指令和导入账单的建议都已经实装了」](https://apps.apple.com/cn/app/叮咚ai记账-拍照小票自动记账软件-语音记账与收支预算记账本/id6755501884?see-all=reviews&platform=iphone) | 用户仍嫌跳转，导入后收入方向出错，担心要逐条删除。开发者解释机型兼容取舍，并指出可在导入页左滑删除整批。同页也有用户喜欢背面触发。 | 预览收支合计、转账和未支持行。撤销本批直接放在结果页。 |
| 06 [蜜蜂 #162，2025-12 提报](https://github.com/TNT-Likely/BeeCount/issues/162) | 第一次触发只打开软件，第二次才成功。维护者追踪到事件已送达，冷启动时账本异步加载未完成，被当成没有账本，回复已修。 | 将「准备中」「没有账本」「账本不可用」分开，冷启动也要能找回同一任务。 |
| 07 [蜜蜂 #322，2026-06](https://github.com/TNT-Likely/BeeCount/issues/322) | 截屏和进度都正常，却没有记录。该版本在识别前发进度通知抛错，用户开权限后恢复。维护者已隔离异常。 | 拒绝 Puro 自身的通知权限，仍须能保存，回执在应用内可查。 |
| 08 [AutoAccounting #895，2024-12，测试版](https://github.com/AutoAccountingOrg/AutoAccounting/issues/895) | 打开微信账单多次识别，已开去重仍受影响。项目方同时指出时间误识别和多次回调。 | 重试保护、同一笔交易多张凭证、两笔真同额分别测。多次识别不必然意味着余额扣了多次。 |
| 09 [钱包自动化，r/shortcuts，2026-09](https://www.reddit.com/r/shortcuts/comments/1wgo2nz/) | 用户能单独取到商家或卡片，组合取金额遇到类型转换错误。属用户的捷径配置案例，原因未定。 | 提供样例试跑和缺字段提示，不能把缺金额当 0。 |
| 10 [Actual #4280，2025-02](https://github.com/actualbudget/actual/issues/4280) | 导入器作者报告同一调用内相同导入 ID 重复，两次调用反而能去重。 | 对账本和本批暂存数据一起检查。同 ID 不同金额必须停下核对。 |
| 11 [Actual #9063，2026-10，用户调试输出](https://github.com/actualbudget/actual/issues/9063#issuecomment-6067210308) | 一笔 5 欧元转出被配到七天前的另一商家，导入 ID 也不同。另一用户还报告[撞到拆分子项](https://github.com/actualbudget/actual/issues/9063#issuecomment-6095055686)。 | 给出候选理由和解除关联入口。跨日同额、商家不同、父子拆分都要有反例。 |
| 12 [YNAB，r/ynab，2025-08](https://www.reddit.com/r/ynab/comments/1n0cgry/cc_charge_duplicates_because_of_tips/) | 用户报告餐前金额与含小费终值都出现，花时间排查余额。官方明确[待处理区默认不影响预算](https://support.ynab.com/en_us/pending-transactions-an-overview-Bk0WoOcA5)，无法由帖子确定是否提前入账。 | 暂扣和实扣分开，变额时提示差额，不能创建第二笔消费。 |
| 13 [Monarch，r/MonarchMoney，2024-08](https://www.reddit.com/r/MonarchMoney/comments/1elnue6/) | 用户因重复审核最终停掉一条 Amazon 规则。[产品负责人后续回应](https://www.reddit.com/r/MonarchMoney/comments/1uqy1ey/)和[现行编辑说明](https://help.monarch.com/hc/en-us/articles/360048393532-Editing-Transactions)讲到结算时延续人工修改和审核状态。 | 后到的账单补证时，保留用户改过或主动清空的字段，避免再次叫用户确认同一件事。 |
| 14 [小青账，2022-01-29，「很喜欢，想反馈几点」](https://apps.apple.com/cn/app/小青账记账-无广告存钱记账本购物清单/id1565700187?platform=iphone&see-all=reviews) | 用户改完余额，再补一笔更早的漏账，刚核实的余额又变了，提出给余额加日期。这是一条历史需求。 | 记录余额核对覆盖到何时。补过去的消费明细时，可以只改统计。 |

**另一类用户想要的无感是少记。** [V2EX 的 Percento 使用者](https://www.v2ex.com/t/1162182)描述每月只更新一两次资产。[有知有行讨论区](https://youzhiyouxing.cn/n/lite-posts/163)也有人按组合两周更新一次，另有人希望自动同步。[长稳海讨论](https://youzhiyouxing.cn/n/lite-posts/3178)里有用户说切换平台后手动更新容易选错账户。Puro 应允许只盘点、只记消费和逐账户对账三种用法共存，用户决定哪些账户需要逐笔管理。

## 4. 哪些难点能靠工程解决

### 收不到的交易，模型无法补出来

| 入口 | 公开能力与证据 | Puro 的边界 |
|---|---|---|
| iOS 18 起沿用的快捷指令 | [钱包交易](https://support.apple.com/zh-cn/guide/shortcuts/apd65c67538a/ios)针对已选卡的轻触。[通信触发](https://support.apple.com/zh-cn/guide/shortcuts/apdd711f9dff/ios)可按发件人、文字等筛选信息和邮件。[直接运行](https://support.apple.com/zh-cn/guide/shortcuts/apd602971e63/ios)还受单个操作影响。 | 只接收用户交给动作的变量。信息自动化不会遍历历史短信。Apple 的[垃圾信息过滤扩展](https://developer.apple.com/videos/play/wwdc2017/249/)对导出信息有专门限制，不能当账单读取器。 |
| iOS 27 通知 | [Apple 发布说明](https://support.apple.com/zh-cn/149045)和 [WWDC26 示例](https://developer.apple.com/videos/play/wwdc2026/310/)确认指定 App 和关键词过滤。[Qalta 配置步骤](https://qalta.app/zh-Hans/tutorials/push-notification-ios-27)展示如何把正文传入动作。 | 用户建立并启用自动化，Puro 接收所传内容。没有可用系统通知、只有角标、正文隐藏或只写「支付成功」，都需要其他证据。没有证据保证大陆微信和支付宝每一笔都发出含金额与付款账户的通知。 |
| iOS 27 截屏存储 | [系统也支持在截屏存储时触发](https://support.apple.com/zh-cn/149045)。 | 仍要截屏，可能把聊天、验证码等无关内容送进处理链。优先保留用户主动调用的「截屏 → 识别」，不默认处理所有截屏。 |
| 银行短信与推送 | [建行深圳分行 2023 年公告](https://www2.ccb.com/chn/2025-02/19/article_2025021909424975296.shtml)曾对短信免费客户暂停 200 元以下快捷支付短信。[招行信用卡公告](https://cc.cmbchina.com/notice/20230828gg.htm)也区分 App、微信、短信及不同条件。 | 历史公告证明存在上游筛选，不能推断今天所有银行的起点。配置页要标最后一次收到的时间，按账户拿账单核验实际覆盖。 |
| 支付平台对账 | [微信支付下载账单](https://pay.wechatpay.cn/doc/v3/merchant/4013071218)针对商户。[支付宝的公开答疑](https://aipay.alipay.com/article/3000)明确普通第三方无法借商户接口拉取个人全量账单。[微信](https://docs.qianjiapp.com/other/import_guide_weixin.html)和[支付宝](https://docs.qianjiapp.com/other/import_guide_alipay_app.html)有用户主动导出的路径。 | 本次未找到可让普通大陆个人记账 App 同步两家个人全量流水的通用接口。自家生态的同步能力不能当第三方接入条件。 |
| FinanceKit | [Apple 适用范围](https://developer.apple.com/financekit/)列出美国的指定钱包产品与英国部分开放银行账户，需按应用申请授权能力。 | 和钱包轻触快捷指令分开评估。大陆人民币账户方案不依赖它。 |
| Android 无障碍 | [钱迹的微信 8.0.81 说明](https://docs.qianjiapp.com/blogs/wechat_8081_auto_record.html)称部分用户升级后页面内容不可读，且受账号差异影响。 | 属厂商排查结论，不能推断所有设备。[iOS 沙盒](https://support.apple.com/zh-cn/guide/security/sec15bfe098e/web)下使用系统明确提供的入口。 |

还要区分 **收到银行的通知** 与 **Puro 发出自己的回执**。前者决定有没有输入，后者仅影响反馈。再区分 **自动化被触发** 与 **动作被允许执行**。当前 Puro 要求[本机解锁](https://developer.apple.com/documentation/appintents/intentauthenticationpolicy/requireslocaldeviceauthentication)，草稿使用[完整文件保护](https://developer.apple.com/documentation/foundation/fileprotectiontype/complete)。即使选了立即运行，也不能对锁屏采集做必达承诺。

### 拿到文字也不代表知道如何入账

1. **识别数字和确定实付是两个任务。** 原价 20、优惠 2、实付 18、可用余额 982 都可能读得完全正确。先按标签、邻近位置、交易状态和方向排除余额、积分、待付款。保留多个候选是为了发现冲突。[Vision 的识别分值](https://developer.apple.com/documentation/vision/vnrecognizedtext)衡量读字，不能代表扣对账户的概率。[钱迹的 AI 优化复盘](https://docs.qianjiapp.com/blogs/improve_ai_match.html)同时提到资产匹配、脱敏删掉备注和悬浮文字干扰。这类问题需分别测量。
2. **同一个商家可以走多张卡。** 渠道能解释钱经谁支付，出资账户决定资产减还是负债增。标签和分类可以沿用商户偏好。出资账户需要具体付款描述与已确认的映射。银行通知通常更适合说明哪个账户动了，订单详情更适合解释买了什么。字段冲突要保留两边的出处。
3. **同一笔交易可能有多个时间、金额、标识。** [Plaid 的真实数据协议](https://plaid.com/docs/transactions/transactions-data/)里，待处理转正式可能先移除旧 ID 再新增另一 ID，跨分页返回，关联 ID 还可能为空。中国支付场景也要单独建模下单、扣款、退款申请和退款到账。可借鉴状态变化的处理方式，不能套用别家的清算时钟。
4. **同一条观察能对应两种事实。** 同店 75 秒内两条 18 元提醒，可能是两杯咖啡，也可能是重推。没有额外凭证时，无论换什么模型都无法可靠区分。让用户选「同一笔／两笔都保留」，或者等明细对账。时间窗口只用来找候选。
5. **同一条明细对不同用户的余额影响不同。** 用户先校准到 982 元，后补 18 元消费，本月支出增加 18 元，余额变化应为 0。若此前是 1000 元且尚未覆盖，该笔才扣 18 元。转账有两边，可能只有一边已校准。撤销需要知道 Puro 当时真正改了多少钱。

### 从两份源码看失效位置

- **蜜蜂**的 [Swift Intent](https://github.com/TNT-Likely/BeeCount/blob/1f2cd757c32cd1c848ab024299a9ef03bc50eda1/ios/Runner/AutoBillingAppIntent.swift#L54-L137)把图片交给应用处理。[桥接层](https://github.com/TNT-Likely/BeeCount/blob/1f2cd757c32cd1c848ab024299a9ef03bc50eda1/ios/Runner/AppIntentsBridge.swift#L61-L126)会暂存未投递事件并等待完成，默认等 25 秒，这是该项目的选择。其[业务层](https://github.com/TNT-Likely/BeeCount/blob/1f2cd757c32cd1c848ab024299a9ef03bc50eda1/lib/services/automation/auto_billing_service.dart#L54-L146)还防同路径重复处理。Puro 用原生 Swift，可以省掉桥接，但同样要区分接收成功、识别成功、持久化成功。文件级去重覆盖不了另一张截图或短信。
- **Actual**的[分轮匹配](https://github.com/actualbudget/actual/blob/b0ce4120ab3ffdd8c50d4d4de9d15eea4e2ddbe9/packages/loot-core/src/server/accounts/sync.ts#L905-L1050)先占用精确 ID，再按收款人和日期匹配，最后可能取剩余首项。[严格 ID 检查的例外](https://github.com/actualbudget/actual/blob/b0ce4120ab3ffdd8c50d4d4de9d15eea4e2ddbe9/packages/loot-core/src/server/accounts/sync.ts#L1138-L1150)源于部分同步商会换 ID。它解释了为什么有时放宽能找回同一笔，也能解释误吞新单的风险。Puro 应按来源定义 ID 的含义，把弱匹配停在建议层。

## 5. 投入顺序

**第一笔投入在决策与确认页。** 两家支付的主动截图、银行通知、文件导入都会用到它。**第二笔投入在两个互补的入口。** 选一个真实银行通知做小范围试验，同时用一个月账单文件核漏。只有来源覆盖和归属错误有实测数据后，再决定哪种输入可以扩大免确认范围。**暂缓通用云端看图、所有截屏自动处理和全账户直记。** 它们都不能替代账单覆盖与人工校准的判断。

下一步见 [重构方案与验收样例](smart-bookkeeping-refactor.md)。

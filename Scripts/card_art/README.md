# 卡面图鉴本地数据库

从[卡面图鉴](https://cards.gtbro.vip/)的[公开目录](https://cards.gtbro.vip/json/gallery.json)读取发行方、卡片、正面、背面和其他版本。仅取该目录指向的卡片图片。数据放在仓库根目录下的 `local/card-art/`，已排除出 Git 和 Puro 的 App 目录。

- `cards.sqlite3` 是独立数据库。复制这一个文件就包含目录快照、图片原始字节、来源和每个地址的下载结果。
- 用浏览器打开 `preview/index.html` 即可离线查图。移动浏览页时需一并复制 `preview/images/`。预览目录会额外占用约一份图库的空间。
- `preview/missing.csv` 列出缺图的发行方、卡名、位置、错误和原链接。缺图保留空值，不使用其他产品的图片代替。

## 查询

`card_catalog` 每张卡一行，`cn_bank_cards` 仅包含大陆借记卡与信用卡。BIN 按原文保存，可为空、为区间或被多款卡共用。卡片 ID 是本次目录中的顺序号，更新后可能变化。不要用它跨快照识别产品。

```sql
SELECT id, name, organization, tier, bin, width, height
FROM cn_bank_cards WHERE issuer = '招商银行' AND type = 'Debit';

-- 按上条查询选中的 id 取原始图片。将 :id 绑定为该 id。
SELECT a.role, a.position, a.url, a.format, i.data
FROM card_art a LEFT JOIN images i ON i.sha256 = a.sha256
WHERE a.card_id = :id;

SELECT c.issuer, c.name, a.role, a.url, a.error
FROM card_catalog c JOIN card_art a ON a.card_id = c.id
WHERE a.sha256 IS NULL;
```

`cards` 通过 `issuer_id` 关联 `issuers`。一张卡通过 `card_images` 关联多个地址，`role` 取 `front`、`back`、`alt`，同一类内的 `position` 从 0 开始。`sources` 保存各地址的检查时间（UTC）和结果，`images.data` 按 SHA-256 去重。图片格式由解码器识别，部分文件扩展名与实际格式不同。`gallery.original_json` 保留完整索引，可复核未单列的字段。

## 更新与验证

需要 Python 3.10+、Requests 2 和支持 AVIF、WebP 的 Pillow 12。首次运行可在独立虚拟环境中安装依赖。在项目根目录执行以下命令。本次工作区可直接使用 `/usr/bin/python3`。

```bash
python3 -m pip install 'requests>=2.31,<3' 'Pillow>=12,<13'
python3 Scripts/card_art/build.py --export --verify
python3 Scripts/card_art/build.py --offline --verify
python3 Scripts/card_art/test_build.py
```

默认读取最新目录，复用已下载成功的地址，仅下载新增地址和重试失败项。原地址的内容变更不会自动重新拉取，旧图会保留在缓存中。完整刷新可用 `--output 新目录`。若需依据保存的目录重试，传入 `--index local/card-art/gallery.json`。用 `--offline --export` 可从已有数据库重新生成浏览页和缺图表，全程无需联网。

有缺图时命令会保存已取得的结果，并以状态码 1 退出。`--verify` 检查 SQLite 完整性、外键、图片关联和文件哈希，并重新解码已保存的图片。遇到单帧 PNG 的动画控制信息把宽高写反时，浏览页和解码检查仅读取默认静态画面，数据库保留原始文件。

[站点说明](https://cards-cdn.gtbro.vip/docs/4-%E7%AB%99%E7%82%B9%E8%B5%84%E6%96%99/about.mdx)将内容定位为信息参考。本库用于本地核对，未确认卡面在 App 内展示及再分发的授权。参见[卡面库调研](../../docs/bank-card-art-research.md)。

## 离线识别与真机使用

在电脑上生成两个独立的 `.purocards` 文件。把其中一个复制到 iPhone「文件」，进入「流动资金 → 更多操作 → 手动查找卡面 → 导入离线卡库」。全库包含七行，不需要分两次导入。首次点「拍摄银行卡」时如果缺库也可以直接导入。更换版本时在同一位置点「管理卡库」，可返回上一版。导入不会改动余额、分组或付款绑定。库在本机单独保存，换机需重新导入。

拍摄时将正面置于框中，保持稳定。弱光、强反光、多张卡或疑似背面时先按提示调整。可以手动搜索，也可以只建账。匹配到的标准卡图来自卡包，用户拍摄或选择的图仅在本次匹配期间使用。添加同款卡可以建立两笔独立明细。

### 构建可重现的索引

在项目根目录执行，使用 Python 3.11。准备依赖与权重需要联网，之后的建库、评测和 Core ML 转换均可离线运行。使用 [DINOv2-S/14 的固定版本](https://huggingface.co/facebook/dinov2-small/tree/ed25f3a31f01632728cabb09d1542f84ab7b0056)，模型和修改声明见 [DINOv2-License.txt](../../Puro/DINOv2-License.txt)。

```bash
python3.11 -m venv local/card-art/py311
source local/card-art/py311/bin/activate
python -m pip install -r Scripts/card_art/requirements-index.txt
mkdir -p local/card-art/model
curl -fL https://huggingface.co/facebook/dinov2-small/resolve/ed25f3a31f01632728cabb09d1542f84ab7b0056/model.safetensors -o local/card-art/model/model.safetensors
python -m unittest discover -s Scripts/card_art
python Scripts/card_art/features.py
python Scripts/card_art/index.py --cached --scope seven
python Scripts/card_art/index.py --cached --scope all
python Scripts/card_art/evaluate.py --scope seven --count 150
python Scripts/card_art/evaluate.py --scope all --count 150
```

- `features.py` 只读打开已生成的 `cards.sqlite3`，核对目录、外键与原图摘要。模型构造时验证固定权重摘要。每种独立文件只提取一次，缓存按模型、预处理、源文件 SHA-256 分开。换模型或修改预处理必须同步升级 Python 和 Swift 标识、重建并校准。可用 `--force` 重算。
- `index.py` 支持 `seven`、`cn`、`all`。缺图、异常尺寸、同图多产品、动画或正背面冲突见 `review.json`，近邻见 `neighbors.json`。小图、比例异常与共享卡面只出候选。动画和正背面冲突默认隔离。背面、备用版本及缺图产品不参加检索。
- 随构建资料备份 `local/card-art/identity.json`。产品源字段及规范化像素摘要在此映射到持久 UUID。产品更名或同版图片升级时先核对新旧映射并给新键沿用旧 UUID。不同版次保留不同 UUID。两个同时存在的产品映射到相同 ID 会阻止构建。人工核实过默认静态帧的源文件可把其 SHA-256 加入顶层 `reviewed` 数组。它只影响隔离和候选判定。
- `local/card-art/index/<范围>-local.json` 指向当前成功版本目录。其中的 `catalog.sqlite3` 用于构建端核查，`Catalog.purocards` 供手机导入，文件名可改但需保留扩展名。单包内依次为魔数、32 位小端头长、JSON 清单、只读产品与版次映射、384 维小端 Float16 矩阵、160 字节分区特征和按偏移读取的 JPEG。手机不执行包内代码。可执行 `python Scripts/card_art/index.py --verify 文件路径` 核对版本与校验和。摘要用于检查文件完整性，请只导入可信来源的卡包。
- 仓库内已包含 iOS 编译所需的模型。用 `python Scripts/card_art/encoder.py --export local/card-art/model/CardEncoder.mlpackage` 单独生成对照版本。比较协议、探针输出及实拍表现后再更新应用模型。Xcode 运行 `CardIndexTests.testCoreMLProbeMatchesPython` 比对归一化向量，余弦相似度需达到 0.999。

### 评测与发布

`evaluate.py` 默认对重压缩的展示图施加色偏、裁边、遮挡、噪声和方向变化，再分别检查库内检索和从索引移除对应版次后的误回填。结果只代表模拟检索，不能推断真机准确率。可用 `--samples local/card-art/eval/samples.json` 读取独立留出实拍集。文件是 JSON 数组，每项包含相对文件路径 `path` 和预期的 `artworkID`，库外卡填 `null`。仅使用可在本地评测的已校正单卡正面。按物理卡和产品家族分离调参与验收集，脚本只输出汇总计数和耗时，不保存查询图或查询向量。

默认构建只随包提供识别模型。私人卡包由机主通过「文件」导入。原始数据库、映射表、评测样本、私人包均不进入 Git。若已有确认可以分发的版次，以 `--approved 本地清单.json` 指定允许使用的源文件 SHA-256 字符串数组，重新构建并单独核验。在 Xcode Cloud 里设置受控 HTTPS 地址 `PURO_CARD_PACK_URL` 与锁定的整个包摘要 `PURO_CARD_PACK_SHA256`，构建脚本只接收 `approved` 包。两者都未配置时保留离线导入流程。用户拍卡不会请求构建地址。

### 本地基线

目录指纹 `603a45af3788`，每个范围 300 次合成查询。执行上面的评测命令时改用 `--count 300`。阈值由这一批模拟样本调整，数据只用于回归。最低入选相似度 0.65，自动回填要求不低于 0.96 且领先另一张卡面至少 0.25，还要通过局部分区复核，产品唯一且没有待复核标记。

| 范围 | 卡面数 | 产品数 | 首位正确 | 前三含目标 | 正确自动回填 | 移除目标后误回填 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 七行 | 686 | 689 | 284 | 300 | 11 / 11 | 0 / 300 |
| 全库 | 3,863 | 3,882 | 287 | 300 | 7 / 7 | 0 / 300 |

自动回填覆盖率仅约 3.7% 和 2.3%。其余查询交由用户选卡。相似度不代表正确概率。真实手机拍摄、独立库外卡、非银行卡、不同光照与 Core ML 设备耗时仍需另测。

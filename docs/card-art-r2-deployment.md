# Puro 卡库发布到 Cloudflare R2

发布机负责构建、签名和上传。iOS 只访问 `https://cards.hehanwei.top`，无需 VPS、数据库服务或客户端 R2 密钥。所有命令从仓库根目录用 Bash 运行，任一步失败就停止。

## 1. 一次性配置

- 使用专用桶 `puro-card-art`，在桶设置里将自定义域名 `cards.hehanwei.top` 绑定到桶。确认 HTTPS 可用。不要向桶上传私有文件。建议关闭未使用的 r2.dev 公共入口。
- 给发布机单独创建限此桶的对象读写令牌，需要列举、读取、写入和删除对象。将 S3 凭据写在 `~/.config/puro/r2.env`，执行 `chmod 600 ~/.config/puro/r2.env`。当前发布机已配置，以下仅供迁移时参考。每个值独立填写，文件不会执行变量替换。

```dotenv
R2_ACCOUNT_ID=<账户ID>
R2_ENDPOINT=https://<账户ID>.r2.cloudflarestorage.com
R2_BUCKET=puro-card-art
R2_PUBLIC_URL=https://cards.hehanwei.top
R2_ACCESS_KEY_ID=<访问密钥ID>
R2_SECRET_ACCESS_KEY=<访问密钥>
```

- 在 Cloudflare 缓存规则中对该主机的 `/v1/card-art/manifest.json` 跳过缓存，避免其他规则覆盖。脚本给清单设置 `no-cache, max-age=0, must-revalidate`，其余资源设置一小时。公网图片实测曾返回四小时，撤回时要单独清缓存。
- 当前发布机已安装环境。新机器可用以下命令安装发布依赖。

```bash
python3.11 -m venv local/card-art/r2
local/card-art/r2/bin/python -m pip install -r Scripts/card_art/requirements-publish.txt
```

**私密配置统一在 `~/.config/puro/` 管理。** 目录权限设为 700，私钥和凭据文件权限设为 600。在同一台发布机执行操作，加密备份整个目录。迁机时恢复原文件。旧 App 会拒绝新密钥的签名，不能重新生成生产密钥。

| 文件 | 用途 |
| --- | --- |
| `signing.pem`、`key.pub` | Ed25519 签名密钥对，只有公钥随 App 分发 |
| `r2.env` | R2 上传凭据和目标配置 |
| `identity.json`、`approved.json` | 卡片 ID 映射和获准发布的源图摘要 |
| `revocations.json`、`r2/` | 累计撤回记录、发布状态与断点校验记录 |

勿向 Git、App、工单或聊天粘贴任何私钥或令牌。脚本默认读取上述目录。体积较大的本地源图、构建缓存和可重建的公开产物仍在已忽略的 `local/card-art/` 下。

[Puro/CardArtService.json](../Puro/CardArtService.json) 已写入域名和公钥。Xcode Cloud 默认沿用仓库配置。如需覆盖，同时提供 `PURO_CARD_ORIGIN` 和 `PURO_CARD_PUBLIC_KEY`（key.pub 的内容）。不要把签名私钥或 R2 凭据放入 App 或 Xcode Cloud。

## 2. 本地验证

在同一个终端中设置路径，生成两张自制样卡。此步骤只在本地运行。

```bash
umask 077
CARDS="$HOME/.config/puro"
PY="$PWD/local/card-art/r2/bin/python"
DEMO="$PWD/local/card-art/demos/$(date -u +%Y%m%dT%H%M%SZ)"
"$PY" Scripts/card_art/publish.py demo --private-key "$CARDS/signing.pem" --output "$DEMO/public"
bash Scripts/deploy-card-art.sh --source "$DEMO/public" --dry-run
```

如要让 iPhone 联调样卡，可在首次正式发布前单独去掉上述命令中的 `--dry-run`。这会公开两张样卡并切换线上清单。已有正式卡库时不要这样做。

## 3. 从私有资料构建已审核的索引目录

按[卡库工具说明](../Scripts/card_art/README.md)准备私有数据库、索引依赖、模型和特征缓存。将获准公开展示、制作缩略图、提供识别特征和客户端缓存的图片源文件 SHA-256 填入 `$CARDS/approved.json`，格式是小写的 64 位十六进制字符串组成的 JSON 数组。单独保存审核凭据。索引工具不会代替人工授权审核。

下面以已缓存特征的 `all` 全库为例。在 `local/card-art/py311` 安装索引工具依赖。首次生成特征时按工具说明构建缓存，缺少特征不能直接运行 `--cached`。若换范围，也要换下方指针文件名。

```bash
local/card-art/py311/bin/python Scripts/card_art/index.py --cached --scope all --approved "$CARDS/approved.json"
SOURCE=$(python3 - <<'PY'
import json
from pathlib import Path
base = Path("local/card-art/index")
folder = json.loads((base / "all-approved.json").read_bytes())["directory"]
print((base / folder).resolve())
PY
)
local/card-art/py311/bin/python Scripts/card_art/index.py --verify "$SOURCE"
```

确认上一步构建成功、`SOURCE` 指向本次的 `approved` 目录。备份 `~/.config/puro/identity.json`，以后沿用已有产品和版次的 UUID。保留每次可发布的索引目录及审核记录以便回退。不要把私有数据库、审批表、内部索引目录、识别样本或发布私钥作为站点资源发布。

## 4. 构建正式版本

沿用第 2 节的 CARDS、PY 和第 3 节的 SOURCE。每次发布使用新目录。首次发布可以没有撤回文件，此后请确认沿用最新记录。

```bash
RUN="$PWD/local/card-art/releases/$(date -u +%Y%m%dT%H%M%SZ)"
REVOKE=()
if [[ -f "$CARDS/revocations.json" ]]; then
  REVOKE=(--revocations "$CARDS/revocations.json")
fi
"$PY" Scripts/card_art/publish.py build --source "$SOURCE" --confirm-public \
  --private-key "$CARDS/signing.pem" --output "$RUN/public" "${REVOKE[@]}"
"$PY" Scripts/card_art/publish.py verify --root "$RUN/public" \
  --public-key "$CARDS/key.pub" --save-revocations "$RUN/revocations.json"
bash Scripts/deploy-card-art.sh --source "$RUN/public" --dry-run
```

检查输出的数量、有效期及审核范围。自动匹配默认关闭，真机评估合格后才考虑添加 `--allow-automatic`。

## 5. 发布和验收

以下命令会切换正式清单。保留 RUN 目录以便原样重试。

```bash
bash Scripts/deploy-card-art.sh --source "$RUN/public" &&
  install -m 600 "$RUN/revocations.json" "$CARDS/revocations.json"
```

脚本验证签名与 App 配置，上传缺少的资源并回读校验，最后有条件地写入清单。确认输出 `Public HTTPS manifest verified`。也可手动比对公网返回内容。

```bash
curl -fsS https://cards.hehanwei.top/v1/card-art/manifest.json -o "$RUN/live.json" &&
  cmp "$RUN/live.json" "$RUN/public/v1/card-art/manifest.json"
```

### 准备下一版 App 的内置索引

在正式发布并验证成功后，若要让新安装的 App 离线使用本次数据，在清单仍有效时执行以下命令。只续签清单且内容不变时可保留原内置索引。

```bash
"$PY" Scripts/card_art/bundle.py "$RUN/public"
```

脚本用 `Puro/CardArtService.json` 中的公钥验签并核对公开文件，原子替换 `Puro/CardArtIndex.plist`。将这个文件和 App 代码一起提交，保持构建时验签公钥一致。它仅含签名清单、公开目录、向量和分区特征。图片、数据库和发布密钥都不进 App。Xcode 同步的 Puro 目录会包含该资源。

新装后先断网，直接打开借记卡、信用卡的手动查找和相机，确认无需设置或等待索引下载。联网后检查缩略图与清晰图，再断网重开验证已缓存卡面。按[发布检查清单](release-checklist.md)检查归档。

远端清单仍按原有效期验签。内置资源由 App 随版本分发，使用原签名校验完整性，独立于远端清单的七天刷新周期。设备收到的撤回记录和单图授权截止时间也会限制内置版本。新版下载中断时保留可用版本，远端目录过期时可退回未被撤回的内置目录。

## 6. 更新、撤回与恢复

- **续签**。清单默认有效 7 天。即使内容不变，建议每 5 天用相同的已审核 SOURCE 重做第 4、5 节。无需重新提取特征。当前未设置定时任务。
- **撤回**。从审核范围移除目标，重建索引。在 `$CARDS/revocations.json` 的 `revokedArtworkIDs` 和 `revokedHashes` 数组中累加需撤回的版次 ID 和图片摘要，包含共用图片的关联版次。发布后在 Cloudflare 对撤回的图片和旧目录、索引 URL 执行自定义缓存清除，并检查旧 URL。对象令牌不会清除 CDN 缓存。离线设备在下次成功刷新前无法得知新撤回。涉及内置资源时应同步更新下一版 App 的内置索引。
- **失败重试**。上传中断后用原发布目录重试，脚本会比对已通过 SHA-256 校验的对象和桶中现有的 ETag。若提示 R2 已更新但公网验证失败，先检查域名、缓存规则和网络，使用同一 RUN 重跑第 5 节。若线上清单和本地状态不一致，检查是否有其他机器发布，恢复匹配的状态备份。不要清空发布记录或强制覆盖。
- **回退**。选择历史审核快照，剔除已撤回内容并沿用最新撤回记录，重新签发后发布。旧清单不能直接覆盖新版。普通更新中旧资源会保留到引用它们的清单过期，后续发布时清理。

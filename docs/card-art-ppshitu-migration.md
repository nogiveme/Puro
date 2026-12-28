# 银行卡识别迁移记录 · PP-ShiTuV2

**当前状态**　客户端、随包索引与 R2 已统一使用 PP-ShiTuV2。3,863 个卡面和 3,882 个产品的 ID、顺序及图片引用均未改变。在线服务只维护一个版本。实拍精度、苹果设备延迟和 Core ML 运行结果待验收。

## 迁移前

```mermaid
flowchart TB
    subgraph app["旧版 iPhone"]
      A[相机或相册] --> B[Vision 四角检测与透视校正]
      B --> C[长边对齐 · 灰色填充到 224 × 224 · 双方向]
      C --> D[DINOv2-S/14 · Core ML]
      D --> E[384 维归一化向量]
      E --> F[全库点积 · 按卡面合并方向]
      C --> G[8 × 5 区域摘要]
      G --> H[候选门槛与自动确认规则]
      F --> H
      H --> I[候选选择或手动查找]
    end
    J[随包 CardArtIndex.plist] --> K[兼容性校验与本地索引]
    L[在线 v1 签名清单和资源] --> K
    K -->|384 维 FP16 索引| F
    K -->|区域摘要与阈值| H
```

旧版随包清单关闭自动确认。区域摘要只参与自动确认的否决，不能重排。模型在 App 内，在线服务分发目录、特征索引和展示资源。参考 [CardArtStore](../Puro/Services/CardArt/CardArtStore.swift)、[CardIndex](../Puro/Services/CardArt/CardIndex.swift)、[服务配置](../Puro/Services/CardArt/CardServiceManifest.swift)。

## 迁移后

```mermaid
flowchart TB
    subgraph build["离线构建与发布"]
      P[原始正面图库和稳定卡面 ID] --> R[按统一规范预处理并编码]
      M[PP-ShiTuV2 轻量特征模型] --> N[转换与数值验证]
      N --> R
      R --> S[生成 512 维索引 · 签名]
      S --> T[随包签名索引]
      S --> U[R2 清单与资源]
    end
    subgraph app["新 iPhone 客户端"]
      A[预览或手动拍摄] --> B[只截取当前取景框]
      B --> C[缩放至 224 × 224 · 双方向]
      AA[相册] --> AB[选择单个卡面区域] --> C
      C --> D[PP-LCNetV2 · Core ML]
      D --> E[512 维归一化向量]
      E --> F[全库点积 · 按卡面合并]
      K[核验版本与签名 · 装载完整索引] --> F
      F --> H[同卡种候选 · 按设计去重]
      H --> J{是否达到核对条件}
      J -->|是| I[用户核对最多三张卡面]
      J -->|否| L[重新拍摄或手动查找]
    end
    N -->|模型随 App 发布| D
    T --> K
    U --> K
```

照片和查询向量留在设备上。用户需要查看卡图时，客户端按内容哈希读取缓存或请求对应 JPEG。数据飞轮仅记录在[未来工作](card-art-future.md)。

## 模型和匹配规则

- 相机按可见取景框裁切。矩形与边缘检测辅助判断横竖方向、变焦和稳定性，缺角仍能匹配。相册在编码前选一个区域，有可靠四角时可矫正，否则使用完整卡图或中心框。每帧只检索一个区域，不根据检索结果再裁切或自动拍照。
- [CardCaptureGate](../Puro/Features/CardScanner/CardCaptureGate.swift) 要求手动拍摄或相册的同类首选至少为 0.50。实时预览需要连续两帧同款并达到 0.50，未定位边界时两帧门槛为 0.75，连续三帧同款且均达到 0.50 也可核对。稳定卡面持续至少四帧且满 0.8 秒仍不可信，进入重新拍摄或手动查找。无卡面且无候选的空镜头继续取景。以上为初始经验值。
- 模型加载时使用固定合成像素与 ONNX 参考向量自检。默认计算配置未通过时，仅对合成输入验证 CPU 配置。余弦必须达到 0.999，两种配置都失败则提示模型不可用。该检查不包含相机取景、颜色转换或图库检索。
- 模型采用 PP-LCNetV2 base 检索特征。Paddle 原始下载地址在本次环境中不可用，采用 [DEEPX 模型说明](https://github.com/DEEPX-AI/dx-modelzoo/blob/e5ecaf0909839a5182be3b40815c7b6794ca05c7/src/dx_modelzoo/models/cv/visual_place_recognition/pp-shitu/pp-shituv2-feature-extraction_224x224.yaml) 中指向 `general_PPLCNetV2_base_pretrained_v1.0_infer` 的 ONNX 导出。转换记录和许可见 [PP-ShiTuV2-License.txt](../Puro/PP-ShiTuV2-License.txt)。未与原始 Paddle 权重直接对照，正式分发前需复核来源和授权。
- [CardPixels](../Puro/Services/CardArt/CardPixels.swift) 将竖卡顺时针转正，用双线性插值把整张卡缩放到 224×224，不裁角。224 是该导出模型的固定输入尺寸。[Paddle 配置](https://github.com/PaddlePaddle/PaddleClas/blob/release/2.6/deploy/configs/inference_general.yaml) 和两端使用的预处理都应在换模型时复核。Core ML 的 `pixels` 为 Float32、NHWC、RGB、0～255。模型内除以 255，按均值 (0.485, 0.456, 0.406) 和标准差 (0.229, 0.224, 0.225) 做一次标准化。
- [CardArtStore](../Puro/Services/CardArt/CardArtStore.swift) 将正向及旋转 180° 的图分别编码，读取 512 维 `embedding` 并 L2 归一化。[CardIndex](../Puro/Services/CardArt/CardIndex.swift) 加载时把小端 FP16 向量转为 Float32 并重新归一化。每次查询每个方向约 198 万次乘加，使用 Accelerate 全库点积计算精确余弦相似度，避免近似检索额外漏召回。
- 每个卡面取两个方向的最高分，同分按目录顺序。最低候选分暂设 0.50，只展示所选卡种中最多三个不同卡面，共用卡面的产品由用户核对。若全库第一名属于另一卡种，提示冲突并取消默认选择。无同种候选时提示核对卡种或手动查找。分数未经实拍校准，不显示概率。所有结果都需确认，移除旧自动确认和只供其使用的区域摘要。

|资源|旧版|当前版本|
|---|---:|---:|
|Core ML 源包|41.4 MiB|8.8 MiB|
|向量文件|384 维，2.83 MiB|512 维，3.77 MiB|
|随包索引含目录及清单|5.57 MiB|5.87 MiB|

以上是源码资源大小，App Store 安装体积需实测。

## 建库与验证

日常构建直接使用仓库中的模型与索引。只有重新建库才需要以下离线环境。使用 Python 3.12，准备 `local/card-art/cards.sqlite3`、本机 `~/.config/puro/` 下的 `identity.json`、`approved.json`、`revocations.json` 和与 App 公钥对应的 `signing.pem`。脚本从已签名目录恢复原顺序，只处理已批准的图片，缺少映射、向量异常或有撤销冲突时停止。签名私钥和原始图库不进入 App。

```sh
S=local/card-art/shitu
python3.12 -m venv "$S/venv"
. "$S/venv/bin/activate"
python -m pip install -r Scripts/shitu/requirements.txt
curl --fail --location https://sdk.deepx.ai/modelzoo/onnx/pp-shituv2-feature-extraction_224x224.onnx -o "$S/shitu.onnx"
python Scripts/shitu/export.py
python Scripts/shitu/gallery.py
OPENBLAS_NUM_THREADS=1 python Scripts/shitu/compare.py
python Scripts/shitu/release.py
```

[encoder.py](../Scripts/shitu/encoder.py) 锁定 ONNX 的 SHA-256。[export.py](../Scripts/shitu/export.py) 将算子映射为 Core ML ML Program，权重为 FP16。[release.py](../Scripts/shitu/release.py) 在工作目录生成签名随包索引，不执行部署。若更新 App，成对替换模型与索引后检查仓库内产物。

```sh
cp -R "$S/CardEncoder.mlpackage/." Puro/CardEncoder.mlpackage/
cp "$S/CardArtIndex.plist" Puro/CardArtIndex.plist
python Scripts/shitu/verify.py
```

[verify.py](../Scripts/shitu/verify.py) 校验签名、目录、向量、模型元数据与抽样行映射，并读回 Core ML 图和 FP16 权重，用 ONNX Runtime 在 FP32 下重算。16 个卡面加一个合成探针的最低余弦为 0.9999517。这项检查不能代表苹果设备推理。

## 合成回归结果

[compare.py](../Scripts/shitu/compare.py) 按获批原图哈希排序，取前若干不同卡面，对标准图做边缘裁切、调色和白色条带遮挡。首次比较用 256 张图各自建库、单方向查询。224×224 整图缩放、等比例补灰、320×200 整图缩放的第一名命中分别为 256、255、256 次。320×200 只在实验中修改了 ONNX 输入形状，客户端使用原模型的 224×224。

完整图库回归用 512 张合成查询，按双方向最大分排序。未应用卡种过滤，同分按最不利排名统计。

|最低分|正确卡面进入前 1|前 3|前 20|
|---|---:|---:|---:|
|无限制|486|510|512|
|0.50|485|509|511|
|0.65|477|500|501|

同源图扰动测试缺少实拍和库外样本，不能估算真实 precision、误接受率或证明优于 DINOv2。0.50 仅为首版候选门槛。

## R2 发布

客户端只使用 [卡面服务清单](https://cards.hehanwei.top/v1/card-art/manifest.json)。路径中的 `v1` 是服务地址，清单固定为格式 3。清单里的模型标识、预处理版本、维度必须与 App 一致。签名校验发布来源，哈希校验目录、向量和图片。客户端拒绝任何不匹配的清单，更新失败时使用未撤销的可用快照或随包索引。

[deploy.py](../Scripts/shitu/deploy.py) 从 App 的 `CardArtIndex.plist` 读取签名发布物，适用于图片集合保持不变的索引更新。需要本机 `~/.config/puro/r2.env` 和同目录 `r2/` 下的发布记录。默认只检查，发布时按清单的 ETag 条件写入，避免覆盖并发更新。

```sh
python Scripts/shitu/deploy.py
python Scripts/shitu/deploy.py --apply
```

显式加 `--prune` 才会清理上次发布记录中的过时索引文件。清理前，脚本从公开地址校验新目录、向量、抽样图片和清单，只删除 ETag 仍与记录一致的对象。此次原址替换已完成清理。仍依赖旧清单的开发构建需要更新。

在线清单签发后七天过期。续签时用同一份向量运行 `release.py`，将生成的索引复制到 `Puro/CardArtIndex.plist`，执行 `verify.py` 再发布。随包索引不受在线清单七天有效期限制，仍受单项有效期和撤销约束。未缓存的展示图需要网络。

公开域名复核时，默认 Python urllib 请求曾收到 403。发布脚本使用明确的 User-Agent，复核时模拟 iOS 请求头也能读取新资源。实机仍需验证网络行为。

## App 发布前验收

1. 在 Xcode 运行完整测试，重点看 `CardIndexTests.testCoreMLProbeMatchesPython` 的余弦至少为 0.999。实机核对色彩、竖卡和反向拍摄，测双方向延迟 P95、启动耗时与峰值内存。
2. 用同批独立实拍样卡对照两版，覆盖近似版、反光、低纹理、竖卡和库外款。分别统计库内前三命中、库外误推荐和人工纠正率，再校准候选门槛。
3. 在测试环境验证新装离线检索、清单过期、撤销、下载中断、手动查找及已选卡面显示。验证线上资源和 App 的公钥一致。

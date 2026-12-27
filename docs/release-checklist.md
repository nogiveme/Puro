# Puro 发布检查清单

## 检查 App 图标和发布标签

已确认使用[深灰底、白色双环和方孔圆形的新图标](../Puro/Assets.xcassets/AppIcon.appiconset/Puro.png)。`build-13` 对应的提交 `5f84a04` 使用了限定路径的提交命令，漏掉了已暂存的图标，因此该版本仍显示深蓝底的字母 P。

[Xcode 工程](../Puro.xcodeproj/project.pbxproj)的 Debug 和 Release 都使用 `AppIcon`。[资源配置](../Puro/Assets.xcassets/AppIcon.appiconset/Contents.json)指向同目录的 `Puro.png`，尺寸为 1024 × 1024。

- [x] **提交前**，确认暂存区图标的 Git 对象 ID 为 `f1898a8d141bfd68014526b0f49882837d5b5a9c`。如果按路径提交或使用 `git commit --only`，务必把图标的完整路径列入本次提交。

  ```sh
  git rev-parse ":Puro/Assets.xcassets/AppIcon.appiconset/Puro.png"
  ```

- [ ] **提交后、推送前**，检查实际提交中的图标。下面的结果应与上面的新图标 ID 一致。如果仍为 `bc449f89bfbe83d2825b568835fb00eba6d7ad1d`，说明打包时仍会使用旧图标，先补交 PNG。

  ```sh
  git rev-parse "HEAD:Puro/Assets.xcassets/AppIcon.appiconset/Puro.png"
  ```

- [ ] **发布时**，确认新的 `build-N` 标签指向已核对的提交。安装对应的 TestFlight 版本，在主屏幕核对图标后，记录首次包含新图标的标签并将本项标为完成。

## 尚待真机验收

- [ ] 在小屏 iPhone 和 iPad 上检查明暗主题、大字号和金额隐藏。连续拖动资产分配抽屉，确认安全区无异色、图表文字清晰、拖动流畅。
- [ ] 按[部署手册](card-art-r2-deployment.md)核对 R2 自定义域名、线上清单和公钥，检查归档只包含客户端资源。在「卡面与存储」开启在线卡面，确认手动查找无需下载识别索引，首次识别后切到飞行模式测试横卡、竖卡、倒置卡和近似版本。每次稳定对齐只触发一次拍摄。拒绝相机权限后仍可手动查找，锁屏或切后台后取景内容应被遮住。
- [ ] 实拍目标为至少 50 种卡面各 3 次，前三候选命中率至少 95%，自动回填准确率至少 99%。另测至少 100 次库外卡、背面和非卡片，目标为零误回填。记录自动回填覆盖率及快门到显示结果的第 95 百分位耗时，预热后目标为 1 秒以内。模拟检索结果单独统计。
- [ ] 用旧账本副本核对迁移前后的逐笔金额、净资产、历史快照和付款绑定。验证跨分类、跨投资账户的同名分组互不影响，重复迁移和离线同步不产生重复记录。截图记账在对应功能发布时单独验收。

# 应用素材

[Info.plist](Info.plist) 定义应用标识、版本、最低系统要求和文件关联。[Mist.icns](Mist.icns) 是应用与边栏使用的图标。构建直接使用打包好的图标。如需为自己的分支制作图标，可用 `swift Tools/Icon.swift input.png output.icns` 打包透明 PNG。

## 合成试听曲

每首 FLAC 时长 14 秒，项目内各保留一份对应的原始 `cover.jpg`。构建时脚本还会为应用界面生成兼容原有资源名的副本。

| 专辑 | 曲目 | 采样率 | 界面资源名 |
| --- | --- | --- | --- |
| 潮汐之间 | 远岸 | 44.1 kHz | Sunset.jpg |
| 余温 | 迟来的夏天 | 48 kHz | Amber.jpg |
| Still in Bloom | Calla | 96 kHz | Blue.jpg |

[界面截图](../docs/images)取自使用合成试听曲的离屏测试。更新素材前，请确认可以公开分发，并检查图像内容、元数据与音频标签。只为已审核的文件更新[公开清单](../Scripts/public-files.txt)中的 SHA-256。构建脚本按文件名复制资源，新增试听曲时需同步更新脚本。

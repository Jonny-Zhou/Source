# EraseGo

本地图片消除工具：照片只在本机处理，不上传、不统计、无账号。

- 消除引擎：MI-GAN 512（Picsart AI Research，MIT 许可）CoreML 内置 + Telea 传统算法
- 主体识别：系统 Vision 前景实例分割 + 人物分割 + 文字识别
- 工具：画笔 / 智能点选 / 套索 / 线条 / 印章 / 橡皮擦 / 快速修复，保护主体开关默认开
- 导出：JPG / PNG / HEIC / TIFF + 质量 + 尺寸；另存为副本 / 修改原图 / 复制到剪贴板 / 打开方式；EXIF 与原图一致

模型文件 `EraseGo/MIGAN512.mlpackage` 来源：MI-GAN（Sargsyan et al., ICCV 2023）Places2 512 权重，经 CoreML fp16 转换，MIT 许可。

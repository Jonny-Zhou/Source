# DeskTidy

zContainer 桌面整理工具。

## 功能

- 一键整理 ZC 桌面：iOS 应用排在前面、安卓应用跟在后面，各自按名称排序
- Dock 与文件夹不动

## 说明

独立应用，装进 zContainer 当客体使用。通过 Zeus 应用组通道向宿主发送整理请求（`zContainer/DesktopOrganize/request.json`），宿主执行布局重排后回写结果。

最低系统 iOS 17。

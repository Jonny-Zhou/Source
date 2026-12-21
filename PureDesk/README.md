# PureDesk

纯桌面：全调用 iOS 系统组件与特性，逐项照官方规格量测表实现（见 SPEC.md）。

- 系统玻璃 glassEffect（iOS 26+）/ 系统材质回退，系统菜单与弹窗，系统动画曲线
- 分页桌面、今日视图、App 资源库、聚焦搜索
- 文件夹（合并/改名/移出）、小组件 2×2 与 4×2、抖动编辑
- Dock（设置 / AltStore / Muse / 微信，真跳转）
- 角标、通知横幅演示、壁纸、图标外观档

构建走 GitHub Actions `build-puredesk.yml`，下限 iOS 16.0。

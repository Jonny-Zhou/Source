# DeskTidy 宿主配合协议（v1）

通道：Zeus 应用组共享容器（`group.app.reiko.zeus.<team>`），与 SourceBox 同路。

## 请求（DeskTidy → 宿主）

路径：`<group>/zContainer/DesktopOrganize/request.json`

```json
{ "id": "<uuid>", "mode": "iosFirstByName", "ts": 1766240000.0 }
```

## 结果（宿主 → DeskTidy）

路径：`<group>/zContainer/DesktopOrganize/result.json`

```json
{ "id": "<uuid>", "ok": true, "message": "整理完成", "ts": 1766240005.0 }
```

## 宿主需实现

1. 监听 `DesktopOrganize/request.json`（文件监听，或客体回前台/退出时检查新 id）。
2. 执行重排：桌面图标（不含 Dock、不含文件夹内应用）按 iOS 应用在前、安卓应用在后分组，各组按显示名称排序（中文按拼音/本地化排序），从第一页第一格起依次填充。
3. 写 `result.json`（id 与请求一致），失败时 ok=false 并给 message。
4. 幂等：同一 id 只执行一次。

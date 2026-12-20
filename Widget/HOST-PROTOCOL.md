# Widget 宿主配合协议

通道：Zeus 应用组共享容器（`group.app.reiko.zeus.<team>`），与 DeskTidy / SourceBox 同路。

设计：宿主（ZC）提供小组件框架——桌面位置、续签通道、签名数据；
Widget 是独立应用，装进 zContainer 当客体使用，只读数据、发请求。

通道目录：`<group>/zContainer/SigningWidget/`

## 请求（Widget → 宿主）

路径：`<group>/zContainer/SigningWidget/request.json`

```json
{ "id": "<uuid>", "op": "listSignedApps", "ts": 1766240000.0 }
{ "id": "<uuid>", "op": "refreshAll", "ts": 1766240000.0 }
{ "id": "<uuid>", "op": "addWidget", "wide": false, "ts": 1766240000.0 }
```

- `listSignedApps`：查已签名应用，宿主回结果前先写好 `apps.json`。
- `refreshAll`：续签全部签名应用（走宿主既有续签通道），完成后更新 `apps.json`。
- `addWidget`：把签名小组件加到 ZC 桌面；`wide=false` 为 2×2，`wide=true` 为 4×2 横版。

## 结果（宿主 → Widget）

路径：`<group>/zContainer/SigningWidget/result.json`

```json
{ "id": "<uuid>", "ok": true, "message": "续签完成", "ts": 1766240005.0 }
```

失败时 `ok=false`，`message` 写给用户看的原因（Widget 直接显示）。

## 数据（宿主写，Widget 只读）

路径：`<group>/zContainer/SigningWidget/apps.json`

```json
{
  "updatedAt": 1766240005.0,
  "apps": [
    { "name": "微信", "bundleId": "com.tencent.xin", "daysRemaining": 5, "iconURL": "https://…" }
  ]
}
```

- `apps` 按剩余天数升序；Widget 最多显示 3 个。
- `daysRemaining` 为整数天数，≤0 表示已到期。
- `iconURL` 可为 null（Widget 显示通用图标）。

## 等待与超时

- `listSignedApps` / `addWidget`：Widget 最多等 20 秒。
- `refreshAll`：最多等 600 秒（续签慢），期间按钮转圈禁用。
- 超时或宿主回不支持时，Widget 提示「请先把 ZC 更新到 2.0.0.51」。

## 宿主需实现（ZC 2.0.0.51）

1. 监听 `SigningWidget/request.json` 新 id（文件监听，或客体回前台时检查）。
2. `listSignedApps`：写 `apps.json` 后回 `result.json`。
3. `refreshAll`：续签全部，更新 `apps.json` 后回结果。
4. `addWidget`：按 `wide` 把小组件放上桌面（桌面已有同尺寸小组件时的行为由宿主定），回结果。
5. 幂等：同一 id 只执行一次。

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
    { "name": "微信", "bundleId": "com.tencent.xin", "daysRemaining": 5,
      "refreshedAt": 1766153605.0, "expiresAt": 1766758405.0,
      "iconFile": "icons/com.tencent.xin.png", "iconURL": "https://…" }
  ]
}
```

- `apps` 按剩余天数升序；Widget 每页显示 3 个，分页箭头翻页。
- `daysRemaining` 为整数天数，≤0 表示已到期。
- `refreshedAt` / `expiresAt`（2.0.0.72 起）：签名跨度。Widget 按
  SideStore 的日历天数算法对当前时间现算剩余天数与圆环分数，
  快照稍旧天数也不停在旧值；缺失时退回 `daysRemaining` 与天数/7。
- `iconFile`（1.0.5 协议）：宿主把真实图标 PNG 写进
  `SigningWidget/icons/<bundleId>.png`，这里给相对路径；
  Widget 优先读它。宿主解析顺序：ZC 本地持有的应用图标 →
  zContainer 自身图标 → SideStore 库里关联的商店图标链接。
- `iconURL` 可为 null（Widget 显示通用图标）。注意 SideStore 的
  已安装应用表没有图标链接列，链接在关联的商店应用行上，
  宿主需关联读取，不能只查已安装表。

## 等待与超时

- `listSignedApps`（1.0.5 起）：Widget 最多发 3 次请求，每次等
  6 秒，补宿主漏掉的文件事件；三次都没等到结果时直读
  `apps.json` 快照并在界面标记「宿主未响应 · 显示最近数据」，
  快照也没有才提示更新 ZC。宿主明确回失败时不重试。
- `addWidget`：Widget 最多等 20 秒。
- `refreshAll`：最多等 600 秒（续签慢），期间按钮转圈禁用。
- 超时或宿主回不支持时，Widget 提示「请先把 ZC 更新到 2.0.0.51」。

## 实时刷新（1.0.5）

- Widget 打开、切回前台、手动刷新、下拉刷新都会发
  `listSignedApps`，宿主现读 SideStore 库回写 `apps.json`。
- Widget 在前台时每 2 秒看 `apps.json` 的修改时间+大小，
  变了就重读（宿主续签完成、回前台重读都会重写快照）；
  每 30 秒再发一次现读请求。
- 续签完成后 Widget 再现读一遍对齐。

## 宿主需实现（ZC 2.0.0.51）

1. 监听 `SigningWidget/request.json` 新 id（文件监听，或客体回前台时检查）。
2. `listSignedApps`：现读 SideStore 库，写 `apps.json` 后回 `result.json`。
3. `refreshAll`：续签全部，更新 `apps.json` 后回结果。
4. `addWidget`：按 `wide` 把小组件放上桌面（桌面已有同尺寸小组件时的行为由宿主定），回结果。
5. 幂等：同一 id 只执行一次。
6. 写 `apps.json` 时一并写真实图标：PNG 落
   `SigningWidget/icons/<bundleId>.png`，条目带 `iconFile`；
   不在列表里的旧图标文件清掉。图标链接从 SideStore 库的
   商店应用关联行读（已安装表本身没有这一列）。

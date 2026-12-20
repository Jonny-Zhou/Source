# DeskTidy 宿主配合协议（v2）

通道：Zeus 应用组共享容器（`group.app.reiko.zeus.<team>`），与 SourceBox 同路。

设计：宿主只开通用桌面接口（查应用、设布局），整理逻辑全在 DeskTidy 侧。
DeskTidy 是独立应用，装进 zContainer 当客体使用。

## 请求（DeskTidy → 宿主）

路径：`<group>/zContainer/DesktopOrganize/request.json`

查应用与当前布局：

```json
{ "id": "<uuid>", "op": "listApps", "ts": 1766240000.0 }
```

设布局（dock 不传 = 不变）：

```json
{
  "id": "<uuid>",
  "op": "applyLayout",
  "layout": {
    "pages": [["app:<key>", "settings", "folder:<fid>"], ["sidestore"]],
    "folders": { "<fid>": { "name": "社交", "items": ["app:<key>"] } }
  },
  "ts": 1766240000.0
}
```

itemId 格式：`"app:<key>"` | `"settings"` | `"sidestore"` | `"folder:<fid>"`。
DeskTidy 新建文件夹的 fid 用 `"dt-<uuid>"` 小写。

## 结果（宿主 → DeskTidy）

路径：`<group>/zContainer/DesktopOrganize/result.json`

```json
{ "id": "<uuid>", "ok": true, "message": "整理完成", "ts": 1766240005.0 }
```

listApps 成功时另带 data：

```json
{
  "id": "<uuid>",
  "ok": true,
  "message": "...",
  "ts": 1766240005.0,
  "data": {
    "hostVersion": "2.0.0.51",
    "apps": [
      {
        "key": "<key>", "name": "微信", "bundleId": "com.tencent.xin",
        "isAndroid": false, "installedAt": 1766000000.0,
        "lastLaunchedAt": 1766200000.0, "launchCount": 12,
        "category": "public.app-category.social-networking"
      }
    ],
    "layout": {
      "pages": [["app:<key>", "settings"]],
      "dock": ["app:<key>"],
      "folders": { "<fid>": { "name": "社交", "items": ["app:<key>"] } }
    }
  }
}
```

- `installedAt` / `lastLaunchedAt` 为 epoch 秒，可为 null；`launchCount` 从 ZC 2.0.0.51 起统计。
- `category` 为 iOS 的 LSApplicationCategoryType，可为 null。

## 宿主校验（applyLayout）

DeskTidy 发送前已做同样校验，宿主仍应校验并在失败时回 ok=false + message：

1. 每个应用恰好出现一次（pages + folders + dock 合计）。
2. settings / sidestore 恰好一次。
3. 文件夹内只能放 app: 项。
4. pages 引用的 folder 必须在 folders 表里；folders 表里的文件夹必须被引用。
5. 页溢出宿主自动顺延（DeskTidy 按原页面容量切页，溢出多出一页）。

## 宿主需实现

1. 监听 `DesktopOrganize/request.json`（文件监听，或客体回前台/退出时检查新 id）。
2. listApps：回当前全部应用（含 iOS 与安卓）与当前布局（pages / dock / folders）。
3. applyLayout：校验后应用新布局（dock 不变），回写 result.json。
4. 幂等：同一 id 只执行一次。DeskTidy 等结果最多 20 秒，
   超时或宿主回不支持时提示用户把 ZC 更新到 2.0.0.51。

## v1 兼容

v1 的 `{ "mode": "iosFirstByName" }` 请求已被 v2 取代；只实现 v1 的宿主
对 v2 请求不回结果，DeskTidy 1.1.0 会提示更新 ZC 到 2.0.0.51。

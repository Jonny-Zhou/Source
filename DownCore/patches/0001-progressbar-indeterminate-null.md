# 0001 ProgressBar indeterminate drawable 返回 null

- 补丁：`0001-progressbar-indeterminate-null.patch`
- 上游基准：`a1c8039673101202e96566110d407ff9408cd3a1`
- 文件：`src/java-framework/src/android/widget/ProgressBar.java`
- 状态：已备，未构建发布

## 根源

Husk 的 `ProgressBar.getIndeterminateDrawable()` 在主题没给 indeterminate drawable 时凭空返回 `ColorDrawable(0)`。Material 进度指示器样式把该属性设为 `@null` 并在自己的 getter 里强转自家 drawable 类型；AOSP 此时返回 null，强转安全，Husk 返回 ColorDrawable 后强转抛 `ClassCastException`，布局 inflate 阶段整页崩。代表案例：`com.fongmi.android.tv` 的 CircularProgressIndicator。

## 修改

主题没给（或 `@null`）时返回 null，与 AOSP 一致；主题给了真实 drawable 时仍返回该 drawable。CircularProgressIndicator 与 LinearProgressIndicator 共用同一路径，一处修复两者都受益。

## 测试

1. TV APK（`com.fongmi.android.tv`）冷启，应越过 HomeActivity 的 inflate 进入主界面。
2. 回归此前能跑的轻应用，确认进度条和加载圈正常。
3. 找含 LinearProgressIndicator 的应用验证线性进度条。

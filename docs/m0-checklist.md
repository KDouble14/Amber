# M0 真机验收清单

目标机型：Android 14（API 34），有 Google 服务（ML Kit 中文 OCR 走打包模型，不依赖 GMS，但更稳）。
每一项标 ✅ / ❌ / ⚠️（机型相关）并记下机型和 ROM。出现 ❌ 的项按「备注」里的回退方案处理。

## A. 权限与原图引用（最关键）

| # | 场景 | 期望 | 备注 |
|---|---|---|---|
| A1 | 安装后首次「添加照片」 | 弹出系统 Photo Picker，App 没有弹出任何权限对话框 | Android 13+ 原生 Picker，不需要 `READ_MEDIA_IMAGES` |
| A2 | 一次选 100 张 | 全部进入图库，顶部显示「正在导入 n/100」 | `EXTRA_PICK_IMAGES_MAX` 被系统限制为 100；超过 100 张请分批 |
| A3 | 选 2 张 → 杀进程 → 重新打开 → 打开详情看大图 | 大图仍能显示（不是缩略图回退） | 依赖 `takePersistableUriPermission`，Photo Picker 返回的 Intent 带 persistable 标志（AOSP `PickerResult` 已核实） |
| A4 | **重启手机** → 打开 App → 看大图、OCR | 同 A3 | 这是 M0 的核心判定 |
| A5 | 设置 → 原图读取授权 | 显示 `N / 512` | 系统上限 512，超出会静默淘汰最旧的。⇒ 逐张选的不要超过 ~450 张；更多用 A11 的文件夹导入 |
| A11 | 添加照片 → 导入整个文件夹（相册分类）→ 在「文件」里选一个相册文件夹 → 允许 | 文件夹里所有照片（含子目录）进入图库；设置页「添加照片」里出现该文件夹及张数；授权计数只 **+1** | `ACTION_OPEN_DOCUMENT_TREE`，整棵树 1 条持久授权。只对"以文件夹形式存在的相册"有效；Android 11+ 不能选存储根目录和 Download 根 |
| A12 | 往该文件夹里新增一张照片 → 添加照片 → 重新扫描「xxx」 | 只新增那一张；没新照片时提示「没有新照片（已跳过 N 张已有的）」 | 按 URI 去重，不重新哈希 |
| A13 | 设置 → 该文件夹 → 移除文件夹 → 连照片一起移除 | 从它导入的照片从图库消失，授权计数 −1，系统相册原图不动 | 只移除文件夹时保留照片（之后会变"原图不可用"） |
| A6 | 用系统相册删除一张已添加的照片 → 打开琥珀 | 该条目角标「原图不可用」，详情显示缩略图 + 提示；标签/语义向量仍能搜到 | 懒检查：打开详情或刷新可用性时检测 |
| A7 | 在琥珀里长按照片 → 移除 | 系统相册原图仍在；设置页授权计数减 1 | `releasePersistableUriPermission` |
| A8 | 设置 → 改用文件选择器（SAF）→ 添加 | 弹出 DocumentsUI / 文件管理器；多选可用 | 适合云相册目录或 Picker 不可用的机型 |
| A9 | SAF 路径重复 A3/A4 | 同 A3/A4 | ⚠️ 不同 ROM 的 DocumentsUI 行为可能不同，记录机型 |
| A10 | 卸载重装 App | 图库为空，需要重新添加 | 所有 URI 授权随卸载释放，属预期 |

## B. 解码与缩略图

| # | 场景 | 期望 | 备注 |
|---|---|---|---|
| B1 | 添加竖拍照片（EXIF Orientation=6） | 网格与详情里方向正确 | API 28+ 走 `ImageDecoder` 自动应用 EXIF |
| B2 | 添加 HEIC（iPhone 导出） | 可生成缩略图；详情大图可看 | HEIF 解码需 Android 9+；⚠️ EXIF via FileDescriptor 对 HEIC 的影响待验证 |
| B3 | 添加大图（≥ 50 MP） | 不 OOM；缩略图 ≤ 640px | `ImageDecoder.setTargetSize` 直接按目标尺寸解码 |
| B4 | 添加动图 WebP / GIF | 缩略图是第一帧，不崩溃 | `decodeBitmap` 返回首帧 |
| B5 | 损坏文件 / 0 字节文件 | 导入报告标「失败」并给出原因，其他照片正常 | |
| B6 | 无网络状态（飞行模式）添加照片 | 缩略图、探测、EXIF 都正常 | 这些不依赖网络 |
| B7 | 详情 → 点图进全屏 → 双指缩放、双击放大 | 先出缩略图再出大图；底栏显示 `W × H · 大小`，12 MP 照片是完整分辨率 | 预览解码到原图尺寸、上限 4096px；临时文件在 `cache/amber-tmp/view_*.jpg`，退出即删 |
| B8 | 详情右上角分享 → 发送到微信 | 直接打开微信的选人界面；发出去的是原图 | 原图临时复制到 `cache/amber-tmp/share/` 经 FileProvider；没装微信退回系统面板 |
| B9 | 分享一张 > 10 MB 或 HEIC 的照片 | 提示「已转成 ≤ 4096px 的 JPEG」，微信里能正常收到 | 微信对大图 / HEIC 挑食 |
| B10 | 分享面板 → 更多分享… | 系统分享面板列出朋友圈 / QQ 等 | |

## C. 本地索引（离线）

| # | 场景 | 期望 | 备注 |
|---|---|---|---|
| C1 | 首次添加后（有网） | 顶部显示「下载 YOLO26n 模型 x%」，然后开始索引 | 模型来自 ultralytics 发布页（~10 MB int8 tflite）；下载失败会显示错误，可点「继续」重试 |
| C2 | 飞行模式下添加（模型已下过） | 标签识别与 OCR 正常完成 | 两者都离线 |
| C3 | 含猫/狗/车的照片 | 详情「识别到的物体」显示中文标签（猫、狗、汽车…）及置信度 | COCO 80 类 → 中文别名 |
| C4 | 含大段中文文字的截图 | 详情「识别到的文字」显示全文 | ML Kit Chinese |
| C5 | 索引中途按 Home 再回来 | 继续处理，不重复、不丢 | `pending/running` 状态在 DB |
| C6 | 索引中途杀进程再打开 | 自动续跑（启动时 `bootstrap` 调 `runPendingWork`） | |
| C7 | 搜索「猫」「guitar」「蛋糕」 | 命中对应照片，结果卡显示「标签：猫」 | 英文/中文别名都能命中 |
| C8 | 搜索截图里出现过的词 | 命中，显示「文字：…片段…」 | OCR LIKE |
| C9 | 搜索「猫」+ 日期「本月」 | 只返回本月拍摄的 | `COALESCE(taken_at, imported_at)` |
| C10 | 详情 → 右上角「重新索引」 | 三阶段重跑 | |

## D. 语义搜索（需要 PC）

| # | 场景 | 期望 | 备注 |
|---|---|---|---|
| D1 | 设置 → 填 `http://<IP>:8000` + token → 保存并测试 | 绿色「在线 · chinese-clip-vit-base-patch16 · cuda/cpu · xx ms」 | 先在电脑 `server\start.ps1` |
| D2 | 点「立即同步」 | 顶部进度「正在同步语义向量 n/m」；完成后角标消失 | 每批 8 张缩略图，原图不出手机 |
| D3 | 切「语义」搜「去年夏天的海边」 | 返回相似度排序的结果，显示「相似度 xx%」 | 词向量由 PC 算，排序在手机 |
| D4 | 电脑关机 → 语义搜索 | 明确提示「连不上 PC…本地搜索不受影响」；本地搜索照常 | 不阻塞 |
| D5 | 改了 server 的 `AMBER_TOKEN` | 同步报「PC 拒绝了 token」 | |
| D6 | 换了 PC 上的模型 | 同步时提示模型不一致 → 自动作废旧向量重算 | `embeddings.model` 一致性检查 |
| D7 | 电脑没开时添加照片 | 角标「待同步语义向量」；电脑开机后打开 App 自动同步 | |

## E. 隐私与安全

| # | 场景 | 期望 |
|---|---|---|
| E1 | `adb shell dumpsys package io.github.kdouble14.amber \| grep permission` | 没有 `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE` / `READ_MEDIA_VISUAL_USER_SELECTED` |
| E2 | `adb shell ls files/` （App 私有目录） | 只有 `amber.db`、`library/thumbs/*.jpg`；`cache/amber-tmp/` 在退出详情后为空 |
| E3 | 用抓包工具（如 HttpCanary）看手机流量 | 只与你的 PC 通信（`/health` `/embed/images` `/embed/text`），无其它上报 |
| E4 | `adb backup` | `allowBackup=false`，拒绝备份 |

## F. 性能 / 体积（记录数值即可）

| # | 指标 | 目标 |
|---|---|---|
| F1 | 100 张照片：导入（缩略图+探测）耗时 | 记录 |
| F2 | 100 张：YOLO + OCR 索引耗时 / 每张 | 记录；发热与耗电主观评价 |
| F3 | APK 大小（debug / release） | 记录 |
| F4 | 1,000 条向量语义搜索耗时 | 应在 100 ms 量级（纯 Dart 点积） |

## 已知待验证项（来自源码调研，见 `docs/plan.md` 附录）

- ⚠️ `ExifInterface(FileDescriptor)` 对 HEIC 的 `DateTimeOriginal` 读取 → B2 顺带验证详情里的拍摄时间
- ⚠️ `EXTRA_PICK_IMAGES_IN_ORDER` / `EXTRA_PICK_IMAGES_LAUNCH_TAB` 为 `@FlaggedApi`，部分 ROM 可能忽略 → 不影响功能
- ⚠️ Android 14「部分照片访问」（`READ_MEDIA_VISUAL_USER_SELECTED`）本项目**未采用**，因为它是权限请求；若 A5 的 512 上限成为实际瓶颈，再评估
- ⚠️ ML Kit 文字识别 SDK 自带 `com.google.android.datatransport.events` 本地事件库（私有目录 `databases/` 下可见）。模型是打包的、推理离线；但带 Google 服务的手机上 SDK 可能上报匿名使用指标 → E3 抓包确认，不接受的话换 PaddleOCR / ML Kit 的替代方案

## 模拟器预验收记录（雷电 9 · Android 9 / API 28 · x86_64，2026-12-30）

真机之前先在模拟器上过了一遍，以下为已验证项（真机仍需重跑，尤其是 A3/A4/A5）：

| 项 | 结果 | 备注 |
| --- | --- | --- |
| A8 | ✅ | Android 9 无 Photo Picker，走 SAF（DocumentsUI），`content://com.android.providers.media.documents/...`，持久化成功 |
| B6 | ✅ | 144×144 / 小图解码正常；大图 / HEIC 待真机 |
| C1/C2 | ✅ | YOLO26n 下载 + CPU（XNNPACK）推理正常；**GPU（OpenGL）delegate 在模拟器上会让整个 App ANR**，已默认关 GPU |
| C4 | ✅ | ML Kit 中文 OCR 用打包模型（`com.google.mlkit.dynamite.text.chinese` 本地版本），无需 Google 服务 |
| C6 | ✅ | 修复了「进程被杀后条目卡在 running 永不再处理」：启动时 `resetStaleRunning()` |
| D1 | ✅ | `在线 · chinese-clip-vit-base-patch16 · cpu · 26 ms`（填宿主机局域网 IP；`adb reverse` + 127.0.0.1 也可） |
| D2 | ✅ | 3 张 → 「上次同步：刚刚」，图库角标消失 |
| D3 | ✅ | 语义搜索返回「相似度 44% / 43% / 42%」排序结果 |
| E1 | ✅ | 声明权限仅 `INTERNET`（已移除 ultralytics_yolo 合并进来的 CAMERA / ACCESS_NETWORK_STATE 与 camera uses-feature） |
| E2 | ✅ | 私有目录 `files/amber.db`、`files/library/thumbs/*.jpg`；详情大图临时文件改到 `cache/amber-tmp/`，启动清空兜底 |

模拟器上发现并修掉的 bug：SQL 列名插值错误（导入直接失败）、YOLO GPU delegate 死循环（ANR）、`running` 状态残留、临时文件落在 `cache/` 根目录。

2026-12-31 补测（release 1.0.0，同一模拟器）：A11/A12/A13 文件夹导入 / 重新扫描 / 移除 ✅（导入 5 张 → 15 张，授权 12/512 → 移除后 11）；B7 全屏查看器 ✅（1338 × 727 原图尺寸）；B10 系统分享面板 ✅（B8 发送到微信需真机）；D2/D7 同步失败 → 「PC 同步失败 · 重试」→ 服务恢复后重试成功 ✅；设置页「诊断信息 → 复制」✅。

## 真机验收（vivo X100 Pro · V2324A · Android 14 · 有 Google 服务）

目标机型，上面所有 ⬜ 都要在这里跑一遍。装 `app-arm64-v8a-release.apk`（68 MB）；`adb install` 前在开发者选项里打开「USB 安装」，或直接用文件管理器点 APK。第一次打开 App **不要**给任何权限弹窗——它不该弹。

按这个顺序，每步出问题就 **设置 → 关于 → 诊断信息 → 复制** 把日志贴出来：

| # | 做什么 | 看什么 | 备注 |
|---|---|---|---|
| R1 | 图库 → 添加照片 → 选择照片 | 弹出的是 **Android 14 Photo Picker**（底部弹出的系统相册，不是「文件」） | 这是和模拟器完全不同的一条代码路径（`ACTION_PICK_IMAGES` + 持久授权） |
| R2 | 选 30 张（含 2 张截图、1 张竖拍、1 张 >10 MB）→ 导入完成 | 「正在导入 n/30」→ 索引进度 → 全部完成；没有失败项 | 记一下 30 张索引总耗时 |
| R3 | 杀进程 → 重新打开 → 点开一张看大图 | 大图出来（不是缩略图回退），双指缩放流畅 | |
| R4 | **重启手机** → 打开 App → 看大图、搜一张截图里的字 | 同 R3；本地搜索命中 | **M0 的核心判定**（A4） |
| R5 | 设置 → 原图读取授权 | `30 / 512` | |
| R6 | 文件管理器里建个文件夹放几张图 → 添加照片 → 导入整个文件夹 | 「文件」里能选到那个文件夹（不能选根目录 / Download 根）；导入成功，授权只 +1 | A11 |
| R7 | 分享 → 发送到微信 | 直接进微信选人界面；发出去的是原图 | B8；再试一张 HEIC 或大图看是否提示「已转成 JPEG」 |
| R8 | 设置 → PC 服务 → 填电脑 IP + token → 保存并测试 → 立即同步 | 「在线 · chinese-clip-vit-base-patch16」；同步完成 | 电脑先跑 `server\start.ps1`；手机和电脑同一 WiFi |
| R9 | 搜索 → 语义 → 「夏天的海边」「一张截图」 | 有结果、按相似度排序 | 短词 / 宽泛词也要有结果 |
| R10 | 设置 → 离线语义 → 从 PC 下载 → 加载 → 对齐 + 延迟测试 | 记下：加载 __ ms、单条 __ ms、内存 +__ MB、对齐 __ | 这是真 ARM64 的 M4 数据，模拟器数字不算 |
| R11 | 关掉电脑 → 搜索 → 语义 | 用端上模型仍能搜；本地搜索不受影响 | D4 + 离线语义 |
| R12 | 用系统相册删掉一张已导入的照片 → 打开琥珀 | 该条目角标「原图不可用」，详情显示占位；缩略图和搜索仍可用 | A6 |
| R13 | 搜「猫」「人」「车」各一次，搜截图里的一段文字 | 标签 / OCR 命中 | 记一下 YOLO / OCR 单张耗时（索引进度条上有） |
| R14 | 整体用 10 分钟（导入、滚动、搜索、看大图） | 不 ANR、不闪退、发热可接受 | 「GPU 加速」开关保持关 |

跑完把表格填上（✅ / ❌ + 数字），需要的话把诊断日志一起贴回来。

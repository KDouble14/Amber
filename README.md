# 琥珀 Amber

> 把想留下的瞬间封进琥珀，之后一句话找回来。

**琥珀**是一个 Android 14+ 的个人相册搜索 App（Flutter），只索引你**主动选中**的照片，不扫描整个相册、不复制原图、不申请全量相册权限。物体识别、中文文字识别和本地搜索全部在手机上离线完成；「一句话语义搜索」由你自己电脑上的 Chinese-CLIP 编码服务提供，电脑关机时本地搜索照常可用。

- 仓库：<https://github.com/KDouble14/Amber>
- 项目范围与设计依据：[`docs/plan.md`](docs/plan.md)（v0.2）
- 真机验收清单：[`docs/m0-checklist.md`](docs/m0-checklist.md)

## 它怎么工作

```
手机（琥珀 App）                                   你的电脑（server/，可选）
┌──────────────────────────────────┐              ┌──────────────────────────┐
│ 系统照片选择器 / SAF  ──选图──▶  content:// URI │              │ Chinese-CLIP (ViT-B/16)  │
│   │ 持久化读权限（不复制原图）    │              │                          │
│   ▼                              │   缩略图     │  POST /embed/images      │
│ ≤640px 缩略图  ───────────────────┼─────────────▶│  POST /embed/text        │
│   │                              │  HTTPS/HTTP  │  GET  /health            │
│   ├─▶ YOLO26n 物体标签（离线）    │  + Bearer    │                          │
│   ├─▶ ML Kit 中文 OCR（离线）     │  ◀───────────┤ 512 维 float16 向量        │
│   ▼                              │              └──────────────────────────┘
│ SQLite：media / objects / ocr / embeddings      │
│   ▼                              │
│ 搜索：标签 + 图片文字 + 日期（离线） │ 语义：词向量·图像向量 余弦 Top-N
└──────────────────────────────────┘
```

| 能力 | 在哪跑 | 需要网络 | 说明 |
|---|---|---|---|
| 物体标签（猫、车、蛋糕…COCO 80 类） | 手机 · YOLO26n int8 tflite | 首次下载模型 | `ultralytics_yolo`，自动下载 |
| 图片里的中文文字 | 手机 · ML Kit Chinese | 否 | 模型随 App 打包，不依赖 Google 服务 |
| 本地搜索 | 手机 · SQLite | 否 | 中文别名映射（「猫」→ cat）、OCR 关键词、日期范围 |
| 语义搜索 | 电脑编码 + 手机排序 | 同一局域网 | 图像向量存手机（float16，~1 KB/张），电脑关机只影响这一项 |

**存储原则**：原图始终留在系统相册。琥珀只保存 `content://` 引用、一张 ≤640px JPEG 缩略图（`library/thumbs/`）和索引。看大图时在 `cache/amber-tmp/` 生成 ≤2048px 的一次性临时文件，关闭页面即删，启动时清空。原图被删除/授权失效时，条目标为「原图不可用」，缩略图与索引仍可用。

## 仓库结构

```
amber/
├─ app/                     Flutter 应用（Android）
│  ├─ lib/
│  │  ├─ core/              float16 向量编解码、余弦、BERT WordPiece 分词器
│  │  ├─ models/            MediaItem、搜索模型
│  │  ├─ db/                SQLite schema + AmberDatabase（sqflite）
│  │  ├─ services/          导入 / 索引流水线 / embedding 同步 / 搜索 / PC 客户端 / 设置 / 端上 ONNX 文字编码器
│  │  ├─ providers/         Riverpod 状态层
│  │  └─ ui/                图库 · 搜索 · 详情 · 设置 · 关于
│  └─ android/app/src/main/kotlin/...
│     └─ AmberMediaPlugin.kt   选择器、文件夹导入、探测、EXIF、采样解码、SHA-256、URI 持久权限、分享
│        AmberOnnxPlugin.kt   ONNX Runtime 文字塔推理（离线语义，实验）
├─ server/                  FastAPI Chinese-CLIP 编码服务（Python 3.11–3.13）
│  ├─ app.py  clip_service.py  config.py  download_model.py  export_text_encoder.py  start.ps1  README.md
├─ scripts/setup-windows-toolchain.ps1   一键装 Flutter / Android SDK / JDK / Python（Windows）
└─ docs/plan.md  docs/m0-checklist.md  docs/semantic-threshold.md  docs/m4-offline-semantic.md
```

## 快速开始

### 0. 工具链（Windows）

已有 Java 17 与 Python 3.12 的话可以跳过大部分。脚本幂等，缺什么装什么（默认到 `E:\flutter`、`E:\android-sdk`，可改参数）：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup-windows-toolchain.ps1 -FlutterRoot E:\flutter -AndroidSdkRoot E:\android-sdk -JdkHome E:\java\java17 -PythonVersion 3.12 -AddToPath
flutter doctor          # 期望：Android toolchain ✓（Visual Studio ✗ 可忽略，不做 Windows 桌面）
```

### 1. 构建 APK

```powershell
cd app
flutter pub get
flutter build apk --release --split-per-abi   # 装手机用 arm64 那个：app-arm64-v8a-release.apk（约 68 MB）
# flutter build apk --release                 # 通吃包 app-release.apk（约 177 MB，含 4 种 ABI）
# flutter build apk --debug                   # 自测用
```

**签名**：release 包从 `app\android\key.properties` 读 keystore（`storeFile / storePassword / keyAlias / keyPassword`；也可用环境变量 `AMBER_KEY_PROPS` 指向这个文件）。这个文件和 keystore 本体都**不入库**——换机器时照着 `app\android\app\build.gradle.kts` 顶部的说明重新生成一份；找不到就自动退回 debug 签名（Gradle 会打一行 warn）。**以后升级安装必须用同一个 keystore 签名**，丢了只能卸载重装（图库引用随之丢失），请把两份文件备份到别处。没有开 R8 / 资源收缩——LiteRT、ML Kit、ONNX 都带原生库和反射，个人自装不值得冒这个险。

把 APK 传到手机安装。vivo（OriginOS）需要在开发者选项里打开「USB 安装」才能 `adb install`，否则报 `INSTALL_FAILED_USER_RESTRICTED`；直接用文件管理器点 APK 安装则只需允许「安装未知来源应用」。`applicationId = io.github.kdouble14.amber`，版本 1.0.0（versionCode 2）。

### 2. 手机上

1. 图库 → **添加照片** → 系统照片选择器（Android 13+，每次最多 100 张；或设置里改用文件选择器）。
   要一次导入整个相册，选 **导入整个文件夹（相册分类）**：在「文件」里选那个文件夹，里面的照片全部导入，只占 1 条授权，之后在图库或设置里**重新扫描**就能把新增的照片导进来。
2. 首次会自动下载 YOLO26n 模型（~10 MB），然后逐张做物体识别 + 中文 OCR；进度显示在图库顶部。
3. **搜索** Tab：切「本地」输入「猫」「蛋糕」或截图里的文字，可叠加日期；切「语义」输入一句话（需要先完成第 3 步）。
4. 点开照片：原图预览（上限 4096px，双指缩放 / 双击放大），右上角 **分享** → **发送到微信**（直接打开微信）或 **更多分享…**（系统面板）。超过 10 MB 或 HEIC 会自动转成 JPEG 再发。

### 3. 电脑上的语义编码服务（可选）

```powershell
cd server
.\start.ps1 -DownloadModel -PipIndex https://mirrors.aliyun.com/pypi/simple/
# 建 .venv、装依赖、下模型（默认先 ModelScope 镜像、失败再试 HF，约 1.5 GB）、生成 .env 并启动
```

首次会提示「请先修改 AMBER_TOKEN」而退出：编辑 `server\.env` 里的 `AMBER_TOKEN`（随便一串长随机字符串），再运行 `.\start.ps1`。然后手机 **设置 → PC 服务** 填 `http://<电脑局域网IP>:8000` 和 token → **保存并测试连接** → **立即同步**。之后打开 App 会自动把新照片同步成向量。

- 防火墙：首次启动 Windows 会询问，勾选「专用网络」；或手动 `New-NetFirewallRule -DisplayName "Amber CLIP" -Direction Inbound -Protocol TCP -LocalPort 8000 -Action Allow -Profile Private`
- 不在同一局域网：两端装 [Tailscale](https://tailscale.com)，手机填电脑的 Tailscale IP（`100.x.x.x`）
- GPU：默认 `cuda` 可用时用 CUDA，否则 CPU。GTX 1650 等 Turing 卡在 PyTorch 2.16 + cu132 下可用；若装不上 CUDA 版，见 `server/README.md` 的 cu126 回退方案。

### 4. 离线语义（实验，M4 spike）

电脑关机时语义搜索也能用：把 Chinese-CLIP 的**文字塔**导成 ONNX 放到手机上算查询向量（图像向量仍是电脑开机时同步的）。

1. 电脑：`cd server; .venv\Scripts\pip install onnx onnxscript onnxruntime; .venv\Scripts\python.exe export_text_encoder.py`（产物在 `app/assets/models/`，不进仓库）
2. 手机：**设置 → 离线语义（实验）** → 选模型（默认「混合」274 MB，对齐 0.997）→ **从 PC 下载** → **加载模型** → **对齐 + 延迟测试** → 打开「语义搜索优先用端上模型」
3. 之后搜索 Tab 的「语义」不再访问 PC。模拟器实测：加载 0.5 s、单条 16–22 ms、内存 +480 MB（fp16 版 +800 MB）。数据与决定见 [`docs/m4-offline-semantic.md`](docs/m4-offline-semantic.md)。

### 在模拟器上试（雷电 9 等）

```powershell
adb install -r app\build\app\outputs\flutter-apk\app-debug.apk   # 雷电开着 adb 时设备名一般是 emulator-5554
```

模拟器里选图走的是 SAF 文件选择器（Android 9 没有 Photo Picker），选共享文件夹里的图即可。PC 地址**填电脑的局域网 IP**（`ipconfig` 里的 IPv4，例如 `http://192.168.110.26:8000`），雷电的 NAT 能直接访问宿主机；也可以 `adb reverse tcp:8000 tcp:8000` 后填 `http://127.0.0.1:8000`。已在雷电 9（Android 9 / x86_64）上验证完整链路：导入 → YOLO（CPU）→ ML Kit 中文 OCR（打包模型，无需 Google 服务）→ PC 同步向量 → 语义搜索。

## 设计边界（来自 plan.md）

- **不复制原图、不生成工作副本**；只有缩略图是长期文件，临时文件只在 `cache/amber-tmp/` 且用完即删。
- **不要全量相册权限**：不声明 `READ_MEDIA_IMAGES`。只通过系统 Photo Picker / SAF 由用户逐批选中，拿到单条 `content://` URI 并 `takePersistableUriPermission`。
  - 系统对每个 App 的**持久授权上限 512 条，超出会静默淘汰最旧的**（AOSP `UriGrantsManagerService.MAX_PERSISTED_URI_GRANTS`）。设置页显示当前用量。
  - **要管理上千张，用「导入整个文件夹」**：`ACTION_OPEN_DOCUMENT_TREE` 整棵树只占 1 条授权，树下的文件 URI 靠树授权读取、不逐个持久化，不受 512 限制；代价是只能选"以文件夹形式存在的相册"（相册 App 里的虚拟分类不行）。
- 不复制原图。唯一例外是**分享**：原图临时复制到 `cache/amber-tmp/share/` 经 FileProvider 交给微信，下次启动清空。
  - Photo Picker 单次上限 100 张（Android 14 未放开，`MediaStore.PICK_IMAGES_MAX_LIMIT`）。
- 离线优先；PC 不可达时语义搜索给出明确提示，本地搜索不受影响。装了端上模型（第 4 步）并打开「优先用端上模型」后，PC 关机也能语义搜索。
- **YOLO 默认走 CPU（XNNPACK）**。`ultralytics_yolo` 的图片推理跑在 Android 平台主线程上，而 Flutter 3.50 的 Dart UI isolate 也合并到了主线程——GPU（OpenGL）delegate 一旦卡住（模拟器、部分机型的驱动），整个 App ANR 且无法被打断。640px 的 YOLO26n 在手机 CPU 上只要几十毫秒；设置里有「GPU 加速（实验）」开关。
- v1 只做照片，不做视频。

## 真机验收

见 [`docs/m0-checklist.md`](docs/m0-checklist.md)：持久 URI 重启后仍可读、Photo Picker vs SAF、OCR、YOLO 下载、删除原图后的表现等。真机是 vivo X100 Pro（V2324A，Android 14，有 Google 服务），清单末尾有专门一段。

出了问题先看 **设置 → 关于 → 诊断信息 → 复制**：里面是版本、系统、关键设置和最近 300 条运行日志（导入 / 索引 / PC 通信 / ONNX 加载 / 未处理异常；不含 token、不含照片内容）。

## 开源许可

- 琥珀本身：**GNU AGPL-3.0**（见 [`LICENSE`](LICENSE)）。- [Ultralytics YOLO](https://github.com/ultralytics/ultralytics)（YOLO26n 模型与 `ultralytics_yolo` 插件）：AGPL-3.0，个人自用免费；商用需 Ultralytics 企业许可。
- [ML Kit 文字识别](https://developers.google.com/ml-kit/vision/text-recognition/v2/android)：Google API 服务条款；中文模型随 App 打包，运行不依赖 Google 服务。
- [Chinese-CLIP](https://github.com/OFA-Sys/Chinese-CLIP)（OFA-Sys）：Apache-2.0。

这是一个个人自用项目，按「现状」提供，不附任何担保。

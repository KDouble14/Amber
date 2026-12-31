# Amber（琥珀）方案

> 状态：v0.3，v1.0.0 release APK 已打出（M0–M5 模拟器验收完成）；真机验收待做
> 日期：2026-12-31（v0.2 为 2026-12-29）
> 平台：Android 14（Flutter，个人自装 APK）+ 可选 Windows PC 服务
> 真机：vivo X100 Pro（V2324A），Android 14，有 Google 服务
> 第一版范围：照片；视频放到最后
> 名称：Amber / 琥珀，包名 `io.github.kdouble14.amber`，仓库 https://github.com/KDouble14/Amber

## 0. 给实现会话的交接摘要

新会话开始写代码前先读这一节：

- 项目名：**Amber（琥珀）**，中文显示名「琥珀」，包名 `io.github.kdouble14.amber`，仓库 https://github.com/KDouble14/Amber 。
- 产品一句话：**把想留下的照片收进琥珀，之后用一句话找回来。** 只添加用户选定的照片（逐张选或整个文件夹），不扫描整个系统相册。
- **不复制原图、不生成工作副本**：保存原图的 `content URI` + 持久读取权限 + 512–640px 缩略图 + 本地索引。处理时允许一次性临时缓存，用完立即删除（看大图、分享各一个临时文件）。
- **离线优先**：YOLO26n 物体标签 + ML Kit 中文 OCR + 日期/标签搜索全部在手机本地；不依赖 PC。
- **语义搜索**：图像向量由 PC 上的 Chinese-CLIP 算、存在手机；文字向量 v1 由 PC 算，**v1.1 已验证可以在手机上算**（Chinese-CLIP 文字塔导出 ONNX，混合量化 274 MB，对齐 0.997，默认开「离线语义」模式）。PC 不保存照片、不保存索引。
- **持久 URI 授权有 512 条系统上限**：逐张选的每张占 1 条；**整个文件夹导入只占 1 条**（`ACTION_OPEN_DOCUMENT_TREE`），大相册走这条路。
- **进度**：M0–M5 完成（模拟器），v1.0.0 签名 release APK 已打出；下一步是真机验收（vivo X100 Pro），清单在仓库 `docs/m0-checklist.md` 末尾。
- **视频**放 v2；第一版不做。
- **个人自装 APK**，不上架、不接第三方云、不申请全量相册权限。
- PC 环境：Windows + Python 3.12 venv，无网络限制；Chinese-CLIP 从 Hugging Face/ModelScope 下载；GTX 1650 CUDA，CPU 兜底；不用 Docker。

## 1. 已确认决策

| 项目 | 决定 |
| --- | --- |
| 名称 | **Amber（琥珀）** |
| 平台 | Android 14 / Flutter / 个人自装 APK |
| 照片范围 | 只添加用户选定的照片，不扫描整个系统相册 |
| 存储方式 | **不复制原图、不生成 2048px 工作副本**；保存原图引用 + 缩略图 + 本地索引 |
| 临时缓存 | 允许处理过程中的一次性临时缓存，处理完立即删除，不作为图库内容 |
| 离线能力 | YOLO26n 标签 + ML Kit 中文 OCR + 日期/标签搜索，全部本地 |
| 语义搜索 | v1 通过 PC 的 Chinese-CLIP；v1.1 验证端上文字编码器；视频 v2 |
| 网络 | 同 WiFi 局域网优先；跨网络可装 Tailscale；token；不暴露公网 |
| PC 环境 | Windows + Python 3.12 venv；无网络限制；GTX 1650 CUDA/CPU 兜底；不用 Docker |
| 分发 | 个人自装，不上应用商店 |
| 模型 | YOLO26n（COCO 80 类，不训练）+ Chinese-CLIP ViT-B/16 |
| 语义阶段 | v1 在线语义；v1.1 离线语义技术验证；不阻塞 v1 |
| 真机 | vivo X100 Pro（V2324A），Android 14，有 Google 服务（2026-12-31 确认） |
| 批量导入 | 2026-12-31 新增：`ACTION_OPEN_DOCUMENT_TREE` 整个文件夹导入，1 条授权，可重新扫描；相册 App 的虚拟分类不支持 |
| 离线语义默认模型 | 2026-12-31：Chinese-CLIP 文字塔 ONNX 混合量化（注意力 int8 + FFN fp32，274 MB，对齐 0.997） |
| 预览与分享 | 2026-12-31 新增：原图预览（≤4096px 全屏查看器）；分享到微信（临时副本 + FileProvider） |

> 以上决策由用户在 2026-12-29 确认。后续如果改变，直接更新本文件并注明日期。

## 2. 名称与定位

- 名称：**Amber（琥珀）**。
- 中文显示名：**琥珀**；英文/包名：**Amber**。
- 命名理由：琥珀把某个瞬间封存起来，温暖、有记忆感，不像「监控」「识别」那样冷冰冰；图标可以是一块琥珀里封着一张小照片或一个快门。
- 产品口号：**把想留下的瞬间封进琥珀，之后一句话找回来。**
- 名称自用不需要查重；如果以后公开或上架，需要再查商标、商店重名和域名。

## 3. 目标与非目标

### v1 目标

1. 在 Android 14 上通过系统照片选择器/文件选择器**添加选定的照片**，App 只保存引用和缩略图，不复制原图。
2. 完全离线也能：
   - 按物体搜索（如「猫」「狗」「车」「人」）；
   - 按图片里的文字搜索（截图、文字照片）；
   - 按拍摄日期/添加时间筛选。
3. 电脑开机并和手机连通时，支持中文自然语言语义搜索（如「去年夏天的海边」「生日蛋糕」）。
4. PC 不可用时 App 不报错、不阻塞；语义搜索给出明确提示，本地搜索继续可用。
5. 数据留在手机和用户自己的电脑之间，不经过第三方云。
6. 打出可安装的 APK，自己安装使用。

### v1 非目标

- 扫描/索引整个系统相册。
- 复制原图或保存 2048px 工作副本。
- 自定义 YOLO 类别训练。
- 云端账号、多设备同步、上架应用商店。
- iOS。
- 视频搜索（放到 v2）。
- 人脸身份识别（YOLO 的 `person` 检测可以，但不做人脸识别/身份匹配）。

## 4. 总体架构

```
┌──────────────────────────── Android App（Amber / Flutter）────────────────────┐
│                                                                              │
│  添加照片：系统 Photo Picker / SAF → 持久 URI → 缩略图 + 元数据               │
│            （不复制原图，不生成工作副本；处理时可用一次性临时缓存）             │
│                                                                              │
│  本地索引：                                                                    │
│    ├─ YOLO26n（ultralytics_yolo，端上） → 物体标签                             │
│    ├─ ML Kit OCR（端上） → 文字                                               │
│    └─ 图像 embedding（PC 算好后同步到手机）                                     │
│                                                                              │
│  本地数据库（SQLite）：media / objects / ocr / embeddings                     │
│  本地缩略图：App 私有目录                                                      │
│                                                                              │
│  搜索：                                                                        │
│    ├─ 离线：标签 / OCR / 日期                                                  │
│    └─ 在线：文字 → PC 文字编码器 → 向量 → 手机本地余弦排序                      │
│                                                                              │
└──────────────────────────────────────────────────────────────────────────────┘
                      │ 只传：512px 缩略图、查询文字、向量
                      ▼
┌─────────────────────── PC（Windows + GTX 1650）───────────────────────────────┐
│  FastAPI 无状态编码服务                                                       │
│   ├─ POST /embed/images  → Chinese-CLIP 图像向量                              │
│   ├─ POST /embed/text    → Chinese-CLIP 文字向量                              │
│   └─ GET  /health        → 模型/版本/状态                                     │
│  不保存照片，不保存索引（只做编码）                                             │
└──────────────────────────────────────────────────────────────────────────────┘
```

### 核心决策

- **引用原图，不复制**：App 保存 `content URI` 和持久读取权限；缩略图、标签、OCR、embedding 都在 App 私有目录。原图始终留在系统相册里。
- **PC 不存图片、不存 SQLite 索引**：所有照片、标签、向量都在手机本地。PC 只是一台「编码服务器」，无状态、隐私面小，以后把文字编码器搬到手机也最顺。
- **手机保存全部图像 embedding**（512 维，float16，约 1KB/张）。语义搜索在手机本地算余弦相似度，PC 不参与排序。
- **离线优先级**：添加、标签、OCR、日期搜索都不依赖 PC；只有「图像 embedding 计算」和「语义查询的词向量」暂时依赖 PC。
- 语义搜索的向量排序在手机上完成，PC 只返回词向量；因此手机上的向量和 PC 端模型版本必须匹配。

## 5. 离线时能做什么、联网时多什么

| 能力 | 离线（不连 PC） | 连 PC / 有网 | 依赖 |
| --- | --- | --- | --- |
| 添加、浏览、删除 | ✅ | ✅ | 本地 URI + 缩略图 |
| 按物体标签搜 | ✅ | ✅ | YOLO26n（端上） |
| 按 OCR 文字搜 | ✅ | ✅ | ML Kit OCR（端上） |
| 按日期/添加时间筛选 | ✅ | ✅ | 本地 |
| 中文自然语言语义搜 | ❌（v1） | ✅ | PC 上的 Chinese-CLIP 文字编码器 |
| 新添加照片的语义向量 | — | ✅ | PC 上的 Chinese-CLIP 图像编码器 |
| 中文自然语言语义搜（离线，v1.1） | ✅ 已同步照片 | ✅ | 手机上的 CLIP 文字编码器（ONNX 混合量化 274 MB，模型文件需先从 PC 下载一次） |
| 查看原图全尺寸 | 原图仍可读时 ✅ | 原图仍可读时 ✅ | 原图文件/云相册已下载 |

> 说明：YOLO 只解决「图里有什么物体」；「夏天」「海边」「开心」这类语义是 CLIP 的职责。两者不能互相替代。
> 如果原图被删除/移动/云相册未下载，缩略图和已有标签仍在，但全尺寸查看会失败，App 标记「原图不可用」。

## 6. 手机端设计

### 6.1 添加照片（不复制原图）

- 使用系统照片选择器/文件选择器**多选照片**添加，不申请「读取全部相册」权限。
- 优先使用 Android 14 的 **Photo Picker**，并申请持久媒体访问；如果某些机型/云相册不支持持久访问，退回 **SAF 文件选择器**（`ACTION_OPEN_DOCUMENT` + `takePersistableUriPermission`）。两种方式都不复制文件、不需要全量相册权限。
- 每个添加项：
  1. 保存 `content URI`、来源（photo_picker/saf）、文件名、MIME、大小；
  2. 读取 EXIF 拍摄时间（`DateTimeOriginal`），没有则用文件时间；
  3. 生成 512–640px 缩略图（用于 UI、YOLO、传给 PC 算 embedding）；
  4. 可选计算 SHA-256（流式读取原图，用于去重；大图可改用缩略图哈希 + 大小/名称辅助判断）。
- **不保存原图副本，也不保存 2048px 工作副本。**
- 原图在系统相册中保持不变；在 App 删除只删除 URI 引用、缩略图、标签/OCR/embedding，不删除系统相册里的原图。
- 查看大图、OCR 时按 URI 读原图，**在内存中解码**；高像素照片先降采样到 ≤4096（全屏查看器，双指缩放 / 双击放大；临时文件 `cache/amber-tmp/view_*.jpg`，退出即删）。YOLO 和 CLIP 使用缩略图即可。
- 如果某个库必须要求文件路径，最多只写入一个一次性 cache 临时文件，处理完立即删除；**不保留任何长期副本**。
- 添加时可多选/分批；第一批建议 20–50 张验证流程。
- **整个文件夹导入（2026-12-31 新增）**：`ACTION_OPEN_DOCUMENT_TREE` 选一个相册文件夹，递归列出图片（含子目录，上限 2 万张），走同一条导入流水线；URI 形如 `content://…/tree/<treeId>/document/<docId>`，靠树授权读取、不逐个持久化。支持重新扫描（按 URI 去重）和移除（可连照片一起）。
- **持久授权上限**：系统对每个 App 只保留 512 条持久 URI 授权（`UriGrantsManagerService.MAX_PERSISTED_URI_GRANTS`），超出静默淘汰最旧的——被淘汰的照片会变「原图不可用」。逐张选的每张 1 条；文件夹整树 1 条，不受此限。设置页显示 `N / 512`。
- 分享（2026-12-31 新增）：详情页右上角 / 全屏查看器 → 「发送到微信」或系统面板。原图临时复制到 `cache/amber-tmp/share/`（HEIC 或 >10 MB 转 ≤4096px JPEG），经 FileProvider 交给目标 App，下次启动清空。这是"不复制原图"唯一允许的临时副本。
- 原图不可用（被删除/移动/云相册未下载）时：缩略图和索引仍保留，详情页显示「原图不可用」，用户可手动移除该条目。

### 6.2 本地存储

- 只保存 App 私有缩略图：`应用私有目录/library/thumbs/<id>.jpg`。
- 不创建 `library/media/` 或 `library/work/`；原图和工作副本都不存在 App 里。
- 数据表见下节；设置项用 `shared_preferences` 保存（PC 地址、token、模型/索引版本）。
- 删除、清理、重新索引都在本地完成；删除条目不会影响系统相册。
- 向量：float16 / L2 归一化后存 BLOB；模型版本一并存。
- 搜索用精确余弦（添加量是用户筛选后的照片，v1 不做 ANN/FAISS；以后量大再加）。
- 存储估算：缩略图约 50–150KB/张，向量约 1KB/张；用户只添加选定的照片，通常可控。

### 6.3 SQLite 数据结构

```sql
media(
  id TEXT PRIMARY KEY,              -- uuid
  type TEXT NOT NULL DEFAULT 'image', -- image | video（v1 只有 image）
  uri TEXT NOT NULL,                -- content://...，原图引用
  source TEXT NOT NULL,             -- photo_picker | saf
  original_name TEXT,
  mime_type TEXT,
  size_bytes INTEGER,
  thumb_path TEXT NOT NULL,         -- App 私有目录里的 512–640px 缩略图
  taken_at INTEGER,                 -- epoch ms（EXIF 优先）
  imported_at INTEGER NOT NULL,
  width INTEGER,
  height INTEGER,
  sha256 TEXT,                      -- 可选，用于去重
  yolo_status TEXT DEFAULT 'pending',   -- pending/done/error
  ocr_status  TEXT DEFAULT 'pending',
  embed_status TEXT DEFAULT 'pending',
  original_available INTEGER DEFAULT 1, -- 懒检查：1 可读 / 0 原图不可用
  error TEXT
);

objects(
  media_id TEXT NOT NULL,
  label TEXT NOT NULL,              -- COCO 英文标签，如 cat
  confidence REAL NOT NULL,
  PRIMARY KEY (media_id, label)
);

ocr(
  media_id TEXT PRIMARY KEY,
  text TEXT NOT NULL,
  lang TEXT
);

embeddings(
  media_id TEXT PRIMARY KEY,
  model TEXT NOT NULL,              -- 如 chinese-clip-vit-base-patch16
  dim INTEGER NOT NULL,             -- 512
  vector BLOB NOT NULL,             -- float16, L2 归一化
  created_at INTEGER NOT NULL
);
```

- 索引：`media(taken_at)`、`media(original_available)`、`objects(label)`。
- 去重：`sha256` 可建唯一索引（允许 NULL）；如果大图哈希太慢，可先用缩略图哈希 + 文件大小做候选，再读原图确认。
- 标签搜索：英文 COCO 标签 → 中文别名表（cat→猫/猫咪、dog→狗、car→汽车/车、person→人/人物……）；搜索「猫」匹配 `cat`。
- OCR 搜索：v1 用 `LIKE`（添加量可控）；以后量大有需要再上 FTS。
- 媒体类型预留 `video`，为 v2 扩展，不提前实现。
- 注意：`uri` 不是文件路径；不要把它当 `file_path` 用。

### 6.4 处理流水线（添加后）

每个添加项依次：

1. 保存 URI、持久权限、EXIF 时间；生成缩略图；可选哈希；写入 `media`。
2. **YOLO26n** 端上推理（缩略图或按需解码的原图，640 输入）→ 置信度过滤后写入 `objects`。
3. **ML Kit OCR**：按 URI 读原图，在内存中降采样到 ≤2048 后识别 → 写入 `ocr`。如果库必须文件路径，使用一次性临时文件，处理完删除。
4. 若 PC 可达：缩略图 POST 给 PC `/embed/images` → 写入 `embeddings`；否则 `embed_status=pending`。
5. 全部完成后状态置 ready。

- 并发/队列：串行或小并发（2 个 worker）；避免内存暴涨。
- 可在添加页看到每张的进度与失败原因；失败可重试。
- App 被杀：下次启动按 `*_status=pending` 继续。
- 第一版在 App 前台处理；不依赖 WorkManager/后台服务。量大或需要锁屏后继续，再加前台服务/WorkManager（风险见第 11 节）。
- 模型缓存：YOLO 官方模型由插件首次联网下载并缓存；OCR 中文模型也要先下载好；之后可离线。**首次准备：联网下载模型 → 之后飞行模式可用。**
- 原图不可用时：跳过需要原图的 OCR/大图查看；YOLO/CLIP 仍可用缩略图；状态标明原因。
- 临时缓存清理：每次处理结束、App 启动时清理过期 cache；不把 cache 当图库。

### 6.5 搜索行为

- 搜索框两种模式：
  - **本地搜索**：匹配中文标签别名 + OCR 文字；可叠加日期/添加时间筛选。不依赖 PC。
  - **语义搜索**：输入中文自然语言，若 PC 可达 → 请求 `/embed_text` → 手机本地余弦 → 返回 Top N；显示相似度分数。PC 不可达时明确提示，不自动假装成功。
- v1 不做复杂的自然语言日期解析；「去年夏天」可通过语义/手动日期筛选组合使用。
- 结果展示：缩略图 + 命中原因（标签 / OCR 片段 / 相似度）；点击进大图；大图显示标签、OCR、拍摄时间。
- 原图不可用时：结果里仍显示缩略图；详情页显示「原图不可用」占位，并提供移除条目。
- 阈值：v1 显示 Top 20，不设硬阈值；后续用样本查询调参。
- 语义搜索只在用户主动点击/切换到语义模式时发请求；不自动上传照片。
- 想组合搜索（如「猫 2024」）第一版可以只做筛选器，不做复杂查询语法。

### 6.6 页面

1. **图库**：缩略图网格、添加按钮、待处理/待同步队列提示、搜索入口。
2. **添加**：图库右下角「添加照片」底部菜单——系统选择器 / 导入整个文件夹 / 重新扫描某文件夹；添加进度、失败重试、失败原因。
3. **搜索**：本地/语义模式切换、查询输入、结果列表、筛选（日期）。
4. **详情**：从 URI 加载原图、标签、OCR 文字、时间、来源、删除；点图进全屏查看器（双指缩放、双击放大）；右上角分享（发送到微信 / 更多分享…）；原图不可用时显示占位和说明。
5. **设置**：PC 地址与 token、连接测试、离线语义开关与模型选择（fp16 / 混合 / int8）、本地索引开关、重新同步 embedding、已导入文件夹（重新扫描 / 移除）、授权用量 `N / 512`、清空图库、存储占用、关于与许可、诊断信息（复制日志）。
6. **关于/许可**：模型与依赖的许可说明（见第 14 节）。

### 6.7 权限与隐私

- 只用系统选择器读取用户明确选中的照片；不申请全量相册权限。
- 不申请相机/麦克风/定位。
- 不联网也能用（除语义和模型下载）。
- 不把照片上传到任何第三方云；只发往用户自己的 PC。
- App 私有目录在卸载/清除数据时删除；系统相册里的原图不受影响。
- URI 权限持久化；如果用户在系统设置里撤销权限，App 标记原图不可用，不崩溃。
- 处理时的一次性临时缓存用完即删，不保留副本。

## 7. PC 端设计

### 7.1 模型

- **Chinese-CLIP ViT-B/16**（`OFA-Sys/chinese-clip-vit-base-patch16`），输出 512 维图像/文字向量。
- 选它的原因：中文文本编码质量比通用 MobileCLIP 更合适；第一版语义查询是中文。
- 运行：Python 3.12 + PyTorch（CUDA 用 GTX 1650 4GB；不可用时 CPU 兜底，会慢一些）。
- 只做推理，不训练；不做微调。
- 图片和文本走同一个模型的对应编码器，输出 L2 归一化。
- 模型加载一次常驻；`/health` 汇报模型名、向量维度、设备（cuda/cpu）。

### 7.2 API

```text
GET  /health
  -> {"status":"ok","model":"chinese-clip-vit-base-patch16","dim":512,"device":"cuda"}

POST /embed/images        (multipart/form-data，可批量)
  请求：files = [缩略图 jpg...]（建议 ≤512px，每批 ≤8 张）
  -> {"model":"...","dim":512,"vectors":[[512 floats], ...]}   # 与文件顺序一致

POST /embed/text          (application/json)
  请求：{"text": "夏天的海边"}
  -> {"model":"...","dim":512,"vector":[512 floats]}
```

- 所有接口要求 `Authorization: Bearer <token>`。
- PC 不持久化图片/向量/文本查询；请求处理完即释放（日志不记录图片内容）。
- 错误统一 JSON：`{"error": {"code": "...", "message": "..."}}`。
- 超时：手机端 30–60s；PC 端模型首次加载可能慢，先 `/health` 预热。
- 批量大小可配置，默认 8。

### 7.3 网络与安全

- **同 WiFi/局域网**：手机连 `http://<PC局域网IP>:8000`。Windows 防火墙只放行专用网络。
- **不同网络**：手机和 PC 都装 Tailscale，使用 `http://<PC的Tailscale IP>:8000`。不改路由器、不需要公网 IP。
- 不把端口映射到公网；不暴露到互联网。
- token 存在 App 设置里；PC 从 `.env` 读取。Tailscale 提供传输加密；局域网 HTTP 用于个人自用。
- 服务可随时关闭；App 端必须能处理连不上。

### 7.4 运行环境

- Windows + Python 3.12 venv；依赖：`fastapi`、`uvicorn`、`torch`、`transformers`、`Pillow`（若用官方 cn_clip 则按官方仓库）。
- **无网络限制**：Chinese-CLIP 权重可从 Hugging Face 或 ModelScope 下载；首次下载后可离线运行。
- 不需要 Docker；第一版不需要 ffmpeg（视频阶段再装）。
- 一个启动命令/脚本；README 写清：下载模型、启动服务、查看 IP、手机端配置。
- CUDA 驱动/PyTorch 不匹配时用 CPU 兜底；M0 检查环境。

## 8. 离线语义的路线（v1.1）

这是整个方案最主要的技术不确定性。YOLO 的端上方案已经现成；**CLIP 端上需要自己导出模型和实现分词器**。

| 方案 | 做法 | 离线语义 | 新照片语义 | 代价/风险 |
| --- | --- | --- | --- | --- |
| **A** | 手机只放 CLIP **文字编码器**；图像 embedding 由 PC 计算后同步 | 已同步照片可用 | 要等下次连 PC 同步 | 需端上文字编码器 + 分词器；需验证与图像向量的对齐 |
| **B** | 手机放完整 CLIP（图像+文字） | 完全离线 | 本机即可算 | 模型更大、索引慢、耗电、APK 变大 |
| **C** | PC 用 VLM 给每张图生成中文描述/标签，手机做检索（全文或轻量文本向量） | 已同步照片可用 | 要等 PC | 描述不一定精准；新增依赖 VLM |

**建议先做 A，若端上性能允许再考虑 B；C 作为兜底。**

- 文字编码器：把 Chinese-CLIP 的文字塔导出 ONNX（int8 量化），在 Android 用 ONNX Runtime 或原生通道推理。
- 分词器：实现/集成 Chinese-CLIP 的 BERT WordPiece 分词；用同一批句子对照 Python 分词结果，验证 token id 一致。
- 对齐验证：用同样 10 条查询，手机端词向量 vs PC 端词向量的余弦相似度要足够高（如 >0.98）；否则不能混用。
- 性能指标：模型大小、加载时间、单次查询延迟、内存占用。目标：单次查询 < 500ms（以实际手机为准）；不达标就再评估。
- A 完成后：手机本地即可算语义查询，只有「新照片的图像 embedding」还要 PC；B 若可行则连图像编码也搬上手机。
- **v1 不把离线语义作为阻塞项**：先跑通 PC 语义；M4 单独验证 A，成功再并入。

**M4 结果（2026-12-31，详见 [m4-offline-semantic.md](m4-offline-semantic.md)）**：方案 A 验证通过。分词器 Dart 重写、20 条 token id 与 HF 完全一致；文字塔导出 ONNX 在手机上跑，单条查询 16–66 ms（< 500 ms）。对齐：fp16 = 1.0000 但内存 +800 MB；全 int8 0.964（误差来自 FFN，不可接受）；**混合版（注意力 int8 + FFN fp32）0.997 / 274 MB / +480 MB——选它做默认**，并入 v1.1 作为可选「离线语义」模式。实测在雷电模拟器（x86_64）上，真机（ARM64）数据待补。B 路线（图像塔也上手机）未评估；模型按需加载 / 卸载待做。

## 9. 技术栈

| 层 | 选型 |
| --- | --- |
| App | Flutter（最新稳定版）；目标 Android 14 / API 34；min API 24+；插件当前要求较新的 Flutter/Dart 与 compileSdk 36，M0 锁定具体版本 |
| 照片选择 | 系统 Photo Picker / SAF + 持久 URI（多选）；不复制、不申请全量相册权限 |
| 本地 DB | SQLite（Drift；或 sqflite，实现时定） |
| YOLO | `ultralytics_yolo` 插件 + 官方 `yolo26n`（COCO 80 类） |
| OCR | `google_mlkit_text_recognition`（中文）；无 Google 服务时备选 PaddleOCR/Tesseract |
| 状态管理 | Riverpod（或 Provider，实现时定） |
| 网络 | `http`/`dio`；`path_provider`；`image`；`crypto` |
| PC 服务 | Python 3.12 + FastAPI + Uvicorn + PyTorch + Chinese-CLIP（transformers 或官方 cn_clip） |
| GPU | GTX 1650 4GB（CUDA）；CPU 可兜底 |
| 远程连接 | 同 WiFi 局域网；跨网络 Tailscale（可选） |
| 后续 | ONNX Runtime Mobile（端上 CLIP）；Whisper（视频阶段） |

### 关于为什么现在不改用现成相册服务器

Immich/PhotoPrism 这类自建相册服务已经有 CLIP 语义搜索和手机 App，但语义索引在服务端，手机离线时不能做自然语言语义搜索；而且这个项目的重点是自己做一个「只针对选定照片」的手机端产品。可把它们当作参考实现，不在本方案的第一版里引入。

## 10. 里程碑与验收

| 阶段 | 内容 | 验收标准 |
| --- | --- | --- |
| **M0 工具链冒烟** | Windows 装 Flutter + Android Studio；用官方 `ultralytics_yolo` 示例在手机上跑 `yolo26n`；中文 OCR 试跑；**验证 Android 14 Photo Picker/SAF 的持久 URI 重启后仍可读**；验证 HEIC/EXIF；记录耗时 | 手机能检测图片物体；OCR 能识别中文；持久 URI 重启后有效；记录单张耗时/内存；确认手机型号/API 级别/是否有 Google 服务 |
| **M1 图库与引用添加** | 系统选择器多选添加；保存 URI + 缩略图；SQLite；图库网格；去重；删除；原图不可用占位 | 添加 20–50 张；重启 App 后 URI 仍可读；**不产生原图副本/工作副本**；重复添加被跳过；无全量相册权限；删除只影响 App 条目 |
| **M2 离线索引与搜索** | YOLO 标签 + ML Kit OCR + 队列/进度/断点续跑；中文别名表；本地搜索；日期筛选 | 飞行模式下搜「猫」「狗」「车」（标签）和截图文字能命中已添加图片；杀进程再开能续跑；本地搜索不依赖 PC |
| **M3 PC 语义服务** | FastAPI + Chinese-CLIP；`/embed/images`、`/embed/text`、`/health`；token；手机端配置地址/测试连接；同步图像向量；语义搜索（手机本地排序）；离线提示 | 手机能连到 PC（同 LAN）；搜「夏天的海边」「生日蛋糕」等语义查询能返回相关图片；PC 关掉时本地搜索仍可用且提示清楚；PC 只收到缩略图和查询文字 |
| **M4 离线语义 spike** | 导出 Chinese-CLIP 文字编码器（ONNX int8）+ 分词器；Android 端运行；对齐/性能测试；决定 A/B/C | 给出实测：模型大小、加载、查询延迟、内存、与 PC 向量相似度；决定是否并入 v1.1 |
| **M5 打磨与 APK** | 索引/同步的失败重试、提示、日志、设置、清空/重同步；打包 release APK；README | 可安装 APK；添加/搜索/删除/重试可用；文档包含 PC 启动、模型下载、URI 引用说明 |
| **M6 视频（v2）** | 视频添加、抽帧、封面、帧级 YOLO/CLIP、可选 Whisper 字幕、点击跳转到时间点 | 另行规划；第一版不做 |

> **v1 = M0–M3 + M5**；M4 是 v1.1 的技术验证，不阻塞 v1；M6 放最后。

### 进度（2026-12-31）

| 阶段 | 状态 | 备注 |
| --- | --- | --- |
| M0 | ✅ 模拟器 / ⬜ 真机 | 雷电 9（Android 9）走 SAF 路径；Android 14 Photo Picker、HEIC、重启后持久 URI 待真机 |
| M1 | ✅ | 另加整个文件夹导入（1 条授权） |
| M2 | ✅ 模拟器 | YOLO GPU delegate 在模拟器 ANR，已默认关 |
| M3 | ✅ 模拟器 | PC 关机时本地搜索不受影响 |
| M4 | ✅ 已并入 | 见 §8 结果；v1.1 |
| M5 | ✅ 模拟器 / ⬜ 真机 | 诊断日志（设置页复制）、自签名 release APK 1.0.0（arm64 68 MB）、同步失败 → 重试闭环验证；真机验收待做 |
| M6 | ⬜ v2 | — |

## 11. 风险与应对

| 风险 | 影响 | 对策 |
| --- | --- | --- |
| 端上 CLIP 文字编码器/分词器集成困难或性能不达标 | 离线语义无法实现 | 先做 M4 spike；不达标就保留「在线语义 + 离线标签/OCR」，或走 C；不阻塞 v1 |
| `ultralytics_yolo` 需要较新的 Flutter/Android 工具链 | 搭环境踩坑 | M0 先验证；按插件要求（Android API 24+、iOS 13+ 起）配置；官方模型免导出 |
| ML Kit 中文 OCR 需要下载模型/依赖 Play 服务 | 离线不可用 | 首次联网预下载；在设置里检测；无 Google 服务时改用 PaddleOCR/Tesseract 备选 |
| PC 的 CUDA/PyTorch 环境或模型下载不顺 | 语义不可用 | CPU 兜底；ModelScope/镜像；把依赖安装和模型下载写进 README |
| 手机与 PC 网络不通/Windows 防火墙 | 连不上 PC | 同 WiFi 局域网 IP；Tailscale 作为跨网络方案；连接测试按钮；提示具体错误 |
| Android 后台限制/厂商杀后台 | 索引中断 | v1 前台处理 + 断点续跑；可选充电时处理；后续加前台服务/WorkManager |
| **原图引用失效**（删除/移动/云相册未下载/权限撤销/重装） | 大图打不开、OCR 无法重跑 | 缩略图和索引保留；标记「原图不可用」；M0 验证持久 URI；SAF 兜底；提示重新添加；不复制原图是明确取舍 |
| **持久 URI 授权 512 条上限**（系统静默淘汰最旧的） | 早期导入的照片悄悄变「原图不可用」 | 逐张选的每张 1 条；大相册用文件夹导入（整树 1 条）；设置页显示用量、85% 变黄；真成为瓶颈再评估 Android 14「部分照片访问」 |
| 模拟器 ≠ 真机 | 性能 / 路径差异 | 验收清单 `docs/m0-checklist.md` 真机重跑（vivo X100 Pro） |
| 导入 HEIC/EXIF 旋转/大图 | 显示或 OCR 错误 | 内存解码 + 降采样；处理 EXIF；缩略图上限；必要时一次性临时文件 |
| 语义搜索质量不稳定（阈值/模型） | 结果差 | 用 30–50 张样本 + 一组查询手工评估；显示分数；先 Top-K 不设硬阈值 |
| 许可：Ultralytics YOLO/插件 AGPL-3.0 | 公开分发需开源/商业授权 | 个人自装自用；若要分发，再评估；Chinese-CLIP 许可也需在分发前确认 |
| 隐私：缩略图/查询发给 PC | 数据暴露面 | 只用自己的 PC；LAN/Tailscale；token；不落盘、不打日志；不上第三方云 |
| 添加量变大导致缩略图/向量检索变慢 | 体验下降 | 用户筛选添加；v1 精确余弦；量大再上 ANN/向量库；显示占用/可清理 |

## 12. 规划的项目结构（暂不创建）

```text
amber/                          # https://github.com/KDouble14/Amber（AGPL-3.0）
  app/                          # Flutter Android 应用
    lib/
      main.dart / app.dart
      core/                     # bert_tokenizer、unicode_tables、query_expand、semantic_rank、vector_codec
      db/                       # schema、database（sqflite）
      services/                 # import、indexing、ocr、yolo、onnx_text_encoder、pc_client、
                                # embedding_sync、search、settings、media_channel、label_aliases
      providers/                # Riverpod Notifier（app_providers.dart）
      ui/                       # shell、library、search、detail、settings、about、theme、widgets
    android/app/src/main/kotlin/…/AmberMediaPlugin.kt   # 选择器 / 文件夹 / 解码 / EXIF / 分享
    android/app/src/main/kotlin/…/AmberOnnxPlugin.kt    # ONNX Runtime 会话
    assets/models/text_tokenizer.json                   # 分词器（模型 .onnx 不入库，从 PC 下载）
  server/                       # PC FastAPI 服务
    app.py、clip_service.py、config.py、download_model.py
    export_text_encoder.py、gen_unicode_tables.py        # 导出文字塔 ONNX（fp16 / int8 / 混合）
    requirements.txt、.env.example、start.ps1、README.md
  docs/
    plan.md                    # 本方案
    m0-checklist.md             # 验收清单（真机重跑用）
    m4-offline-semantic.md      # 离线语义实测
    semantic-threshold.md
  scripts/
```

> 仓库已按此结构落地；新会话先读 §0，再按 §10 的进度表接着做。

## 13. 开工前检查 / 待确认

### 已确认

- 名称 Amber（琥珀）。
- Android 14；个人自装 APK。
- 只添加选定照片；不复制原图/工作副本；缩略图可以；一次性临时缓存可以。
- v1 离线标签/OCR/日期；语义先连 PC；v1.1 验证离线语义；视频 v2。
- PC：Windows + Python 3.12 venv；无网络限制；GTX 1650/CPU；不用 Docker。
- 同 WiFi 优先；Tailscale 可选；不公网。

### 还需要知道/开工时确认

1. ~~手机品牌/型号~~ **已确认（2026-12-31）：vivo X100 Pro，型号代码 V2324A，Android 14，有 Google 服务** → ML Kit 中文 OCR 可直接用，不需要 PaddleOCR 备选。
2. Photo Picker 的持久访问在该机型上是否可靠；M0 真机验证，不行就切 SAF。→ **待真机验收**（清单 `docs/m0-checklist.md` A3/A4/A9）。
3. ~~应用包名~~ 已定 `io.github.kdouble14.amber` / 琥珀。
4. 名称 Amber 目前只按自用处理；如果公开/上架，再查商标、商店重名、域名。
5. 第一版只做照片；视频等 v1 跑通后再规划。
6. release APK 的签名：个人自装用自签名 keystore（放在仓库外、不入库）；换手机安装同一个 APK 即可，丢了 keystore 就得卸载重装。

> 本文档是唯一的方案来源；代码仓库里的 `docs/plan.md` 是它的同步副本。

## 14. 参考与许可

- 官方 Flutter YOLO 插件：[ultralytics_yolo](https://pub.dev/packages/ultralytics_yolo)（[GitHub](https://github.com/ultralytics/yolo-flutter-app)）
- [Chinese-CLIP](https://github.com/OFA-Sys/Chinese-CLIP)
- [google_mlkit_text_recognition](https://pub.dev/packages/google_mlkit_text_recognition)
- Android 照片选择器与持久媒体访问：[Photo picker](https://developer.android.com/training/data-storage/shared/photo-picker)
- Android 14 部分照片访问：[Partial photo and video access](https://developer.android.com/about/versions/14/changes/partial-photo-video-access)
- [Tailscale](https://tailscale.com/)

### 许可提醒

- Ultralytics YOLO 与 `ultralytics_yolo` 插件是 **AGPL-3.0**；个人自装自用没有问题，公开分发/商用需要遵守 AGPL 或取得商业授权。
- Chinese-CLIP、ML Kit 等依赖的许可在公开分发前逐一确认。
- 本方案只面向个人自用，不包含上架/商用合规审查。

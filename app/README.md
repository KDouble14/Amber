# amber（Flutter App）

琥珀的 Android 客户端。项目说明、构建与运行方式见仓库根目录 [`../README.md`](../README.md)，设计依据见 [`../docs/plan.md`](../docs/plan.md)。

```bash
flutter pub get
flutter analyze
flutter build apk --debug      # 产物 build/app/outputs/flutter-apk/app-debug.apk
```

目录速览：

- `lib/services/` — 导入（`import_service`）、索引流水线（`indexing_service`：YOLO + OCR）、语义向量同步（`embedding_sync_service`）、搜索（`search_service`）、PC 客户端（`pc_client`）、设置（`settings`）
- `lib/providers/app_providers.dart` — Riverpod 状态层（图库、导入、索引进度、同步、PC 状态、搜索）
- `lib/ui/` — 图库 / 搜索 / 详情 / 设置 / 关于
- `android/app/src/main/kotlin/io/github/kdouble14/amber/AmberMediaPlugin.kt` — 原生：系统照片选择器 / SAF、URI 持久权限、探测（尺寸/EXIF/时间）、采样解码（ImageDecoder + EXIF）、SHA-256

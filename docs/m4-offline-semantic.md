# M4 离线语义 spike：Chinese-CLIP 文字编码器搬到手机

> 日期：2026-12-31 · 对应 plan §8 / §10 M4 · 代码：`server/export_text_encoder.py`、`app/lib/core/bert_tokenizer.dart`、
> `app/lib/services/onnx_text_encoder.dart`、`android/.../AmberOnnxPlugin.kt`
> 测量机型：雷电 9 模拟器（Android 9 / API 28 / **x86_64**）。真机（ARM64）数据待补，见文末。

## 目标

电脑关机时语义搜索仍可用：文字向量在手机上算，PC 只负责图像向量（同步一次）。
验收：与 PC 向量对齐 > 0.98，单条查询 < 500 ms。

## 做法

1. **导出**：只导出文字塔（12 层 BERT + `text_projection`，102.1M 参数），`torch.onnx.export`（dynamo 导出器，7 s）。
   输入 `input_ids/attention_mask`，序列长度动态；输出 512 维未归一化向量，手机端归一化后与 PC 算的图像向量做点积，
   排序/阈值代码（`SemanticRank`）完全复用。
2. **分词器**：Dart 重写了 HF `BertTokenizer`（清控制符 / 中文按字切 / 去重音 / 小写 → 空白切 → 每个标点单独成段 →
   WordPiece 最长匹配 → `[CLS] … [SEP]`），Unicode 类别表由 `server/gen_unicode_tables.py` 生成。
   20 条对拍样本（中英混排、全角、emoji、制表符、长句）token id 逐个一致：`test/bert_tokenizer_test.dart`。
3. **推理**：Kotlin `AmberOnnxPlugin`（`onnxruntime-android 1.22.0`，通道 `amber/onnx``），CPU EP，2 线程，
   优化级别 `EXTENDED`（`ALL` 会把常量权重预打包一份，fp32 部分内存翻倍）。
4. **分发**：模型不进 APK / 仓库（>100 MB）。PC 服务新增 `GET /model/files`（名称/大小/sha256）和
   `GET /model/file/{name}`；App 在「设置 → 离线语义（实验）」里下载（`.part` + sha256 校验）到
   `files/models/`，点「加载」后可在设置里打开「语义搜索优先用端上模型」。开着时 `SearchService` 不再访问 PC。

## 量化方案对比（PC 上 onnxruntime，与 PyTorch 对拍 20 条）

| 版本 | 文件 | cos 最低 / 平均 | 两两余弦最大偏移 |
| --- | --- | --- | --- |
| fp32（参考） | 409.6 MB | 1.0000 / 1.0000 | 0 |
| **fp16** | 205.4 MB | 1.0000 / 1.0000 | 0.0008 |
| 全动态 int8（per-channel） | 104.0 MB | 0.9640 / 0.9804 | 0.085 |
| **混合：注意力投影 int8 + FFN fp32** | 273.7 MB | 0.9952 / 0.9974 | 0.027 |
| 静态校准 int8（QOperator / QDQ） | 103 MB | 0.32–0.35 ✗ | — |

- 误差几乎全部来自 **FFN 的量化**：只量化 FFN → 0.970；只量化注意力 → 0.995；逐层保留 1–3 层 FFN 为 fp32 几乎没用（0.964→0.968），误差是分散的。
- 0.04 量级的阈值（见 `semantic-threshold.md`）容不下 0.96 的对齐度：全 int8 会把排序搞乱，**不作推荐**。

## 上机实测（模拟器，进程内 PSS）

| 模型 | 加载 | 内存增量 | 首次推理 | 平均单条 | 对齐（12 条）最低 / 平均 |
| --- | --- | --- | --- | --- | --- |
| fp16 | 319–359 ms | **+797 ～ +840 MB** | 1053 ms | 66 ms | 1.0000 / 1.0000 |
| 混合 | 509–526 ms | +478 ～ +571 MB | 361–421 ms | 16–22 ms | 0.9967 / 0.9983 |
| int8 | 142–149 ms | +192 ～ +203 MB | 364 ms | 16 ms | 0.9644 / 0.9857 |

- 内存增量区间：低值 `EXTENDED` 优化级别，高值 `ALL`（预打包）。fp16 的 800 MB 来自 ORT CPU EP 把 fp16 权重转成 fp32 常驻
  （205 MB 文件 + 410 MB fp32 + 打包），**是 fp16 方案的硬伤**。
- 下载：205 MB 经模拟器 NAT 局域网 < 10 s；sha256 校验通过。
- 端到端：**关掉 PC 服务**，开着端上开关搜「app icon」→ 返回 4 个图标（很像 / 相关），与走 PC 的结果一致。
- APK：debug 包 268 → 305 MB（ORT AAR 含 4 个 ABI）；release 用 `--split-per-abi` 后预计 +10 MB 左右，待 M5 确认。

## 结论与决定

**技术上可行，三项验收全部达标**（对齐 ≥ 0.9967、延迟 ≤ 66 ms、电脑关机可搜）。建议 **并入 v1.1，作为可选的「离线语义」模式**：

- 默认 **混合版**（274 MB，对齐 0.997，内存 +480 MB，16–22 ms/条）；追求精确可选 fp16（+800 MB，不推荐常驻）；
  int8 只做对照。设置页里三选一 + 下载 / 加载 / 对齐与延迟测试 / 内存读数。
- 内存要靠**按需加载**压下来：PC 不可达或开关打开时才加载，闲置几分钟卸载（加载只要 0.5 s）——这是并入前的待办。
- 图像向量仍要 PC 开机时同步一次；第一次使用要 PC 导出模型并下载。纯离线的新照片只有本地标签 / OCR 可搜——这是 v1 的边界，不变。

### 真机（ARM64）待补

模拟器是 x86_64，ARM64 的 MLAS 内核（尤其 fp16）不同，延迟和内存都可能变。真机验收时在设置页点「对齐 + 延迟测试」，
把三个模型的"内存 +N MB / 平均 N ms / 对齐"抄进 `m0-checklist.md` 的新增一节即可。如果 ARM64 上 fp16 内存降到 400 MB 以内，
默认可以改成 fp16。

## 复现

```powershell
# 电脑：导出 + 量化 + 对拍（.venv 里要装 onnx onnxscript onnxruntime）
cd server; .venv\Scripts\python.exe export_text_encoder.py
# 产物在 app/assets/models/，报告 export_report.json；分词器对拍样本 app/test/fixtures/tokenizer_cases.json
# 手机：设置 → 离线语义（实验）→ 选模型 → 从 PC 下载 → 加载 → 对齐 + 延迟测试 → 打开「语义搜索优先用端上模型」
```

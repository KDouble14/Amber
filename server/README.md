# Amber PC 端编码服务

一台「只做编码、不存任何东西」的无状态 FastAPI 服务：把手机发来的缩略图和查询文字用 **Chinese-CLIP ViT-B/16** 编成 512 维向量，排序在手机本地完成。

- 不保存图片、不保存向量、不记录查询内容到日志
- 所有接口都要 `Authorization: Bearer <token>`
- GTX 1650（CUDA）可用，没显卡/驱动时自动 CPU 兜底（慢一些但能用）
- 只在局域网 / Tailscale 内使用，**不要**把端口映射到公网

## 1. 环境

- Windows 10/11
- Python 3.11–3.13（推荐 3.12；用 [Python Install Manager](https://apps.microsoft.com/detail/9NRVMJVRD3DH) 装最方便：`py install 3.12`）
- JDK / Flutter / Android 都**不需要**（那是手机端的事）
- 不用 Docker
- 显卡：GTX 1650（Turing / sm_75）仍在当前 PyTorch 支持列表里；默认 `pip install torch` 装的是 CUDA 13.2 轮子（约 2.5 GB），要求 NVIDIA 驱动支持 CUDA 13.2（`nvidia-smi` 右上角的 CUDA Version ≥ 13.2）。驱动偏旧就 `torch.cuda.is_available()` 为 False，服务自动 CPU 兜底；想用 GPU 可装 `pip install "torch<=2.14" --index-url https://download.pytorch.org/whl/cu126`。

## 2. 启动

```powershell
cd server
# 第一次：建 venv、装依赖、（可选）下载模型、启动
powershell -ExecutionPolicy Bypass -File start.ps1 -DownloadModel -ModelSource modelscope
```

`start.ps1` 做的事：

1. 用 Python 3.12 建 `.venv`（没有就自动装）
2. `pip install -r requirements.txt`（torch 默认是 CUDA 轮子，约 2.5 GB；纯 CPU 机器见下文）
3. `-DownloadModel` 时下载 Chinese-CLIP 到 `server/models/`，并把 `.env` 的 `AMBER_MODEL_ID` 指向它
4. 第一次会从 `.env.example` 生成 `.env` —— **先改 `AMBER_TOKEN` 再再跑一次**
5. 打印本机局域网 IP，启动 `app.py`

看到 `Uvicorn running on http://0.0.0.0:8000` 即成功。首次加载模型约 10–30 秒，`GET /health` 的 `status` 从 `loading` 变成 `ok`。

纯 CPU 机器（没有 NVIDIA 显卡）用小得多的 CPU 版 torch：

```powershell
.venv\Scripts\pip install torch --index-url https://download.pytorch.org/whl/cpu
```

## 3. 让手机连上来

1. **防火墙**：只放行「专用网络」，不要对公用网络开放（PowerShell 管理员）：

   ```powershell
   New-NetFirewallRule -DisplayName "Amber encode server" -Direction Inbound -Protocol TCP -LocalPort 8000 -Action Allow -Profile Private
   ```

2. **同 Wi-Fi**：手机端「设置 → PC 地址」填 `http://<PC 局域网 IP>:8000`，token 填 `.env` 里的值，点「测试连接」。
3. **不同网络**：手机和 PC 都装 [Tailscale](https://tailscale.com/)，地址改用 `http://<PC 的 Tailscale IP>:8000`。Tailscale 自带加密；局域网 HTTP 仅限个人自用。
4. 查不到 IP：`start.ps1` 启动时会打印；或 `ipconfig` 看无线/以太网适配器的 IPv4。

## 4. API

所有接口需要 `Authorization: Bearer <AMBER_TOKEN>`。错误统一为 `{"error": {"code": "...", "message": "..."}}`。

### `GET /health`

```json
{"status":"ok","model":"chinese-clip-vit-base-patch16","dim":512,"device":"cuda","torch":"2.x.x","cuda":"12.x","loaded":true,"max_batch":8}
```

手机端用 `model` 字段校验向量版本：和手机里 `embeddings.model` 不一致的向量会被视为过期、需要重算。

### `POST /embed/images`  （`multipart/form-data`）

- 字段 `files`：缩略图 jpg/png，建议 ≤512px，每批 ≤ `AMBER_MAX_BATCH`（默认 8）
- 返回：`{"model":"...","dim":512,"vectors":[[512 floats], ...]}`，顺序与上传一致，已 L2 归一化

### `POST /embed/text`  （`application/json`）

- 请求：`{"text": "夏天的海边"}`
- 返回：`{"model":"...","dim":512,"vector":[512 floats],"vectors":[[512 floats] × 2],"templates":["{q}","一张{q}的图片"]}`，已 L2 归一化
- `vector` = 裸查询（兼容旧客户端）；`vectors` = 同一查询套 `TEXT_TEMPLATES` 各编一遍，手机端对每张图取最大值（短词如「粉色」靠模板才有响应）

### `GET /embed/neutral`

- 返回：`{"model":"...","dim":512,"texts":[6 个中性提示词],"vectors":[[512 floats] × 6]}`，已 L2 归一化
- 用途：手机端用每张图对这组词的平均相似度作为该图的"基线"，查询相似度扣掉基线后再判定相关性（见 [`docs/semantic-threshold.md`](../docs/semantic-threshold.md)）。只与模型有关，手机端每个模型只取一次。

余弦相似度 = 点积。手机端只发缩略图和查询文字，不发原图。

### `GET /model/files` / `GET /model/file/{name}`（离线语义，实验）

- `GET /model/files` → `{"model":"...","files":[{"name":"text_encoder.fp16.onnx","size":205437652,"sha256":"...","clip_model":"..."}, ...]}`
- `GET /model/file/{name}` → 文件本体（`application/octet-stream`），响应头 `X-Amber-SHA256`、`X-Amber-Clip-Model`
- 名字白名单：`text_encoder.fp16.onnx`、`text_encoder.hybrid.onnx`、`text_encoder.int8.onnx`、`text_tokenizer.json`，都在 `app/assets/models/`
- 手机端「设置 → 离线语义（实验）→ 从 PC 下载」用的就是这两个接口，下载后校验 sha256。没导出过模型时列表为空。

## 4b. 导出手机端模型（离线语义，实验）

把 Chinese-CLIP 的**文字塔**导成 ONNX 给手机算查询向量，电脑关机时也能语义搜索（见 [`docs/m4-offline-semantic.md`](../docs/m4-offline-semantic.md)）：

```powershell
cd server
.venv\Scripts\pip install onnx onnxscript onnxruntime     # 导出/量化/对拍用，服务本身不需要
.venv\Scripts\python.exe export_text_encoder.py           # 约 30 s；产物在 ..\app\assets\models\
```

产物：`text_encoder.fp16.onnx`（205 MB，精确）/ `text_encoder.hybrid.onnx`（274 MB，对齐 0.997，**默认**）/ `text_encoder.int8.onnx`（104 MB，对齐 0.96，仅对照）、
`text_tokenizer.json`（给 Dart 分词器）、`export_report.json`（与 PyTorch 的对拍结果）。`.onnx` 不进仓库（超过 GitHub 单文件上限）。

## 5. 配置（`.env`）

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `AMBER_TOKEN` | （必填） | 访问令牌；未设置时服务拒绝所有请求 |
| `AMBER_MODEL_ID` | `OFA-Sys/chinese-clip-vit-base-patch16` | HF/ModelScope 模型 id 或本地目录 |
| `AMBER_DEVICE` | `auto` | `auto` / `cuda` / `cpu` |
| `AMBER_MAX_BATCH` | `8` | 单次图片上限 |
| `AMBER_HOST` / `AMBER_PORT` | `0.0.0.0` / `8000` | 监听地址 |
| `AMBER_LOG_LEVEL` | `info` | |

## 6. 常见问题

- **`torch.cuda.is_available()` 为 False**：检查 `nvidia-smi`；GTX 1650 需要 CUDA 12.x 兼容驱动；不行就 `AMBER_DEVICE=cpu`。
- **pip 装 torch 很慢**：用国内镜像 `pip install -r requirements.txt -i https://pypi.tuna.tsinghua.edu.cn/simple`；torch 轮子仍需从 PyTorch 官方源拉。
- **手机连不上**：确认在同一网段、防火墙放行 8000、`AMBER_HOST=0.0.0.0`；用手机浏览器访问 `http://<IP>:8000/health` 看是否返回 401（401 说明通了、只是没带 token）。
- **模型下载慢**：`download_model.py --source modelscope`。
- **显存不够（4GB）**：已经是 fp16 推理；把 `AMBER_MAX_BATCH` 调小到 4。

## 7. 许可

Chinese-CLIP（Apache-2.0）、PyTorch（BSD-3）、FastAPI（MIT）。本服务只做推理，不分发模型权重本身；公开分发前请逐一确认依赖许可。

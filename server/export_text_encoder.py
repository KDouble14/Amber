"""导出 Chinese-CLIP 文字塔（BERT + text_projection）为 ONNX，并做 fp16 / 动态 int8 两种上机版本；与 PyTorch 对拍。

用法（在 server/ 下，.venv 里要装 onnx / onnxscript / onnxruntime）：
    .venv\\Scripts\\python.exe export_text_encoder.py --out ..\\app\\assets\\models

产物：
    models/onnx-ref/text_encoder.fp32.onnx   参考用（409 MB，与 PyTorch 完全一致；目录在 .gitignore 里）
    <out>/text_encoder.fp16.onnx             精确（205 MB，cos ≥ 0.9999）但 ORT 在内存里转 fp32，进程 +800 MB；⚠️ 不进仓库
    <out>/text_encoder.int8.onnx             全动态 int8（104 MB，内存 +200 MB，16 ms/条）但 cos min ≈ 0.96，会扰动 0.04 量级的阈值
    <out>/text_encoder.hybrid.onnx           折中：注意力投影 int8 + FFN fp32（274 MB，cos min ≈ 0.995）
    <out>/text_tokenizer.json                vocab（token→id）、特殊符号、最大长度——给 Dart 分词器用
    <out>/export_report.json                 对拍结果：各版本与 PyTorch 的余弦、体积
    ../app/test/fixtures/tokenizer_cases.json  分词器对拍样本（Dart 单测用）

输入 input_ids[B,S](int64) + attention_mask[B,S](int64) → text_feature[B,512]（未归一化，手机端自己归一化）。
设计上只导出文字塔，图像塔仍留在 PC。输入不固定序列长度，推理时按实际 token 数喂。
"""

from __future__ import annotations

import argparse
import json
import os
import time

import numpy as np
import torch
from transformers import ChineseCLIPModel, ChineseCLIPProcessor

SERVER_DIR = os.path.dirname(os.path.abspath(__file__))

# 对拍用的句子：覆盖纯中文、中英混排、数字、标点、空白、全角、emoji、长句
SAMPLES = [
    "一张粉色的图片", "粉色", "卡通", "动漫", "去年夏天的海边", "生日蛋糕", "一只猫", "app icon",
    "粉色 Hair 2024！", "猫、蛋糕；红绿灯", "  多个   空格\t制表 ", "全角ＡＢＣ１２３", "emoji 🙂 测试",
    "一只戴着红色围巾的柯基犬在雪地里奔跑，背景是夕阳下的松树林和一座木屋",
    "超星学习通", "UC浏览器", "截图里的文字：2025年10月28日 10:32", "The quick brown fox jumps over the lazy dog",
    "，，。。", "", "a", "0123456789",
]


class TextTower(torch.nn.Module):
    """只包文字塔：CLS 位 → text_projection。输出未做 L2 归一化（和 PC 服务一致，手机端自己归一化）。"""

    def __init__(self, m: ChineseCLIPModel) -> None:
        super().__init__()
        self.m = m

    def forward(self, input_ids: torch.Tensor, attention_mask: torch.Tensor) -> torch.Tensor:
        return self.m.get_text_features(input_ids=input_ids, attention_mask=attention_mask).pooler_output


def l2(x: np.ndarray) -> np.ndarray:
    return x / np.maximum(np.linalg.norm(x, axis=-1, keepdims=True), 1e-12)


def _ffn_matmul_nodes(path: str) -> list[str]:
    """FFN 的两个 MatMul（768→3072 / 3072→768）节点名，按权重形状识别，不依赖导出器的命名。"""
    import onnx

    g = onnx.load(path, load_external_data=False).graph
    shape_of = {i.name: list(i.dims) for i in g.initializer}
    out = []
    for n in g.node:
        if n.op_type == "MatMul" and n.input[1] in shape_of:
            dims = shape_of[n.input[1]]
            if 3072 in dims:
                out.append(n.name)
    return out


def cos(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    return (l2(a) * l2(b)).sum(-1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default=None, help="模型目录；默认读 .env 的 AMBER_MODEL_ID 或本地 models/")
    ap.add_argument("--out", default=os.path.join(SERVER_DIR, "..", "app", "assets", "models"))
    ap.add_argument("--max-length", type=int, default=64, help="手机端截断长度（Chinese-CLIP 训练长度 52，查询都很短）")
    args = ap.parse_args()

    model_dir = args.model
    if not model_dir:
        local = os.path.join(SERVER_DIR, "models", "chinese-clip-vit-base-patch16")
        model_dir = local if os.path.isdir(local) else "OFA-Sys/chinese-clip-vit-base-patch16"
    os.makedirs(args.out, exist_ok=True)

    t0 = time.perf_counter()
    model = ChineseCLIPModel.from_pretrained(model_dir, attn_implementation="eager").eval()
    proc = ChineseCLIPProcessor.from_pretrained(model_dir)
    tok = proc.tokenizer
    print(f"model loaded in {time.perf_counter() - t0:.1f}s from {model_dir}")

    n_params = sum(p.numel() for p in model.text_model.parameters()) + sum(p.numel() for p in model.text_projection.parameters())
    print(f"text tower params: {n_params / 1e6:.1f}M")

    # ---------------------------------------------------------------- PyTorch 参考
    enc = tok(SAMPLES, padding=True, truncation=True, max_length=args.max_length, return_tensors="pt")
    with torch.inference_mode():
        ref = TextTower(model)(enc["input_ids"], enc["attention_mask"]).numpy()

    # ---------------------------------------------------------------- export fp32（参考用，不随 App 发布）
    wrapper = TextTower(model).eval()
    ref_dir = os.path.join(SERVER_DIR, "models", "onnx-ref")
    os.makedirs(ref_dir, exist_ok=True)
    fp32_path = os.path.join(ref_dir, "text_encoder.fp32.onnx")
    ids = enc["input_ids"][:2]
    mask = enc["attention_mask"][:2]
    dyn = {"input_ids": {0: "batch", 1: "seq"}, "attention_mask": {0: "batch", 1: "seq"}, "text_feature": {0: "batch"}}
    t0 = time.perf_counter()
    try:
        torch.onnx.export(
            wrapper, (ids, mask), fp32_path, input_names=["input_ids", "attention_mask"], output_names=["text_feature"],
            dynamic_axes=dyn, opset_version=18, dynamo=True, external_data=False,
        )
        print(f"exported (dynamo) in {time.perf_counter() - t0:.1f}s")
    except Exception as e:  # noqa: BLE001
        print(f"dynamo exporter failed ({type(e).__name__}: {str(e)[:200]}), falling back to TorchScript exporter")
        torch.onnx.export(
            wrapper, (ids, mask), fp32_path, input_names=["input_ids", "attention_mask"], output_names=["text_feature"],
            dynamic_axes=dyn, opset_version=18, dynamo=False, do_constant_folding=True,
        )
        print(f"exported (torchscript) in {time.perf_counter() - t0:.1f}s")

    # ---------------------------------------------------------------- fp16（默认上机）+ 动态 int8（备选，体积减半）
    import onnx
    import onnxruntime as ort
    from onnxruntime.quantization import QuantType, quantize_dynamic
    from onnxruntime.transformers import float16

    fp16_path = os.path.join(args.out, "text_encoder.fp16.onnx")
    t0 = time.perf_counter()
    onnx.save(float16.convert_float_to_float16(onnx.load(fp32_path), keep_io_types=True), fp16_path)
    print(f"fp16 in {time.perf_counter() - t0:.1f}s")

    int8_path = os.path.join(args.out, "text_encoder.int8.onnx")
    t0 = time.perf_counter()
    quantize_dynamic(fp32_path, int8_path, weight_type=QuantType.QInt8, per_channel=True, extra_options={"MatMulConstBOnly": True})
    print(f"int8 in {time.perf_counter() - t0:.1f}s")

    # 折中：注意力投影（768×768）量化 int8 几乎无损，FFN（3072 维）量化才是精度杀手 → FFN 保留 fp32
    hybrid_path = os.path.join(args.out, "text_encoder.hybrid.onnx")
    t0 = time.perf_counter()
    ffn_nodes = _ffn_matmul_nodes(fp32_path)
    quantize_dynamic(fp32_path, hybrid_path, weight_type=QuantType.QInt8, per_channel=True, nodes_to_exclude=ffn_nodes, extra_options={"MatMulConstBOnly": True})
    print(f"hybrid in {time.perf_counter() - t0:.1f}s (FFN fp32: {len(ffn_nodes)} MatMul)")

    # ---------------------------------------------------------------- verify（对拍 PyTorch）
    report: dict = {"params_m": round(n_params / 1e6, 1), "samples": len(SAMPLES), "max_length": args.max_length}
    for name, path in (("fp32", fp32_path), ("fp16", fp16_path), ("int8", int8_path), ("hybrid", hybrid_path)):
        sess = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
        out = np.concatenate([sess.run(None, {"input_ids": enc["input_ids"][i : i + 1].numpy(), "attention_mask": enc["attention_mask"][i : i + 1].numpy()})[0] for i in range(len(SAMPLES))])
        c = cos(out, ref)
        report[name] = {
            "size_mb": round(os.path.getsize(path) / 1e6, 1),
            "cos_min": round(float(c.min()), 5),
            "cos_mean": round(float(c.mean()), 5),
            "max_abs_diff": round(float(np.abs(out - ref).max()), 5),
        }
        print(f"{name}: size={report[name]['size_mb']} MB  cos min={c.min():.5f} mean={c.mean():.5f}  max|diff|={np.abs(out - ref).max():.4f}")
        # 顺便对拍一下：归一化后，与 PyTorch 向量两两余弦矩阵的差异（看排序是否会变）
        q_ref = (l2(ref) @ l2(ref).T)
        q_out = (l2(out) @ l2(out).T)
        report[name]["pairwise_cos_max_delta"] = round(float(np.abs(q_ref - q_out).max()), 5)

    # ---------------------------------------------------------------- tokenizer
    vocab = tok.get_vocab()  # token -> id
    tok_json = {
        "vocab": vocab,
        "cls_id": tok.cls_token_id,
        "sep_id": tok.sep_token_id,
        "pad_id": tok.pad_token_id,
        "unk_id": tok.unk_token_id,
        "max_length": args.max_length,
        "do_lower_case": True,
        "strip_accents": True,  # BertNormalizer: strip_accents=None 且 lowercase=True 时去重音
        "tokenize_chinese_chars": True,
    }
    with open(os.path.join(args.out, "text_tokenizer.json"), "w", encoding="utf-8") as f:
        json.dump(tok_json, f, ensure_ascii=False, separators=(",", ":"))

    # 给 Dart 分词器单测用的对拍样本：句子 → Python 分词器的 token ids
    fixture_cases = []
    for s in SAMPLES:
        ids = tok(s, truncation=True, max_length=args.max_length)["input_ids"]
        fixture_cases.append({"text": s, "ids": ids})
    fixture_dir = os.path.join(SERVER_DIR, "..", "app", "test", "fixtures")
    os.makedirs(fixture_dir, exist_ok=True)
    with open(os.path.join(fixture_dir, "tokenizer_cases.json"), "w", encoding="utf-8") as f:
        json.dump(fixture_cases, f, ensure_ascii=False, indent=1)

    with open(os.path.join(args.out, "export_report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(json.dumps(report, ensure_ascii=False, indent=2))
    print("vocab size:", len(vocab))


if __name__ == "__main__":
    main()

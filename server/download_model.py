"""下载 Chinese-CLIP 权重到本地目录，之后服务可以完全离线加载。

用法：
  python download_model.py                     # 默认 Hugging Face
  python download_model.py --source modelscope # 国内网络推荐（走 AI-ModelScope 镜像）
  python download_model.py --source auto       # 先 HF，失败再 ModelScope

下载后把 .env 里的 AMBER_MODEL_ID 指向打印出来的目录，或者直接用模型 id（transformers 会用本地缓存）。
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

HF_MODEL = "OFA-Sys/chinese-clip-vit-base-patch16"
# ModelScope 上没有 OFA-Sys/... 组织，官方镜像在 AI-ModelScope 名下，内容相同
MODELSCOPE_MODEL = "AI-ModelScope/chinese-clip-vit-base-patch16"
TARGET_DIR = Path(__file__).resolve().parent / "models"


def via_huggingface(model_id: str, target: Path) -> None:
    from huggingface_hub import snapshot_download

    snapshot_download(
        repo_id=model_id,
        local_dir=str(target),
        allow_patterns=["*.json", "*.txt", "*.safetensors", "*.bin", "*.model", "vocab*", "*.md"],
    )


def via_modelscope(model_id: str, target: Path) -> None:
    from modelscope import snapshot_download  # pip install modelscope

    ms_id = model_id if model_id.startswith("AI-ModelScope/") else MODELSCOPE_MODEL
    snapshot_download(model_id=ms_id, local_dir=str(target),
                      # .pt 是官方原版权重，transformers 只读 pytorch_model.bin / *.safetensors，不用下
                      ignore_file_pattern=["*.msgpack", "*.h5", "*.ot", "*.pt", "*.onnx"])


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default=HF_MODEL, help="Hugging Face 模型 id")
    ap.add_argument("--source", choices=["huggingface", "modelscope", "auto"], default="auto")
    args = ap.parse_args()

    target = TARGET_DIR / "chinese-clip-vit-base-patch16"
    target.mkdir(parents=True, exist_ok=True)
    # auto：国内直连 ModelScope 更稳，失败再试 Hugging Face
    order = {
        "huggingface": [via_huggingface],
        "modelscope": [via_modelscope],
        "auto": [via_modelscope, via_huggingface],
    }[args.source]

    last_err: Exception | None = None
    for fn in order:
        try:
            print(f"[download] {fn.__name__} -> {target}")
            fn(args.model, target)
            files = sorted(p.name for p in target.iterdir() if p.is_file())
            print("[done] files:", ", ".join(files))
            print()
            print("把 server/.env 里的 AMBER_MODEL_ID 改成：")
            print(f"  AMBER_MODEL_ID={target}")
            return 0
        except ImportError as e:
            print(f"[skip] {fn.__name__}: {e}")
            last_err = e
        except Exception as e:  # noqa: BLE001
            print(f"[fail] {fn.__name__}: {e}")
            last_err = e
    print("全部下载失败：", last_err, file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())

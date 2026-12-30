"""Chinese-CLIP 编码服务（无状态：只做编码，不落盘、不打日志记录内容）。

模型加载一次常驻；图片和文字走同一个模型各自的塔，输出 L2 归一化的 512 维向量，
因此手机端余弦相似度 = 点积。
"""

from __future__ import annotations

import io
import logging
import os
import threading
import time
from typing import Any

import torch
from PIL import Image, UnidentifiedImageError
from transformers import ChineseCLIPModel, ChineseCLIPProcessor

from config import Settings, get_settings

log = logging.getLogger("amber.clip")

Image.MAX_IMAGE_PIXELS = 80_000_000  # 防止解压炸弹；正常照片远小于此

# 中性提示词：用来估计"这张图对任何文字都有的基线相似度"。
# 实测 Chinese-CLIP 的图文余弦并不校准——自然照片对什么文字都有 ~0.35，应用图标 ~0.32，
# 胡乱的词也能拿到 0.39。手机端用 (查询相似度 − 对这组词的平均相似度) 做判定，见 app/lib/services/search_service.dart。
NEUTRAL_PROMPTS = ["一张照片", "一张图片", "一个图标", "一张截图", "随便什么东西", "图片"]

# 查询模板：CLIP 对短词/泛词不敏感（"粉色" 实测校正分 +0.001），套上 "一张…的图片" 后能拉到 +0.078，
# 而负例在同一模板下仍 ≤ +0.030。手机端对两种模板取最大值。见 docs/semantic-threshold.md。
TEXT_TEMPLATES = ["{q}", "一张{q}的图片"]


class ModelNotReadyError(RuntimeError):
    """模型还在加载。"""


class BadImageError(ValueError):
    """图片无法解码。"""


def _pooler(res: Any) -> torch.Tensor:
    """transformers >= 5 的 get_*_features 返回 BaseModelOutputWithPooling，向量在 .pooler_output；
    4.x 直接返回 Tensor。两种都兼容。"""
    return res.pooler_output if hasattr(res, "pooler_output") else res


def _pick_device(setting: str) -> torch.device:
    if setting == "cuda":
        if not torch.cuda.is_available():
            raise RuntimeError("配置要求 cuda，但当前 PyTorch 看不到 CUDA")
        return torch.device("cuda")
    if setting == "cpu":
        return torch.device("cpu")
    # auto
    if torch.cuda.is_available():
        return torch.device("cuda")
    return torch.device("cpu")


class ClipService:
    """线程安全的多例（其实是单例）Chinese-CLIP 推理器。"""

    def __init__(self, settings: Settings | None = None) -> None:
        self.settings = settings or get_settings()
        self._lock = threading.Lock()
        self._load_lock = threading.Lock()
        self._model: ChineseCLIPModel | None = None
        self._processor: ChineseCLIPProcessor | None = None
        self._device: torch.device | None = None
        self._dim: int | None = None
        self._loaded_at: float | None = None
        self._error: str | None = None
        self._neutral: list[list[float]] | None = None
        self._torch_version = torch.__version__
        self._cuda_version = getattr(torch.version, "cuda", None)

    # ------------------------------------------------------------------ load
    @property
    def is_ready(self) -> bool:
        return self._model is not None

    @property
    def last_error(self) -> str | None:
        return self._error

    def load(self) -> None:
        """加载模型（幂等）。首次调用会真正加载，可能耗时几十秒。

        失败不会抛出到后台线程之外：原因记录在 ``_error``，由 /health 暴露给手机端。
        """
        if self._model is not None:
            return
        with self._load_lock:
            if self._model is not None:
                return
            t0 = time.perf_counter()
            device = _pick_device(self.settings.device)
            src = self.settings.resolved_model_path
            log.info("loading model %s onto %s ...", src, device)
            if (os.sep in src or ":" in src) and not os.path.isdir(src):
                # 看起来是本地路径但目录不存在：给出可操作的提示，而不是让 HF 报 "invalid repo id"
                self._error = f"模型目录不存在: {src}。请先运行 python download_model.py（见 server/README.md），或在 .env 里把 AMBER_MODEL_ID 改成模型 id / 正确目录。"
                log.error("%s", self._error)
                return
            try:
                model = ChineseCLIPModel.from_pretrained(src)
                processor = ChineseCLIPProcessor.from_pretrained(src)
                model.eval()
                model.to(device)
                if device.type == "cuda":
                    # GTX 1650 这类 4GB 显卡用 fp16 足够，省一半显存
                    try:
                        model.half()
                    except Exception as e:  # pragma: no cover - 取决于具体显卡
                        log.warning("half precision unavailable, keep fp32: %s", e)
            except Exception as e:
                self._error = f"{type(e).__name__}: {e}"
                log.exception("model load failed (model_id=%s)", src)
                return
            self._model = model
            self._processor = processor
            self._device = device
            self._dim = int(model.config.projection_dim)
            self._loaded_at = time.time()
            self._error = None
            log.info(
                "model ready in %.1fs: dim=%d device=%s torch=%s cuda=%s",
                time.perf_counter() - t0, self._dim, device, self._torch_version, self._cuda_version,
            )

    def warmup(self) -> None:
        """预热：跑一次 dummy 推理，让 CUDA kernel 编译完成。"""
        self.load()
        assert self._model is not None
        with self._lock:
            img = Image.new("RGB", (224, 224), (128, 128, 128))
            self._embed_images_unlocked([img])
            self._embed_texts_unlocked(["预热"])

    # ---------------------------------------------------------------- health
    def health(self) -> dict[str, Any]:
        if self._device is not None:
            dev = str(self._device)
        elif self.settings.device == "auto":
            dev = "cuda" if torch.cuda.is_available() else "cpu"
        else:
            dev = self.settings.device
        if self.is_ready:
            status = "ok"
        elif self._error:
            status = "error"
        else:
            status = "loading"
        return {
            "status": status,
            "error": self._error,
            "model": self.settings.model_name,
            "model_id": self.settings.resolved_model_path,
            "dim": self._dim,
            "device": dev,
            "torch": self._torch_version,
            "cuda": self._cuda_version,
            "loaded": self.is_ready,
            "max_batch": self.settings.max_batch,
        }

    # ---------------------------------------------------------------- images
    def embed_images(self, blobs: list[bytes]) -> list[list[float]]:
        """批量图片向量，顺序与输入一致。单张解码失败抛 BadImageError(index)。"""
        if not blobs:
            return []
        images: list[Image.Image] = []
        for i, raw in enumerate(blobs):
            try:
                img = Image.open(io.BytesIO(raw))
                img.load()
            except (UnidentifiedImageError, OSError, ValueError) as e:
                raise BadImageError(f"image #{i} cannot be decoded: {e}") from e
            images.append(img.convert("RGB") if img.mode != "RGB" else img)
        self.load()
        assert self._model is not None
        with self._lock:
            feats = self._embed_images_unlocked(images)
        return [self._to_list(f) for f in feats]

    # ------------------------------------------------------------------ text
    def embed_text(self, text: str) -> list[float]:
        self.load()
        assert self._model is not None
        with self._lock:
            feats = self._embed_texts_unlocked([text])
        return self._to_list(feats[0])

    def embed_text_ensemble(self, text: str) -> list[list[float]]:
        """同一查询套 [TEXT_TEMPLATES] 各编一遍；第一个就是裸查询。"""
        self.load()
        assert self._model is not None
        with self._lock:
            feats = self._embed_texts_unlocked([t.format(q=text) for t in TEXT_TEMPLATES])
        return [self._to_list(f) for f in feats]

    def neutral_vectors(self) -> list[list[float]]:
        """[NEUTRAL_PROMPTS] 的文本向量（只与模型有关，加载后算一次缓存）。"""
        self.load()
        assert self._model is not None
        with self._lock:
            if self._neutral is None:
                feats = self._embed_texts_unlocked(NEUTRAL_PROMPTS)
                self._neutral = [self._to_list(f) for f in feats]
            return self._neutral

    # -------------------------------------------------------------- internals
    def _embed_images_unlocked(self, images: list[Image.Image]) -> torch.Tensor:
        assert self._model is not None and self._processor is not None and self._device is not None
        model, processor, device = self._model, self._processor, self._device
        dtype = next(model.parameters()).dtype
        # 预缩小到合理尺寸，避免超大图占用过多内存（processor 还会 resize 到 224）
        shrunk = [self._shrink(img, 1024) for img in images]
        inputs = processor(images=shrunk, return_tensors="pt")
        inputs = {k: v.to(device) for k, v in inputs.items()}
        if dtype == torch.float16:
            inputs = {k: v.half() if v.is_floating_point() else v for k, v in inputs.items()}
        with torch.inference_mode():
            feats = _pooler(model.get_image_features(**inputs))
        return torch.nn.functional.normalize(feats.float(), dim=-1)

    def _embed_texts_unlocked(self, texts: list[str]) -> torch.Tensor:
        assert self._model is not None and self._processor is not None and self._device is not None
        model, processor, device = self._model, self._processor, self._device
        dtype = next(model.parameters()).dtype
        # Chinese-CLIP 的 tokenizer 要求 text 是 list[str]
        inputs = processor(text=list(texts), padding=True, truncation=True, return_tensors="pt")
        inputs = {k: v.to(device) for k, v in inputs.items()}
        if dtype == torch.float16:
            inputs = {k: v.half() if v.is_floating_point() else v for k, v in inputs.items()}
        with torch.inference_mode():
            feats = _pooler(model.get_text_features(**inputs))
        return torch.nn.functional.normalize(feats.float(), dim=-1)

    @staticmethod
    def _shrink(img: Image.Image, max_edge: int) -> Image.Image:
        w, h = img.size
        if max(w, h) <= max_edge:
            return img
        scale = max_edge / max(w, h)
        return img.resize((max(1, int(w * scale)), max(1, int(h * scale))), Image.LANCZOS)

    @staticmethod
    def _to_list(t: torch.Tensor) -> list[float]:
        return [float(x) for x in t.squeeze(0).detach().cpu().tolist()]


_service: ClipService | None = None
_service_lock = threading.Lock()


def get_clip_service() -> ClipService:
    global _service
    if _service is None:
        with _service_lock:
            if _service is None:
                _service = ClipService()
    return _service

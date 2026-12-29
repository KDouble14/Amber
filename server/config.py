"""Amber PC 服务配置（从环境变量 / .env 读取）。"""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

SERVER_DIR = Path(__file__).resolve().parent


class Settings(BaseSettings):
    """所有可调项。优先级：环境变量 > .env > 默认值。"""

    model_config = SettingsConfigDict(
        env_prefix="AMBER_",  # 环境变量 / .env 里的键一律以 AMBER_ 开头，如 AMBER_TOKEN
        env_file=str(SERVER_DIR / ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # 访问令牌：手机端必须在 Authorization: Bearer <token> 里带同样的值
    token: str = ""

    # Chinese-CLIP 模型：Hugging Face / ModelScope 的模型 id，或本地目录
    model_id: str = "OFA-Sys/chinese-clip-vit-base-patch16"

    # 写进 /health 和 embeddings.model 的短名字；手机端用它校验向量版本一致
    model_name: str = "chinese-clip-vit-base-patch16"

    # auto / cuda / cpu
    device: str = "auto"

    # 单次 /embed/images 最多几张
    max_batch: int = 8

    # 单张图片字节上限（手机端只发 ≤512px 缩略图，正常 50–200KB）
    max_image_bytes: int = 8 * 1024 * 1024

    # 文本长度上限（字符）
    max_text_chars: int = 256

    host: str = "0.0.0.0"
    port: int = 8000

    log_level: str = "info"

    @property
    def resolved_model_path(self) -> str:
        """既可以是 HF/ModelScope 的模型 id，也可以是 download_model.py 下载到的本地目录（from_pretrained 两者都接受）。"""
        return self.model_id


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()

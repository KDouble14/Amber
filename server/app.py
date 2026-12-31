"""Amber PC 端编码服务（FastAPI）。

无状态：只做 Chinese-CLIP 编码，不保存图片、不保存向量、日志不记录内容。
所有接口需要 Authorization: Bearer <token>。

  GET  /health
  POST /embed/images   multipart/form-data  files=[缩略图 jpg ...]  每批 ≤ max_batch
  POST /embed/text     application/json     {"text": "夏天的海边"}

启动：python app.py   （或 uvicorn app:app --host 0.0.0.0 --port 8000）
"""

from __future__ import annotations

import hmac
import logging
import os
import sys
import time
from contextlib import asynccontextmanager
from typing import Annotated, Any

import uvicorn
from fastapi import Depends, FastAPI, File, Header, HTTPException, Request, UploadFile
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from clip_service import NEUTRAL_PROMPTS, TEXT_TEMPLATES, BadImageError, ClipService, get_clip_service  # noqa: E402
from config import get_settings  # noqa: E402

log = logging.getLogger("amber.server")


# ----------------------------------------------------------------- errors ----
class ApiError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message


def error_response(status: int, code: str, message: str) -> JSONResponse:
    return JSONResponse(status_code=status, content={"error": {"code": code, "message": message}})


# ------------------------------------------------------------------- auth ----
async def require_token(
    authorization: Annotated[str | None, Header(alias="Authorization")] = None,
) -> None:
    settings = get_settings()
    if not settings.token:
        # 没配置 token 时拒绝服务，避免裸奔在局域网里
        raise ApiError(500, "server_misconfigured", "AMBER_TOKEN is not set on the server")
    if not authorization:
        raise ApiError(401, "unauthorized", "missing Authorization header")
    scheme, _, cred = authorization.partition(" ")
    if scheme.lower() != "bearer" or not hmac.compare_digest(cred.strip(), settings.token):
        raise ApiError(401, "unauthorized", "invalid token")


# ------------------------------------------------------------------ routes ---
class EmbedTextRequest(BaseModel):
    text: str = Field(min_length=1)


@asynccontextmanager
async def lifespan(app: FastAPI):
    # 启动时在后台线程加载模型，避免 /health 阻塞
    import threading

    svc = get_clip_service()
    threading.Thread(target=svc.load, name="clip-load", daemon=True).start()
    yield


app = FastAPI(title="Amber encoding server", version="0.1.0", lifespan=lifespan)


@app.exception_handler(ApiError)
async def api_error_handler(request: Request, exc: ApiError) -> JSONResponse:
    return error_response(exc.status, exc.code, exc.message)


@app.exception_handler(HTTPException)
async def http_error_handler(request: Request, exc: HTTPException) -> JSONResponse:
    msg = exc.detail if isinstance(exc.detail, str) else "request failed"
    return error_response(exc.status_code, "invalid_request", msg)


@app.exception_handler(RequestValidationError)
async def validation_error_handler(request: Request, exc: RequestValidationError) -> JSONResponse:
    # 请求体/查询参数不合法 → 统一成 {"error":{"code","message"}}，方便手机端直接展示
    first = exc.errors()[0] if exc.errors() else {}
    loc = ".".join(str(x) for x in first.get("loc", []) if x != "body")
    msg = first.get("msg", "invalid request")
    return error_response(422, "invalid_request", f"{loc}: {msg}" if loc else msg)


@app.exception_handler(Exception)
async def unhandled_handler(request: Request, exc: Exception) -> JSONResponse:  # pragma: no cover
    log.exception("unhandled error on %s", request.url.path)
    return error_response(500, "internal", "internal server error")


@app.get("/health")
async def health(_: None = Depends(require_token)) -> dict[str, Any]:
    return get_clip_service().health()


def ensure_ready(svc: ClipService) -> None:
    """模型没加载完 / 加载失败时给手机端一个明确的 503，而不是 500。"""
    if svc.is_ready:
        return
    if svc.last_error:
        raise ApiError(503, "model_error", f"model failed to load: {svc.last_error}")
    raise ApiError(503, "model_loading", "model is still loading, retry later")


@app.post("/embed/images")
async def embed_images(
    _: None = Depends(require_token),
    # FastAPI 0.170：没上传文件时不会触发校验错误，而是原样给默认值，所以默认 None 自己判空
    files: Annotated[list[UploadFile] | None, File(description="JPEG/PNG 缩略图，建议 ≤512px")] = None,  # noqa: B008
) -> dict[str, Any]:
    files = files or []
    settings = get_settings()
    svc = get_clip_service()
    if not files:
        raise ApiError(400, "invalid_request", "no files uploaded")
    if len(files) > settings.max_batch:
        raise ApiError(413, "payload_too_large", f"too many files: {len(files)} > {settings.max_batch}")

    blobs: list[bytes] = []
    for i, f in enumerate(files):
        data = await f.read()
        if len(data) > settings.max_image_bytes:
            raise ApiError(413, "payload_too_large", f"file #{i} too large ({len(data)} bytes)")
        if not data:
            raise ApiError(400, "invalid_request", f"file #{i} is empty")
        blobs.append(data)

    ensure_ready(svc)
    t0 = time.perf_counter()
    try:
        vectors = await run_blocking(svc.embed_images, blobs)
    except BadImageError as e:
        raise ApiError(422, "bad_image", str(e))
    log.info("embed_images n=%d in %.0fms", len(blobs), (time.perf_counter() - t0) * 1000)
    return {"model": settings.model_name, "dim": len(vectors[0]) if vectors else 0, "vectors": vectors}


@app.post("/embed/text")
async def embed_text(
    body: EmbedTextRequest,
    _: None = Depends(require_token),
) -> dict[str, Any]:
    settings = get_settings()
    text = body.text.strip()
    if not text:
        raise ApiError(400, "invalid_request", "text is empty")
    if len(text) > settings.max_text_chars:
        raise ApiError(413, "payload_too_large", f"text too long ({len(text)} > {settings.max_text_chars})")
    svc = get_clip_service()
    ensure_ready(svc)
    t0 = time.perf_counter()
    vectors = await run_blocking(svc.embed_text_ensemble, text)
    log.info("embed_text len=%d in %.0fms", len(text), (time.perf_counter() - t0) * 1000)
    # vector = 裸查询（兼容旧客户端）；vectors = 按 TEXT_TEMPLATES 展开的一组，供手机端取最大值
    return {
        "model": settings.model_name,
        "dim": len(vectors[0]),
        "vector": vectors[0],
        "vectors": vectors,
        "templates": TEXT_TEMPLATES,
    }


@app.get("/embed/neutral")
async def embed_neutral(_: None = Depends(require_token)) -> dict[str, Any]:
    """中性提示词的文本向量：手机端用它给每张图扣掉"基线相似度"再判定相关性。"""
    settings = get_settings()
    svc = get_clip_service()
    ensure_ready(svc)
    t0 = time.perf_counter()
    vectors = await run_blocking(svc.neutral_vectors)
    log.info("embed_neutral n=%d in %.0fms", len(vectors), (time.perf_counter() - t0) * 1000)
    return {"model": settings.model_name, "dim": len(vectors[0]), "texts": NEUTRAL_PROMPTS, "vectors": vectors}


# ------------------------------------------------- 端上文字编码器（M4 离线语义）----
# 导出产物在 app/assets/models/（server/export_text_encoder.py），手机端按需下载；文件太大不进 git。
ONNX_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app", "assets", "models"))
ONNX_FILES = ("text_encoder.fp16.onnx", "text_encoder.hybrid.onnx", "text_encoder.int8.onnx", "text_tokenizer.json")


def _onnx_file(name: str) -> str:
    if name not in ONNX_FILES:
        raise ApiError(404, "not_found", f"unknown model file: {name}")
    path = os.path.join(ONNX_DIR, name)
    if not os.path.isfile(path):
        raise ApiError(404, "not_found", f"{name} not exported on this PC; run export_text_encoder.py")
    return path


def _sha256(path: str) -> str:
    import hashlib

    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


@app.get("/model/files")
async def model_files(_: None = Depends(require_token)) -> dict[str, Any]:
    """手机端用来决定要不要下载 / 已有文件是否过期（按 sha256）。"""
    out = []
    for name in ONNX_FILES:
        p = os.path.join(ONNX_DIR, name)
        if os.path.isfile(p):
            out.append({"name": name, "size": os.path.getsize(p), "sha256": _sha256(p)})
    return {"clip_model": get_settings().model_name, "files": out}


@app.get("/model/file/{name}")
async def model_file(name: str, _: None = Depends(require_token)):
    from fastapi.responses import FileResponse

    path = _onnx_file(name)
    return FileResponse(path, media_type="application/octet-stream", filename=name,
                        headers={"X-Amber-SHA256": _sha256(path), "X-Amber-Clip-Model": get_settings().model_name})


async def run_blocking(fn, *args):
    """把同步推理丢到线程池，不阻塞事件循环。"""
    import asyncio

    return await asyncio.get_running_loop().run_in_executor(None, fn, *args)


# -------------------------------------------------------------------- main ---
def main() -> None:
    settings = get_settings()
    logging.basicConfig(
        level=getattr(logging, settings.log_level.upper(), logging.INFO),
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    if not settings.token:
        log.warning("AMBER_TOKEN 未设置，服务会拒绝所有请求。请在 .env 里配置。")
    log.info("Amber encoding server on http://%s:%d (model=%s device=%s)",
             settings.host, settings.port, settings.model_id, settings.device)
    uvicorn.run("app:app", host=settings.host, port=settings.port, log_level=settings.log_level)


if __name__ == "__main__":
    main()

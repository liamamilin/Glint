"""Local Apple Silicon (MPS) Cross-Encoder Reranker backed by BAAI/bge-reranker-v2-m3."""

from __future__ import annotations

import asyncio
import logging
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from typing import Protocol

logger = logging.getLogger("glint.reranker")


class RerankerClient(Protocol):
    model_name: str

    async def score(
        self,
        query: str,
        documents: list[str],
        *,
        timeout_s: float | None = None,
    ) -> list[float] | None:
        """Return raw relevance logits for each document, or None if unavailable/timed out/busy."""

    async def warmup(self) -> None:
        """Preload model weights into memory."""


class LocalBgeReranker:
    """In-process FP16 Cross-Encoder reranker using transformers + torch MPS."""

    def __init__(
        self,
        model_name: str = "BAAI/bge-reranker-v2-m3",
        max_length: int = 256,
        default_timeout_s: float | None = 4.0,
    ) -> None:
        self.model_name = model_name
        self._max_length = max_length
        self._default_timeout_s = default_timeout_s
        self._tokenizer = None
        self._model = None
        self._device: str = "cpu"
        self._load_failed: bool = False
        self._last_skip_reason: str | None = None
        self._last_used_monotonic: float = 0.0
        # Non-blocking guard: prevents retry storms / request pile-ups on the single MPS thread
        # when an earlier call is paging weights back in from macOS swap.
        self._busy_lock = threading.Lock()
        # Pin all PyTorch MPS load & inference calls to a single dedicated OS thread
        # to prevent Apple Metal IOGPUMetalCommandBuffer cross-thread commit assertions.
        self._executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="glint-mps")

    @property
    def last_skip_reason(self) -> str | None:
        """Reason the most recent score() call returned None: 'busy' | 'timeout' | 'load_failed' | None."""
        return self._last_skip_reason

    @property
    def idle_seconds(self) -> float:
        if self._last_used_monotonic <= 0.0:
            return float("inf")
        return max(0.0, time.monotonic() - self._last_used_monotonic)

    @property
    def is_busy(self) -> bool:
        return self._busy_lock.locked()

    def _ensure_loaded_sync(self) -> bool:
        if self._model is not None:
            return True
        if self._load_failed:
            return False
        try:
            import torch
            from transformers import AutoModelForSequenceClassification, AutoTokenizer

            device = "mps" if torch.backends.mps.is_available() else "cpu"
            dtype = torch.float16 if device == "mps" else torch.float32
            logger.info("Loading local reranker '%s' on %s (%s)...", self.model_name, device, dtype)
            tok = AutoTokenizer.from_pretrained(self.model_name, local_files_only=True)
            model = AutoModelForSequenceClassification.from_pretrained(
                self.model_name,
                dtype=dtype,
                local_files_only=True,
            ).to(device).eval()
            self._tokenizer = tok
            self._model = model
            self._device = device
            logger.info("Loaded local reranker '%s' on %s", self.model_name, device)
            return True
        except Exception as exc:
            self._load_failed = True
            logger.warning("Local reranker '%s' unavailable (will fall back): %s", self.model_name, exc)
            return False

    def _score_sync(self, query: str, documents: list[str]) -> list[float] | None:
        if not documents or not self._ensure_loaded_sync():
            return None
        import torch

        pairs = [[query, doc] for doc in documents]
        with torch.inference_mode():
            if len(pairs) < 8:
                inputs = self._tokenizer(  # type: ignore[misc]
                    pairs,
                    padding=True,
                    truncation=True,
                    max_length=self._max_length,
                    return_tensors="pt",
                ).to(self._device)
                logits = self._model(**inputs).logits.view(-1)  # type: ignore[misc]
                return [float(s) for s in logits.float().cpu().tolist()]

            # Lossless 2-bucket length-sorted micro-batching: cuts ~28% padding waste on MPS
            # with zero logit drift (verified Max|Δ|=0.000, P50 -70ms / P95 -75ms on M4 Pro).
            raw = self._tokenizer(  # type: ignore[misc]
                pairs,
                padding=False,
                truncation=True,
                max_length=self._max_length,
            )
            lengths = [len(ids) for ids in raw["input_ids"]]
            order = sorted(range(len(pairs)), key=lambda i: lengths[i])
            split = len(order) // 2
            out = [0.0] * len(pairs)
            for group in (order[:split], order[split:]):
                sub_pairs = [pairs[i] for i in group]
                inputs = self._tokenizer(  # type: ignore[misc]
                    sub_pairs,
                    padding=True,
                    truncation=True,
                    max_length=self._max_length,
                    return_tensors="pt",
                ).to(self._device)
                logits = self._model(**inputs).logits.view(-1).float().cpu().tolist()  # type: ignore[misc]
                for idx_pos, sc in zip(group, logits):
                    out[idx_pos] = float(sc)
            return out

    def _score_sync_guarded(self, query: str, documents: list[str]) -> list[float] | None:
        """Run _score_sync while owning _busy_lock (caller must acquire _busy_lock first)."""
        try:
            res = self._score_sync(query, documents)
            self._last_used_monotonic = time.monotonic()
            return res
        finally:
            self._busy_lock.release()

    async def score(
        self,
        query: str,
        documents: list[str],
        *,
        timeout_s: float | None = None,
    ) -> list[float] | None:
        if self._load_failed:
            self._last_skip_reason = "load_failed"
            return None
        if not documents:
            self._last_skip_reason = None
            return None
        if not self._busy_lock.acquire(blocking=False):
            self._last_skip_reason = "busy"
            logger.warning(
                "Local reranker '%s' is busy with an in-flight call; skipping to fast fallback",
                self.model_name,
            )
            return None

        self._last_skip_reason = None
        loop = asyncio.get_running_loop()
        effective_timeout = self._default_timeout_s if timeout_s is None else timeout_s
        try:
            fut = loop.run_in_executor(self._executor, self._score_sync_guarded, query, documents)
        except Exception:
            self._busy_lock.release()
            raise

        def _consume_bg_exception(f: asyncio.Future[object]) -> None:
            if not f.cancelled():
                exc = f.exception()
                if exc is not None:
                    logger.warning("Background reranker worker failed after timeout: %s", exc)

        fut.add_done_callback(_consume_bg_exception)
        if effective_timeout is None or effective_timeout <= 0:
            res = await fut
            if res is None and self._load_failed:
                self._last_skip_reason = "load_failed"
            return res

        try:
            res = await asyncio.wait_for(asyncio.shield(fut), timeout=effective_timeout)
            if res is None and self._load_failed:
                self._last_skip_reason = "load_failed"
            return res
        except asyncio.TimeoutError:
            self._last_skip_reason = "timeout"
            logger.warning(
                "Local reranker '%s' timed out after %.1fs; returning fast fallback while worker finishes warming in background",
                self.model_name,
                effective_timeout,
            )
            return None

    async def warmup(self) -> None:
        if not self._busy_lock.acquire(blocking=False):
            return
        loop = asyncio.get_running_loop()
        await loop.run_in_executor(
            self._executor,
            self._score_sync_guarded,
            "warmup",
            ["warmup document"],
        )

    async def keep_warm(self) -> bool:
        """Touch model weights with a minimal 1-pair pass to prevent macOS swap eviction."""
        if self._load_failed or self._model is None:
            return False
        if not self._busy_lock.acquire(blocking=False):
            return False
        loop = asyncio.get_running_loop()
        t0 = time.perf_counter()
        try:
            await loop.run_in_executor(self._executor, self._score_sync_guarded, "k", ["k"])
            dt_ms = (time.perf_counter() - t0) * 1000.0
            if dt_ms >= 250.0:
                logger.info("Keep-warm touched '%s' weights in %.1fms", self.model_name, dt_ms)
            return True
        except Exception as exc:
            logger.warning("Keep-warm pass failed: %s", exc)
            return False

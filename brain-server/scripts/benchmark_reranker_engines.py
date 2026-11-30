"""Lossless Reranker Engine A/B Benchmark on Apple Silicon (M-series).

Compares identical BAAI/bge-reranker-v2-m3 weights across execution strategies
on the exact same Stage-1 candidates and Golden Eval cases:
  1. pytorch_mps_fp16          (original baseline: single batch, padding=True)
  2. pytorch_mps_fp16_2bucket  (current live: 2-bucket length-sorted micro-batches)
  3. mlx_fp16                  (Apple MLX FP16 single batch, same safetensors)
  4. mlx_fp16_2bucket          (Apple MLX FP16 + 2-bucket length-sorted)
  5. mlx_int8_2bucket          (Apple MLX 8-bit encoder Linear + FP16 emb/head + 2-bucket)
  6. pytorch_mps_bf16          (optional via --include-bf16)
  7. onnx_cpu                  (optional via --include-onnx-cpu)

Reports token padding waste, P50/P95/Max rerank ms, speedup vs baseline,
max |delta logit| vs baseline, and Golden Eval Hit@1 / Hit@3 / Forbidden / Ortho.
"""

from __future__ import annotations

import argparse
import asyncio
import statistics
import sys
import time
from pathlib import Path
from typing import Any, Callable

import numpy as np
import torch
import yaml
from transformers import AutoModelForSequenceClassification, AutoTokenizer

BRAIN_DIR = Path(__file__).resolve().parents[1]
if str(BRAIN_DIR) not in sys.path:
    sys.path.insert(0, str(BRAIN_DIR))

from config import settings
from router import OllamaClient
from skills.lens_router import (
    LensRouterSkill,
    _rerank_doc_text,
    _strip_style_modifiers,
    _vague_signal_score,
)

DEFAULT_GOLDEN = BRAIN_DIR.parent / "recognition-library" / "eval" / "golden_cases.yaml"
ONNX_CACHE_DIR = Path("/tmp/glint-reranker-onnx")


def _mps_sync() -> None:
    if torch.backends.mps.is_available():
        torch.mps.synchronize()


def _prepare_eval_batches(
    skill: LensRouterSkill,
    cases: list[dict[str, Any]],
    q_vecs: dict[str, Any],
) -> list[dict[str, Any]]:
    bt_cfg = skill._policy.get("l3_breakthrough") or {}
    prepared: list[dict[str, Any]] = []
    for case in cases:
        trimmed = case["input_text"].strip()[: skill._max_input_chars]
        rtext = _strip_style_modifiers(trimmed)
        vague_sig = _vague_signal_score(trimmed)
        q_vec = q_vecs.get(case["id"])
        sim_map: dict[str, float] = {}
        if q_vec is not None and skill._embed_matrix is not None:
            sims = (skill._embed_matrix @ q_vec).reshape(-1)
            sim_map = {cid: float(sims[idx]) for idx, cid in enumerate(skill._embed_ids)}

        candidates = skill._hybrid_recall_candidates(
            input_text=rtext,
            app_name=case["app_name"],
            sim_map=sim_map,
            vague_signal=vague_sig,
        )
        shadow_candidates = skill._shadow_recall_candidates(
            input_text=rtext,
            q_vec=q_vec,
            bt_cfg=bt_cfg,
        )
        docs = (
            [_rerank_doc_text(l, query=rtext) for _, l in candidates]
            + [_rerank_doc_text(l, query=rtext) for _, l in shadow_candidates]
        )
        prepared.append(
            {
                "case": case,
                "rtext": rtext,
                "vague_sig": vague_sig,
                "candidates": candidates,
                "shadow_candidates": shadow_candidates,
                "docs": docs,
            }
        )
    return prepared


def _audit_token_padding(tokenizer: Any, prepared: list[dict[str, Any]], max_length: int) -> None:
    all_lens: list[int] = []
    batch_maxes: list[int] = []
    total_real = 0
    total_padded = 0
    for item in prepared:
        pairs = [[item["rtext"], d] for d in item["docs"]]
        enc = tokenizer(pairs, padding=False, truncation=True, max_length=max_length)
        lens = [len(ids) for ids in enc["input_ids"]]
        bmax = max(lens) if lens else 0
        all_lens.extend(lens)
        batch_maxes.append(bmax)
        total_real += sum(lens)
        total_padded += bmax * len(lens)

    s = sorted(all_lens)
    waste_pct = (1.0 - total_real / max(1, total_padded)) * 100.0
    print("\n=== Token Length & Padding Waste Audit (max_length=%d) ===" % max_length)
    print(
        f"  doc tokens : min={s[0]} | p50={int(statistics.median(s))} | "
        f"p90={s[int(len(s)*0.90)]} | p95={s[int(len(s)*0.95)]} | max={s[-1]}"
    )
    print(
        f"  batch max  : p50={int(statistics.median(batch_maxes))} | max={max(batch_maxes)} | "
        f"padding waste={waste_pct:.1f}% (real={total_real} vs padded={total_padded})"
    )


def _score_eval(
    skill: LensRouterSkill,
    prepared: list[dict[str, Any]],
    score_fn: Callable[[str, list[str]], list[float]],
    baseline_scores: list[list[float]] | None = None,
) -> tuple[dict[str, Any], list[list[float]]]:
    bt_cfg = skill._policy.get("l3_breakthrough") or {}
    # Warmup 3 batches
    for item in prepared[:3]:
        score_fn(item["rtext"], item["docs"])

    lat_ms: list[float] = []
    all_scores: list[list[float]] = []
    max_delta = 0.0
    hit1 = hit3 = forb = ortho = 0

    for idx, item in enumerate(prepared):
        t0 = time.perf_counter()
        scores = score_fn(item["rtext"], item["docs"])
        dt = (time.perf_counter() - t0) * 1000.0
        lat_ms.append(dt)
        all_scores.append(scores)

        if baseline_scores is not None:
            for a, b in zip(scores, baseline_scores[idx]):
                max_delta = max(max_delta, abs(a - b))

        n_l4 = len(item["candidates"])
        l4_scores = scores[:n_l4]
        sh_scores = scores[n_l4:]
        case = item["case"]
        cards, l4_raw_ce, low_conf = skill._select_from_reranker(
            candidates=item["candidates"],
            rerank_scores=l4_scores,
            app_name=case["app_name"],
            vague_signal=item["vague_sig"],
        )
        if item["shadow_candidates"] and sh_scores:
            cards = skill._apply_l3_breakthrough(
                l4_cards=cards,
                l4_raw_ce_by_id=l4_raw_ce,
                shadow_candidates=item["shadow_candidates"],
                shadow_scores=sh_scores,
                bt_cfg=bt_cfg,
                app_name=case["app_name"],
                vague_signal=item["vague_sig"],
                low_conf_deficit=low_conf,
            )

        got_ids = [c.id for c in cards]
        got_prims = [c.primitive or c.dimension for c in cards]
        exp_ids = set(case.get("expected_ids") or [])
        forb_ids = set(case.get("forbidden_ids") or [])
        if got_ids and got_ids[0] in exp_ids:
            hit1 += 1
        if any(cid in exp_ids for cid in got_ids):
            hit3 += 1
        if any(cid in forb_ids for cid in got_ids):
            forb += 1
        if len(set(got_prims)) == len(got_prims):
            ortho += 1

    n = max(1, len(prepared))
    s_lat = sorted(lat_ms)
    return (
        {
            "p50": statistics.median(s_lat),
            "p95": s_lat[min(len(s_lat) - 1, int(len(s_lat) * 0.95))],
            "max": s_lat[-1],
            "max_delta": max_delta,
            "hit1": hit1 / n * 100.0,
            "hit3": hit3 / n * 100.0,
            "forb": forb / n * 100.0,
            "ortho": ortho / n * 100.0,
        },
        all_scores,
    )


def _make_torch_scorer(model: Any, tokenizer: Any, device: str, max_length: int, bucketed: bool = False):
    def _score(query: str, docs: list[str]) -> list[float]:
        pairs = [[query, d] for d in docs]
        if not bucketed or len(pairs) < 8:
            with torch.inference_mode():
                inputs = tokenizer(
                    pairs,
                    padding=True,
                    truncation=True,
                    max_length=max_length,
                    return_tensors="pt",
                ).to(device)
                logits = model(**inputs).logits.view(-1)
                _mps_sync()
                return [float(x) for x in logits.float().cpu().tolist()]

        # 2-bucket length-sorted micro-batching (lossless: cuts padding waste on short docs)
        raw = tokenizer(pairs, padding=False, truncation=True, max_length=max_length)
        lengths = [len(ids) for ids in raw["input_ids"]]
        order = sorted(range(len(pairs)), key=lambda i: lengths[i])
        split = len(order) // 2
        out = [0.0] * len(pairs)
        with torch.inference_mode():
            for group in (order[:split], order[split:]):
                sub_pairs = [pairs[i] for i in group]
                inputs = tokenizer(
                    sub_pairs,
                    padding=True,
                    truncation=True,
                    max_length=max_length,
                    return_tensors="pt",
                ).to(device)
                logits = model(**inputs).logits.view(-1).float().cpu().tolist()
                for idx_pos, sc in zip(group, logits):
                    out[idx_pos] = float(sc)
            _mps_sync()
        return out

    return _score


def _try_onnx_benchmark(
    model_name: str,
    tokenizer: Any,
    max_length: int,
    skill: LensRouterSkill,
    prepared: list[dict[str, Any]],
    baseline_scores: list[list[float]],
) -> list[tuple[str, dict[str, Any]]]:
    try:
        import onnxruntime as ort  # type: ignore[import-not-found]
    except ImportError:
        print("\n[INFO] onnxruntime not installed. To benchmark ONNX + CoreML EP:")
        print("       pip install onnxruntime onnx")
        return []

    ONNX_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    onnx_path = ONNX_CACHE_DIR / "bge_reranker_v2_m3.onnx"
    if not onnx_path.exists():
        try:
            import onnx  # noqa: F401
        except ImportError:
            print("\n[INFO] onnx package not installed for export. Run: pip install onnx")
            return []
        print(f"\nExporting {model_name} to ONNX (one-time cache at {onnx_path})...")
        cpu_model = AutoModelForSequenceClassification.from_pretrained(
            model_name, dtype=torch.float32, local_files_only=True
        ).eval()
        dummy = tokenizer([["q", "d"]], padding=True, truncation=True, max_length=max_length, return_tensors="pt")
        try:
            torch.onnx.export(
                cpu_model,
                (dummy["input_ids"], dummy["attention_mask"]),
                str(onnx_path),
                input_names=["input_ids", "attention_mask"],
                output_names=["logits"],
                dynamic_axes={
                    "input_ids": {0: "batch", 1: "seq"},
                    "attention_mask": {0: "batch", 1: "seq"},
                    "logits": {0: "batch"},
                },
                opset_version=17,
                dynamo=False,
            )
        except TypeError:
            torch.onnx.export(
                cpu_model,
                (dummy["input_ids"], dummy["attention_mask"]),
                str(onnx_path),
                input_names=["input_ids", "attention_mask"],
                output_names=["logits"],
                dynamic_axes={
                    "input_ids": {0: "batch", 1: "seq"},
                    "attention_mask": {0: "batch", 1: "seq"},
                    "logits": {0: "batch"},
                },
                opset_version=17,
            )

    results: list[tuple[str, dict[str, Any]]] = []
    providers_to_try: list[tuple[str, list[Any]]] = [("onnx_cpu", ["CPUExecutionProvider"])]

    for label, provs in providers_to_try:
        try:
            sess = ort.InferenceSession(str(onnx_path), providers=provs)

            def _ort_score(query: str, docs: list[str], _sess: Any = sess) -> list[float]:
                pairs = [[query, d] for d in docs]
                enc = tokenizer(
                    pairs,
                    padding=True,
                    truncation=True,
                    max_length=max_length,
                    return_tensors="np",
                )
                out = _sess.run(
                    None,
                    {
                        "input_ids": enc["input_ids"].astype(np.int64),
                        "attention_mask": enc["attention_mask"].astype(np.int64),
                    },
                )[0]
                return [float(x) for x in np.asarray(out).reshape(-1).tolist()]

            metrics, _ = _score_eval(skill, prepared, _ort_score, baseline_scores=baseline_scores)
            results.append((label, metrics))
        except Exception as exc:
            print(f"[WARN] {label} failed: {exc}")
    return results


def _clear_mlx_cache() -> None:
    try:
        import mlx.core as mx

        clear_fn = getattr(mx, "clear_cache", None) or getattr(getattr(mx, "metal", None), "clear_cache", None)
        if callable(clear_fn):
            clear_fn()
    except Exception:
        pass


def _try_mlx_benchmark(
    model_name: str,
    tokenizer: Any,
    max_length: int,
    skill: LensRouterSkill,
    prepared: list[dict[str, Any]],
    baseline_scores: list[list[float]],
) -> list[tuple[str, dict[str, Any]]]:
    try:
        import mlx.core as mx  # noqa: F401
        from mlx_reranker import build_mlx_xlm_roberta, score_mlx_pairs
    except ImportError:
        return []

    results: list[tuple[str, dict[str, Any]]] = []

    # 1. MLX FP16 (single batch & 2-bucket)
    try:
        print(f"\nLoading {model_name} into Apple MLX (FP16)...")
        mlx_fp16 = build_mlx_xlm_roberta(model_name, dtype_str="float16", quantize_bits=None)
        m_single, _ = _score_eval(
            skill,
            prepared,
            lambda q, docs, _m=mlx_fp16: score_mlx_pairs(_m, tokenizer, q, docs, max_length=max_length, bucketed=False),
            baseline_scores=baseline_scores,
        )
        results.append(("mlx_fp16", m_single))

        m_bkt, _ = _score_eval(
            skill,
            prepared,
            lambda q, docs, _m=mlx_fp16: score_mlx_pairs(_m, tokenizer, q, docs, max_length=max_length, bucketed=True),
            baseline_scores=baseline_scores,
        )
        results.append(("mlx_fp16_2bucket", m_bkt))
        del mlx_fp16
        _clear_mlx_cache()
    except Exception as exc:
        print(f"[WARN] mlx_fp16 failed: {exc}")

    # 2. MLX 8-bit quantized encoder Linear + FP16 embeddings/head + 2-bucket
    try:
        print(f"Loading {model_name} into Apple MLX (INT8 encoder + FP16 head)...")
        mlx_q8 = build_mlx_xlm_roberta(model_name, dtype_str="float16", quantize_bits=8, quantize_group_size=64)
        m_q8, _ = _score_eval(
            skill,
            prepared,
            lambda q, docs, _m=mlx_q8: score_mlx_pairs(_m, tokenizer, q, docs, max_length=max_length, bucketed=True),
            baseline_scores=baseline_scores,
        )
        results.append(("mlx_int8_2bucket", m_q8))
        del mlx_q8
        _clear_mlx_cache()
    except Exception as exc:
        print(f"[WARN] mlx_int8_2bucket failed: {exc}")

    return results


async def main_async(
    cases_path: Path,
    max_length: int,
    include_bf16: bool = False,
    include_onnx_cpu: bool = False,
) -> None:
    inference = OllamaClient(settings)
    assert settings.dist_dir is not None
    skill = LensRouterSkill(
        dist_dir=settings.dist_dir,
        policy_path=settings.policy_path,
        inference=inference,
        reranker=None,
        top_k=settings.top_k_cards,
        max_input_chars=settings.max_input_chars,
    )
    data = yaml.safe_load(cases_path.read_text(encoding="utf-8")) or {}
    cases = data.get("cases", [])
    print(f"Pre-embedding {len(cases)} cases from {cases_path.name} (release={skill.release_version})...")
    q_vecs: dict[str, Any] = {}
    for case in cases:
        trimmed = case["input_text"].strip()[: skill._max_input_chars]
        q_vecs[case["id"]] = await skill._embed_query(_strip_style_modifiers(trimmed))
    await inference.close()

    prepared = _prepare_eval_batches(skill, cases, q_vecs)
    model_name = settings.reranker_model
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    tokenizer = AutoTokenizer.from_pretrained(model_name, local_files_only=True)
    _audit_token_padding(tokenizer, prepared, max_length=max_length)

    rows: list[tuple[str, dict[str, Any]]] = []

    # 1. Baseline: PyTorch MPS FP16 single batch
    model_fp16 = AutoModelForSequenceClassification.from_pretrained(
        model_name,
        dtype=torch.float16 if device == "mps" else torch.float32,
        local_files_only=True,
    ).to(device).eval()
    base_metrics, base_scores = _score_eval(
        skill, prepared, _make_torch_scorer(model_fp16, tokenizer, device, max_length, bucketed=False)
    )
    rows.append(("pytorch_mps_fp16 (base)", base_metrics))

    # 2. PyTorch MPS FP16 2-bucket length-sorted micro-batching (current live)
    bkt_metrics, _ = _score_eval(
        skill,
        prepared,
        _make_torch_scorer(model_fp16, tokenizer, device, max_length, bucketed=True),
        baseline_scores=base_scores,
    )
    rows.append(("pytorch_mps_fp16_2bucket", bkt_metrics))
    del model_fp16
    if device == "mps":
        torch.mps.empty_cache()

    # 3. Apple MLX (same safetensors weights: FP16, FP16+2bucket, INT8+2bucket)
    rows.extend(_try_mlx_benchmark(model_name, tokenizer, max_length, skill, prepared, base_scores))

    # 4. Optional PyTorch MPS BF16
    if include_bf16 and device == "mps":
        try:
            model_bf16 = AutoModelForSequenceClassification.from_pretrained(
                model_name, dtype=torch.bfloat16, local_files_only=True
            ).to(device).eval()
            bf_metrics, _ = _score_eval(
                skill,
                prepared,
                _make_torch_scorer(model_bf16, tokenizer, device, max_length, bucketed=False),
                baseline_scores=base_scores,
            )
            rows.append(("pytorch_mps_bf16", bf_metrics))
            del model_bf16
            torch.mps.empty_cache()
        except Exception as exc:
            print(f"[WARN] pytorch_mps_bf16 skipped: {exc}")

    # 5. Optional ONNX Runtime CPU only (CoreML EP with dynamic shapes recompiles & caches
    # a ~1.1GB MLProgram per unique (batch, seq) shape, causing 30GB+ RAM blowup — never enable!)
    if include_onnx_cpu:
        rows.extend(_try_onnx_benchmark(model_name, tokenizer, max_length, skill, prepared, base_scores))

    base_p50 = base_metrics["p50"]
    print("\n=== Lossless Reranker Engine A/B Comparison ===")
    header = (
        f"{'Engine':26s} | {'P50ms':>6s} | {'P95ms':>6s} | {'MaxMs':>6s} | "
        f"{'Speedup':>7s} | {'Max|Δ|':>6s} | {'Hit@1':>6s} | {'Hit@3':>6s} | {'Forb':>5s}"
    )
    print(header)
    print("-" * len(header))
    for name, m in rows:
        sp = base_p50 / max(0.1, m["p50"])
        print(
            f"{name:26s} | {m['p50']:6.1f} | {m['p95']:6.1f} | {m['max']:6.1f} | "
            f"{sp:6.2f}x | {m['max_delta']:6.3f} | {m['hit1']:5.1f}% | {m['hit3']:5.1f}% | {m['forb']:4.1f}%"
        )


def main() -> int:
    parser = argparse.ArgumentParser(description="Lossless reranker engine benchmark")
    parser.add_argument("--cases", default=str(DEFAULT_GOLDEN))
    parser.add_argument("--max-length", type=int, default=256)
    parser.add_argument("--include-bf16", action="store_true")
    parser.add_argument("--include-onnx-cpu", action="store_true")
    args = parser.parse_args()
    asyncio.run(
        main_async(
            Path(args.cases),
            args.max_length,
            include_bf16=args.include_bf16,
            include_onnx_cpu=args.include_onnx_cpu,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

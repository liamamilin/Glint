"""Lightweight Multilingual Cross-Encoder Reranker A/B Benchmark (Golden 34 + Meta 40).

Compares candidate ~278M-306M (12-layer) multilingual Cross-Encoders against
the live 568M (24-layer) BAAI/bge-reranker-v2-m3 baseline under identical
Stage-1 candidates and 2-bucket MPS FP16 inference.

Reports for each model:
  - Rerank latency: P50 / P95 / Max (ms) and speedup vs baseline
  - Raw logit distribution (min / p50 / max)
  - Quality on Golden Eval (34 cases) and Meta Cards (40 cases):
      both Raw logits (direct drop-in) and Affine-calibrated logits
      (fitted on Golden mean/std only, zero leakage onto Meta Cards)
  - Missed case IDs vs quality floor
"""

from __future__ import annotations

import argparse
import asyncio
import gc
import statistics
import sys
import time
from pathlib import Path
from typing import Any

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
DEFAULT_META = BRAIN_DIR.parent / "meta-vault" / "eval" / "meta_cards.yaml"

DEFAULT_CANDIDATES: list[dict[str, Any]] = [
    {
        "label": "bge-reranker-v2-m3 (base)",
        "model_id": "BAAI/bge-reranker-v2-m3",
        "trust_remote_code": False,
        "local_only": True,
    },
    {
        "label": "bge-reranker-base (278M)",
        "model_id": "BAAI/bge-reranker-base",
        "trust_remote_code": False,
        "local_only": False,
    },
    {
        "label": "gte-multilingual-base (306M)",
        "model_id": "Alibaba-NLP/gte-multilingual-reranker-base",
        "trust_remote_code": True,
        "revision": "8215cf0",
        "local_only": False,
    },
    {
        "label": "jina-v2-multilingual (278M)",
        "model_id": "jinaai/jina-reranker-v2-base-multilingual",
        "trust_remote_code": True,
        "local_only": False,
    },
]


def _mps_sync() -> None:
    if torch.backends.mps.is_available():
        torch.mps.synchronize()


async def _prepare_suite(
    skill: LensRouterSkill,
    cases_path: Path,
) -> list[dict[str, Any]]:
    data = yaml.safe_load(cases_path.read_text(encoding="utf-8")) or {}
    cases = data.get("cases", [])
    bt_cfg = skill._policy.get("l3_breakthrough") or {}
    prepared: list[dict[str, Any]] = []
    for case in cases:
        trimmed = case["input_text"].strip()[: skill._max_input_chars]
        rtext = _strip_style_modifiers(trimmed)
        vague_sig = _vague_signal_score(trimmed)
        q_vec = await skill._embed_query(rtext)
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


def _score_2bucket(
    model: Any,
    tokenizer: Any,
    device: str,
    query: str,
    docs: list[str],
    max_length: int,
) -> list[float]:
    pairs = [[query, d] for d in docs]
    with torch.inference_mode():
        if len(pairs) < 8:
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

        raw = tokenizer(pairs, padding=False, truncation=True, max_length=max_length)
        lengths = [len(ids) for ids in raw["input_ids"]]
        order = sorted(range(len(pairs)), key=lambda i: lengths[i])
        split = len(order) // 2
        out = [0.0] * len(pairs)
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


def _evaluate_scores(
    skill: LensRouterSkill,
    prepared: list[dict[str, Any]],
    all_scores: list[list[float]],
    scale: float = 1.0,
    shift: float = 0.0,
) -> dict[str, Any]:
    bt_cfg = skill._policy.get("l3_breakthrough") or {}
    hit1 = hit3 = forb = ortho = 0
    miss_h1: list[str] = []
    miss_h3: list[str] = []
    hit_forb: list[str] = []

    for item, raw_scores in zip(prepared, all_scores):
        scores = [s * scale + shift for s in raw_scores]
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
        cid = str(case["id"])
        if got_ids and got_ids[0] in exp_ids:
            hit1 += 1
        else:
            miss_h1.append(f"{cid}(got={got_ids[0] if got_ids else 'none'})")
        if any(x in exp_ids for x in got_ids):
            hit3 += 1
        else:
            miss_h3.append(cid)
        if any(x in forb_ids for x in got_ids):
            forb += 1
            hit_forb.append(cid)
        if len(set(got_prims)) == len(got_prims):
            ortho += 1

    n = max(1, len(prepared))
    return {
        "hit1": hit1 / n * 100.0,
        "hit3": hit3 / n * 100.0,
        "forb": forb / n * 100.0,
        "ortho": ortho / n * 100.0,
        "miss_h1": miss_h1,
        "miss_h3": miss_h3,
        "hit_forb": hit_forb,
    }


def _patch_transformers_v5_compat() -> None:
    """Restore two v4 helpers removed in transformers v5 that GTE & Jina remote code import."""
    import transformers.models.xlm_roberta.modeling_xlm_roberta as xlmr_mod
    from transformers.modeling_utils import PreTrainedModel

    if not hasattr(xlmr_mod, "create_position_ids_from_input_ids"):
        def _create_position_ids_from_input_ids(
            input_ids: torch.Tensor,
            padding_idx: int,
            past_key_values_length: int = 0,
        ) -> torch.Tensor:
            mask = input_ids.ne(padding_idx).int()
            incremental_indices = (
                torch.cumsum(mask, dim=1).type_as(mask) + past_key_values_length
            ) * mask
            return incremental_indices.long() + padding_idx

        xlmr_mod.create_position_ids_from_input_ids = _create_position_ids_from_input_ids  # type: ignore[attr-defined]

    if not hasattr(PreTrainedModel, "get_extended_attention_mask"):
        def _get_extended_attention_mask(
            self: Any,
            attention_mask: torch.Tensor,
            input_shape: tuple[int, ...],
            device: Any = None,
            dtype: Any = None,
        ) -> torch.Tensor:
            if dtype is None:
                dtype = getattr(self, "dtype", torch.float32)
            if attention_mask.dim() == 3:
                ext = attention_mask[:, None, :, :]
            elif attention_mask.dim() == 2:
                ext = attention_mask[:, None, None, :]
            else:
                raise ValueError(f"Unsupported attention_mask dim: {attention_mask.shape}")
            ext = ext.to(dtype=dtype)
            return (1.0 - ext) * torch.finfo(dtype).min

        PreTrainedModel.get_extended_attention_mask = _get_extended_attention_mask  # type: ignore[attr-defined]


def _load_model_and_tokenizer(spec: dict[str, Any], device: str) -> tuple[Any, Any]:
    from transformers import AutoConfig

    _patch_transformers_v5_compat()
    model_id = spec["model_id"]
    trc = bool(spec.get("trust_remote_code", False))
    local_only = bool(spec.get("local_only", False))
    revision = spec.get("revision")
    dtype = torch.float16 if device == "mps" else torch.float32

    common_kwargs: dict[str, Any] = {
        "trust_remote_code": trc,
        "local_files_only": local_only,
    }
    if revision:
        common_kwargs["revision"] = revision

    tokenizer = AutoTokenizer.from_pretrained(model_id, **common_kwargs)
    config = AutoConfig.from_pretrained(model_id, **common_kwargs)
    # Disable CUDA-only unpadding / xformers flags on Apple MPS to prevent Metal indexing crashes
    if device == "mps":
        if hasattr(config, "unpad_inputs"):
            config.unpad_inputs = False
        if hasattr(config, "use_memory_efficient_attention"):
            config.use_memory_efficient_attention = False

    try:
        model = AutoModelForSequenceClassification.from_pretrained(
            model_id,
            config=config,
            dtype=dtype,
            **common_kwargs,
        )
    except TypeError:
        model = AutoModelForSequenceClassification.from_pretrained(
            model_id,
            config=config,
            torch_dtype=dtype,
            **common_kwargs,
        )
    model = model.to(device).eval()
    return model, tokenizer


def _run_model(
    spec: dict[str, Any],
    device: str,
    max_length: int,
    golden_prep: list[dict[str, Any]],
    meta_prep: list[dict[str, Any]],
) -> dict[str, Any]:
    print(f"\n>>> Loading {spec['label']} [{spec['model_id']}]...")
    model, tokenizer = _load_model_and_tokenizer(spec, device)

    # Warmup 3 batches
    for item in golden_prep[:3]:
        _score_2bucket(model, tokenizer, device, item["rtext"], item["docs"], max_length)

    lat_ms: list[float] = []
    golden_scores: list[list[float]] = []
    meta_scores: list[list[float]] = []

    for item in golden_prep:
        t0 = time.perf_counter()
        sc = _score_2bucket(model, tokenizer, device, item["rtext"], item["docs"], max_length)
        lat_ms.append((time.perf_counter() - t0) * 1000.0)
        golden_scores.append(sc)

    for item in meta_prep:
        t0 = time.perf_counter()
        sc = _score_2bucket(model, tokenizer, device, item["rtext"], item["docs"], max_length)
        lat_ms.append((time.perf_counter() - t0) * 1000.0)
        meta_scores.append(sc)

    del model
    del tokenizer
    gc.collect()
    if device == "mps":
        torch.mps.empty_cache()

    s_lat = sorted(lat_ms)
    flat_g = np.array([x for row in golden_scores for x in row], dtype=np.float64)
    return {
        "p50": statistics.median(s_lat),
        "p95": s_lat[min(len(s_lat) - 1, int(len(s_lat) * 0.95))],
        "max": s_lat[-1],
        "golden_scores": golden_scores,
        "meta_scores": meta_scores,
        "mean": float(flat_g.mean()),
        "std": float(flat_g.std()),
        "min": float(flat_g.min()),
        "med": float(np.median(flat_g)),
        "max_logit": float(flat_g.max()),
    }


async def main_async(
    golden_path: Path,
    meta_path: Path,
    max_length: int,
    only_models: list[str] | None = None,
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
    print(f"Pre-embedding Golden ({golden_path.name}) + Meta ({meta_path.name}) [release={skill.release_version}]...")
    golden_prep = await _prepare_suite(skill, golden_path)
    meta_prep = await _prepare_suite(skill, meta_path)
    await inference.close()
    print(f"Prepared {len(golden_prep)} Golden + {len(meta_prep)} Meta cases.")

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    candidates = DEFAULT_CANDIDATES
    if only_models:
        wanted = set(only_models)
        candidates = [c for c in DEFAULT_CANDIDATES if c["model_id"] in wanted or c["label"] in wanted]
        if not any(c["model_id"] == "BAAI/bge-reranker-v2-m3" for c in candidates):
            candidates = [DEFAULT_CANDIDATES[0]] + candidates

    base_res: dict[str, Any] | None = None
    summary_rows: list[dict[str, Any]] = []

    for spec in candidates:
        try:
            res = _run_model(spec, device, max_length, golden_prep, meta_prep)
        except Exception as exc:
            print(f"[SKIP] {spec['label']} failed to load/run: {exc}")
            continue

        if base_res is None:
            base_res = res

        g_raw = _evaluate_scores(skill, golden_prep, res["golden_scores"])
        m_raw = _evaluate_scores(skill, meta_prep, res["meta_scores"])

        # Fit affine calibration on Golden distribution to separate semantic quality from logit-scale offset
        if spec["model_id"] == "BAAI/bge-reranker-v2-m3" or res["std"] < 1e-6:
            scale, shift = 1.0, 0.0
            g_cal, m_cal = g_raw, m_raw
        else:
            scale = base_res["std"] / res["std"]
            shift = base_res["mean"] - scale * res["mean"]
            g_cal = _evaluate_scores(skill, golden_prep, res["golden_scores"], scale=scale, shift=shift)
            m_cal = _evaluate_scores(skill, meta_prep, res["meta_scores"], scale=scale, shift=shift)

        summary_rows.append(
            {
                "label": spec["label"],
                "p50": res["p50"],
                "p95": res["p95"],
                "max": res["max"],
                "speedup": base_res["p50"] / max(0.1, res["p50"]),
                "logit_range": f"[{res['min']:.1f}, {res['med']:.1f}, {res['max_logit']:.1f}]",
                "scale": scale,
                "shift": shift,
                "g_raw": g_raw,
                "m_raw": m_raw,
                "g_cal": g_cal,
                "m_cal": m_cal,
            }
        )

    print("\n=== Lightweight Multilingual Reranker A/B (2-Bucket MPS FP16, 74 Cases) ===")
    hdr = (
        f"{'Model':29s} | {'P50ms':>5s} | {'P95ms':>5s} | {'Spd':>5s} | "
        f"{'Gold Raw H1/H3/F':>16s} | {'Meta Raw H1/H3/F':>16s} | "
        f"{'Gold Cal H1/H3/F':>16s} | {'Meta Cal H1/H3/F':>16s}"
    )
    print(hdr)
    print("-" * len(hdr))
    for r in summary_rows:
        def _fmt(m: dict[str, Any]) -> str:
            return f"{m['hit1']:4.1f}/{m['hit3']:5.1f}/{m['forb']:3.1f}"

        print(
            f"{r['label']:29s} | {r['p50']:5.1f} | {r['p95']:5.1f} | {r['speedup']:4.2f}x | "
            f"{_fmt(r['g_raw']):>16s} | {_fmt(r['m_raw']):>16s} | "
            f"{_fmt(r['g_cal']):>16s} | {_fmt(r['m_cal']):>16s}"
        )

    print("\n=== Logit Distribution & Miss Diagnostics ===")
    for r in summary_rows:
        print(
            f"- {r['label']}: logits(min/p50/max)={r['logit_range']} "
            f"(cal: {r['scale']:.2f}*x + {r['shift']:+.2f})"
        )
        if r["g_cal"]["miss_h1"]:
            print(f"    Golden Cal H1 miss ({len(r['g_cal']['miss_h1'])}): {', '.join(r['g_cal']['miss_h1'][:6])}")
        if r["g_cal"]["miss_h3"]:
            print(f"    Golden Cal H3 miss: {', '.join(r['g_cal']['miss_h3'][:6])}")
        if r["m_cal"]["miss_h1"]:
            print(f"    Meta Cal H1 miss ({len(r['m_cal']['miss_h1'])}): {', '.join(r['m_cal']['miss_h1'][:6])}")
        if r["m_cal"]["hit_forb"] or r["g_cal"]["hit_forb"]:
            print(f"    Forbidden hits: gold={r['g_cal']['hit_forb']} meta={r['m_cal']['hit_forb']}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Benchmark lightweight multilingual reranker models")
    parser.add_argument("--golden", default=str(DEFAULT_GOLDEN))
    parser.add_argument("--meta", default=str(DEFAULT_META))
    parser.add_argument("--max-length", type=int, default=256)
    parser.add_argument("--models", nargs="*", default=None, help="Optional subset of model IDs to test")
    args = parser.parse_args()
    asyncio.run(main_async(Path(args.golden), Path(args.meta), args.max_length, only_models=args.models))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

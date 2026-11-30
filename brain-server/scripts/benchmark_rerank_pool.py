"""Same-Model Candidate Pool Size A/B Sweep for BAAI/bge-reranker-v2-m3 (Golden 34 + Meta 40).

Tests candidate_pool_size in [18, 16, 14, 12, 10] under identical Stage-1 embeddings,
2-bucket MPS FP16 inference, and routing_policy.yaml gates.
Only a pool size with ZERO regression on BOTH Golden 34 and Meta 40 qualifies.
"""

from __future__ import annotations

import argparse
import asyncio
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


def _mps_sync() -> None:
    if torch.backends.mps.is_available():
        torch.mps.synchronize()


async def _embed_suite(skill: LensRouterSkill, cases_path: Path) -> list[dict[str, Any]]:
    data = yaml.safe_load(cases_path.read_text(encoding="utf-8")) or {}
    cases = data.get("cases", [])
    rows: list[dict[str, Any]] = []
    for case in cases:
        trimmed = case["input_text"].strip()[: skill._max_input_chars]
        rtext = _strip_style_modifiers(trimmed)
        vague_sig = _vague_signal_score(trimmed)
        q_vec = await skill._embed_query(rtext)
        sim_map: dict[str, float] = {}
        if q_vec is not None and skill._embed_matrix is not None:
            sims = np.sum(skill._embed_matrix * q_vec, axis=1)
            sim_map = {cid: float(sims[idx]) for idx, cid in enumerate(skill._embed_ids)}
        rows.append(
            {
                "case": case,
                "rtext": rtext,
                "vague_sig": vague_sig,
                "q_vec": q_vec,
                "sim_map": sim_map,
            }
        )
    return rows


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


def _eval_pool(
    skill: LensRouterSkill,
    model: Any,
    tokenizer: Any,
    device: str,
    max_length: int,
    pool_size: int,
    suite_rows: list[dict[str, Any]],
) -> tuple[dict[str, Any], list[float], list[int]]:
    skill._candidate_pool_size = pool_size
    bt_cfg = skill._policy.get("l3_breakthrough") or {}

    lat_ms: list[float] = []
    batch_sizes: list[int] = []
    hit1 = hit3 = forb = ortho = 0
    miss_h1: list[str] = []
    miss_h3: list[str] = []
    hit_forb: list[str] = []

    for row in suite_rows:
        case = row["case"]
        rtext = row["rtext"]
        vague_sig = row["vague_sig"]
        candidates = skill._hybrid_recall_candidates(
            input_text=rtext,
            app_name=case["app_name"],
            sim_map=row["sim_map"],
            vague_signal=vague_sig,
        )
        shadow_candidates = skill._shadow_recall_candidates(
            input_text=rtext,
            q_vec=row["q_vec"],
            bt_cfg=bt_cfg,
        )
        docs = (
            [_rerank_doc_text(l, query=rtext) for _, l in candidates]
            + [_rerank_doc_text(l, query=rtext) for _, l in shadow_candidates]
        )
        batch_sizes.append(len(docs))
        t0 = time.perf_counter()
        scores = _score_2bucket(model, tokenizer, device, rtext, docs, max_length)
        lat_ms.append((time.perf_counter() - t0) * 1000.0)

        n_l4 = len(candidates)
        l4_scores = scores[:n_l4]
        sh_scores = scores[n_l4:]
        cards, l4_raw_ce, low_conf = skill._select_from_reranker(
            candidates=candidates,
            rerank_scores=l4_scores,
            app_name=case["app_name"],
            vague_signal=vague_sig,
        )
        if shadow_candidates and sh_scores:
            cards = skill._apply_l3_breakthrough(
                l4_cards=cards,
                l4_raw_ce_by_id=l4_raw_ce,
                shadow_candidates=shadow_candidates,
                shadow_scores=sh_scores,
                bt_cfg=bt_cfg,
                app_name=case["app_name"],
                vague_signal=vague_sig,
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

    n = max(1, len(suite_rows))
    return (
        {
            "hit1": hit1 / n * 100.0,
            "hit3": hit3 / n * 100.0,
            "forb": forb / n * 100.0,
            "ortho": ortho / n * 100.0,
            "miss_h1": miss_h1,
            "miss_h3": miss_h3,
            "hit_forb": hit_forb,
        },
        lat_ms,
        batch_sizes,
    )


async def main_async(
    golden_path: Path,
    meta_path: Path,
    pools: list[int],
    max_length: int,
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
    print(f"Pre-embedding Golden + Meta [release={skill.release_version}]...")
    golden_rows = await _embed_suite(skill, golden_path)
    meta_rows = await _embed_suite(skill, meta_path)
    await inference.close()

    # Measure new recall speed after Accelerate matmul -> np.sum fix
    t_r0 = time.perf_counter()
    for row in golden_rows:
        _ = skill._hybrid_recall_candidates(
            input_text=row["rtext"],
            app_name=row["case"]["app_name"],
            sim_map=row["sim_map"],
            vague_signal=row["vague_sig"],
        )
        _ = skill._shadow_recall_candidates(
            input_text=row["rtext"],
            q_vec=row["q_vec"],
            bt_cfg=skill._policy.get("l3_breakthrough") or {},
        )
    recall_avg_ms = (time.perf_counter() - t_r0) * 1000.0 / max(1, len(golden_rows))
    print(f"Stage-1 Recall avg latency (34 Golden cases): {recall_avg_ms:.2f}ms")

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    model_name = settings.reranker_model
    tokenizer = AutoTokenizer.from_pretrained(model_name, local_files_only=True)
    model = AutoModelForSequenceClassification.from_pretrained(
        model_name,
        dtype=torch.float16 if device == "mps" else torch.float32,
        local_files_only=True,
    ).to(device).eval()

    # Warmup 3 batches
    for row in golden_rows[:3]:
        cands = skill._hybrid_recall_candidates(
            input_text=row["rtext"],
            app_name=row["case"]["app_name"],
            sim_map=row["sim_map"],
            vague_signal=row["vague_sig"],
        )
        docs = [_rerank_doc_text(l, query=row["rtext"]) for _, l in cands]
        _score_2bucket(model, tokenizer, device, row["rtext"], docs, max_length)

    results: list[dict[str, Any]] = []
    base_p50: float | None = None
    for pool in pools:
        g_m, g_lat, g_bs = _eval_pool(skill, model, tokenizer, device, max_length, pool, golden_rows)
        m_m, m_lat, m_bs = _eval_pool(skill, model, tokenizer, device, max_length, pool, meta_rows)
        all_lat = sorted(g_lat + m_lat)
        p50 = statistics.median(all_lat)
        p95 = all_lat[min(len(all_lat) - 1, int(len(all_lat) * 0.95))]
        if base_p50 is None:
            base_p50 = p50
        results.append(
            {
                "pool": pool,
                "avg_batch": sum(g_bs + m_bs) / max(1, len(g_bs + m_bs)),
                "p50": p50,
                "p95": p95,
                "max": all_lat[-1],
                "speedup": base_p50 / max(0.1, p50),
                "g": g_m,
                "m": m_m,
            }
        )

    print("\n=== Same-Model Candidate Pool Sweep (bge-reranker-v2-m3, 2-Bucket MPS FP16, 74 Cases) ===")
    hdr = (
        f"{'Pool':>6s} | {'AvgB':>5s} | {'P50ms':>6s} | {'P95ms':>6s} | {'Spd':>5s} | "
        f"{'Gold H1/H3/F/O':>21s} | {'Meta H1/H3/F/O':>21s}"
    )
    print(hdr)
    print("-" * len(hdr))
    for r in results:
        def _fmt(m: dict[str, Any]) -> str:
            return f"{m['hit1']:4.1f}/{m['hit3']:5.1f}/{m['forb']:3.1f}/{m['ortho']:5.1f}"

        print(
            f"{r['pool']:6d} | {r['avg_batch']:5.1f} | {r['p50']:6.1f} | {r['p95']:6.1f} | {r['speedup']:4.2f}x | "
            f"{_fmt(r['g']):>21s} | {_fmt(r['m']):>21s}"
        )

    print("\n=== Miss Diagnostics ===")
    for r in results:
        print(f"- pool={r['pool']}:")
        print(f"    Gold H1 miss ({len(r['g']['miss_h1'])}): {', '.join(r['g']['miss_h1'][:6])}")
        if r["g"]["miss_h3"]:
            print(f"    Gold H3 miss: {', '.join(r['g']['miss_h3'][:6])}")
        print(f"    Meta H1 miss ({len(r['m']['miss_h1'])}): {', '.join(r['m']['miss_h1'][:6])}")
        if r["m"]["miss_h3"]:
            print(f"    Meta H3 miss: {', '.join(r['m']['miss_h3'][:6])}")
        if r["g"]["hit_forb"] or r["m"]["hit_forb"]:
            print(f"    Forbidden: gold={r['g']['hit_forb']} meta={r['m']['hit_forb']}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Same-model candidate pool size A/B sweep")
    parser.add_argument("--golden", default=str(DEFAULT_GOLDEN))
    parser.add_argument("--meta", default=str(DEFAULT_META))
    parser.add_argument("--pools", type=int, nargs="+", default=[18, 16, 14, 12, 10])
    parser.add_argument("--max-length", type=int, default=256)
    args = parser.parse_args()
    asyncio.run(main_async(Path(args.golden), Path(args.meta), args.pools, args.max_length))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

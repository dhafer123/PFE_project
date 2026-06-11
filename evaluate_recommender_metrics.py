"""Offline evaluation for recommender components and baselines."""

import argparse
import json
from typing import Dict, Iterable, List, Set

import numpy as np
import pandas as pd

from recommender_api import RecommenderSystem


def _average_precision_at_k(ranked: List[int], relevant: Set[int], k: int) -> float:
    if not relevant or k <= 0:
        return 0.0
    hits = 0
    score = 0.0
    for idx, cid in enumerate(ranked[:k], start=1):
        if cid in relevant:
            hits += 1
            score += hits / idx
    denom = min(len(relevant), k)
    return score / denom if denom else 0.0


def _ndcg_at_k(ranked: List[int], relevant: Set[int], k: int) -> float:
    if not relevant or k <= 0:
        return 0.0
    dcg = 0.0
    for idx, cid in enumerate(ranked[:k], start=1):
        if cid in relevant:
            dcg += 1.0 / np.log2(idx + 1)
    ideal_hits = min(len(relevant), k)
    idcg = sum(1.0 / np.log2(i + 1) for i in range(1, ideal_hits + 1))
    return dcg / idcg if idcg else 0.0


def _precision_recall_hit(ranked: List[int], relevant: Set[int], k: int) -> Dict[str, float]:
    if k <= 0:
        return {"precision": 0.0, "recall": 0.0, "hit_rate": 0.0}
    if not relevant:
        return {"precision": 0.0, "recall": 0.0, "hit_rate": 0.0}
    recs_k = ranked[:k]
    hits = sum(1 for cid in recs_k if cid in relevant)
    return {
        "precision": hits / k,
        "recall": hits / len(relevant),
        "hit_rate": 1.0 if hits > 0 else 0.0,
    }


def _min_max_norm(series: pd.Series) -> pd.Series:
    if series.empty:
        return series
    lo, hi = series.min(), series.max()
    if hi > lo:
        return (series - lo) / (hi - lo)
    return pd.Series(np.zeros(len(series)), index=series.index)


# Item-to-item evaluation: seed item should retrieve other positives for the same user.
def _evaluate_item_to_item(
    recommender: RecommenderSystem,
    get_scores_fn,
    positives_by_user: Dict[int, List[int]],
    k_list: Iterable[int],
) -> Dict:
    k_list = sorted(set(int(k) for k in k_list))
    if not k_list:
        raise ValueError("k_list must contain at least one positive integer")

    content_ids = set(recommender.content_data["content_id"].astype(int).tolist())
    max_k = max(k_list)

    agg = {
        k: {"precision": 0.0, "recall": 0.0, "hit_rate": 0.0, "map": 0.0, "ndcg": 0.0}
        for k in k_list
    }
    coverage = {k: set() for k in k_list}

    n_seeds = 0
    total_relevant = 0
    users_eval = set()

    for user_id, items in positives_by_user.items():
        user_items = [cid for cid in items if cid in content_ids]
        if len(user_items) < 2:
            continue

        user_has_seed = False
        for seed in user_items:
            relevant = set(user_items)
            relevant.discard(seed)
            if not relevant:
                continue

            rec_df = get_scores_fn(seed, top_n=max_k)
            if rec_df is None or rec_df.empty:
                continue

            ranked = [int(cid) for cid in rec_df["content_id"].tolist() if int(cid) != seed]
            if not ranked:
                continue

            n_seeds += 1
            total_relevant += len(relevant)
            user_has_seed = True

            for k in k_list:
                coverage[k].update(ranked[:k])
                prh = _precision_recall_hit(ranked, relevant, k)
                agg[k]["precision"] += prh["precision"]
                agg[k]["recall"] += prh["recall"]
                agg[k]["hit_rate"] += prh["hit_rate"]
                agg[k]["map"] += _average_precision_at_k(ranked, relevant, k)
                agg[k]["ndcg"] += _ndcg_at_k(ranked, relevant, k)

        if user_has_seed:
            users_eval.add(user_id)

    if n_seeds == 0:
        return {
            "n_users_evaluated": 0,
            "n_seed_interactions": 0,
            "avg_relevant_per_seed": 0.0,
            "coverage": {str(k): 0.0 for k in k_list},
            "metrics": {str(k): {m: 0.0 for m in agg[k]} for k in k_list},
        }

    metrics = {}
    for k in k_list:
        metrics[str(k)] = {
            "precision": agg[k]["precision"] / n_seeds,
            "recall": agg[k]["recall"] / n_seeds,
            "hit_rate": agg[k]["hit_rate"] / n_seeds,
            "map": agg[k]["map"] / n_seeds,
            "ndcg": agg[k]["ndcg"] / n_seeds,
        }

    coverage_out = {
        str(k): (len(coverage[k]) / len(content_ids) if content_ids else 0.0) for k in k_list
    }

    return {
        "n_users_evaluated": len(users_eval),
        "n_seed_interactions": n_seeds,
        "avg_relevant_per_seed": total_relevant / n_seeds,
        "coverage": coverage_out,
        "metrics": metrics,
    }


def _get_positive_interactions(interactions: pd.DataFrame) -> Dict[int, List[int]]:
    required = {"user_id", "content_id", "liked", "completed"}
    missing = required.difference(set(interactions.columns))
    if missing:
        raise ValueError(f"Missing required columns in interactions: {sorted(missing)}")

    pos = interactions[(interactions["liked"] == 1) & (interactions["completed"] == 1)].copy()
    if pos.empty:
        return {}

    pos["user_id"] = pd.to_numeric(pos["user_id"], errors="coerce")
    pos["content_id"] = pd.to_numeric(pos["content_id"], errors="coerce")
    pos = pos.dropna(subset=["user_id", "content_id"]).astype({"user_id": int, "content_id": int})
    grouped = pos.groupby("user_id")["content_id"].apply(lambda x: sorted(set(x)))
    return grouped.to_dict()


def _build_popularity_ranking(interactions: pd.DataFrame, content_ids: List[int]) -> List[int]:
    pos = interactions[(interactions["liked"] == 1) & (interactions["completed"] == 1)]
    counts = pos.groupby("content_id").size()
    return sorted(content_ids, key=lambda cid: (-int(counts.get(cid, 0)), cid))


def _make_static_ranking_getter(ranked_list: List[int]):
    def _get_scores(seed: int, top_n: int = 100) -> pd.DataFrame:
        ranked = [cid for cid in ranked_list if cid != seed]
        if top_n:
            ranked = ranked[:top_n]
        return pd.DataFrame({"content_id": ranked})

    return _get_scores


def _get_hybrid_scores(
    recommender: RecommenderSystem,
    content_id: int,
    top_n: int,
    sim_weight: float,
    cf_weight: float,
) -> pd.DataFrame:
    candidate_top = max(top_n * 3, 100)
    sim_df = recommender._get_tfidf_scores(content_id, top_n=candidate_top)
    als_df = recommender._get_als_scores(content_id, top_n=candidate_top)

    merged = sim_df.merge(als_df, on="content_id", how="outer")
    merged["similarity_score"] = merged["similarity_score"].fillna(0.0)
    merged["collab_score"] = merged["collab_score"].fillna(0.0)
    merged["sim_norm"] = _min_max_norm(merged["similarity_score"])
    merged["cf_norm"] = _min_max_norm(merged["collab_score"])

    total = sim_weight + cf_weight
    if total <= 0:
        raise ValueError("Hybrid weights must sum to a positive value")

    merged["hybrid_score"] = (
        (sim_weight / total) * merged["sim_norm"]
        + (cf_weight / total) * merged["cf_norm"]
    )
    merged = merged.sort_values("hybrid_score", ascending=False)
    if top_n:
        merged = merged.head(top_n)
    return merged[["content_id", "hybrid_score"]]


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Evaluate recommender components, baselines, and a TF-IDF + ALS hybrid"
    )
    parser.add_argument("--k", nargs="+", type=int, default=[5, 10, 20], help="Top-K values")
    parser.add_argument(
        "--hybrid-sim-weight",
        type=float,
        default=0.6,
        help="Weight for TF-IDF similarity in hybrid",
    )
    parser.add_argument(
        "--hybrid-cf-weight",
        type=float,
        default=0.4,
        help="Weight for ALS similarity in hybrid",
    )
    parser.add_argument("--seed", type=int, default=42, help="Seed for random baseline")
    parser.add_argument(
        "--skip-gbm",
        action="store_true",
        help="Skip GBM training during model load",
    )
    args = parser.parse_args()

    recommender = RecommenderSystem()
    if args.skip_gbm:
        def _skip_engagement():
            recommender.engagement_model = None
            recommender.engagement_test_auc = None
            recommender.engagement_test_metrics = {}
            recommender.engagement_eval_artifacts = {}

        recommender._build_engagement_model_v6 = _skip_engagement
    recommender.load_models()

    positives_by_user = _get_positive_interactions(recommender.interactions_data)
    content_ids = sorted(recommender.content_data["content_id"].astype(int).tolist())
    popularity_list = _build_popularity_ranking(recommender.interactions_data, content_ids)
    rng = np.random.default_rng(args.seed)
    random_list = rng.permutation(content_ids).tolist()

    results = {
        "positive_definition": "liked == 1 AND completed == 1",
        "evaluation_mode": "item_to_item",
        "k_list": sorted(set(int(k) for k in args.k)),
        "hybrid_weights": {
            "tfidf": float(args.hybrid_sim_weight),
            "als": float(args.hybrid_cf_weight),
        },
        "tfidf": _evaluate_item_to_item(
            recommender,
            recommender._get_tfidf_scores,
            positives_by_user,
            args.k,
        ),
        "temporal_als": _evaluate_item_to_item(
            recommender,
            recommender._get_als_scores,
            positives_by_user,
            args.k,
        ),
        "hybrid_tfidf_als": _evaluate_item_to_item(
            recommender,
            lambda seed, top_n=100: _get_hybrid_scores(
                recommender,
                seed,
                top_n,
                args.hybrid_sim_weight,
                args.hybrid_cf_weight,
            ),
            positives_by_user,
            args.k,
        ),
        "baseline_popular": _evaluate_item_to_item(
            recommender,
            _make_static_ranking_getter(popularity_list),
            positives_by_user,
            args.k,
        ),
        "baseline_random": _evaluate_item_to_item(
            recommender,
            _make_static_ranking_getter(random_list),
            positives_by_user,
            args.k,
        ),
    }

    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()

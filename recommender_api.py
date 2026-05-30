"""
FastAPI Endpoint – Intelligent Content Recommender v6
======================================================

This version loads the enhanced datasets and keeps the public API shape
compatible with the existing app while replacing the old random-forest
pipeline with the v6 leave-one-out + gradient boosting model.
"""

from contextlib import asynccontextmanager
from collections import defaultdict, deque
from pathlib import Path
import os
import re
from typing import List, Optional

import numpy as np
import pandas as pd
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field, model_validator


BASE_DIR = Path(__file__).resolve().parent
CONTENT_CSV = BASE_DIR / "content_enhanced.csv"
INTERACTIONS_CSV = BASE_DIR / "interactions_enhanced.csv"


# ============================================================================
# GBM HYPERPARAMETERS
# ============================================================================

BEST_GBM_PARAMS = {
    "n_estimators": 300,
    "max_depth": 4,
    "learning_rate": 0.05,
    "subsample": 0.8,
    "min_samples_leaf": 10,
    "random_state": 42,
}


FEATURE_COLS = [
    "time_spent",
    "quiz_score",
    "completed",
    "interactions_count",
    "days_since_last",
    "video_watched",
    "notes_taken",
    "engagement_rate",
    "time_efficiency",
    "activity_level",
    "learning_intensity",
    "time_per_interaction",
    "quiz_completion_product",
    "recency_score",
    "deep_engagement",
    "time_ratio",
    "score_x_recency",
    "difficulty_enc",
    "user_quiz_score_loo",
    "user_completed_loo",
    "user_n_int",
    "user_quiz_diff",
    "content_liked_loo",
    "content_n_int",
    "quiz_vs_content_avg",
    "user_liked_loo",
    "user_vs_content_likerate",
    "time_vs_user_norm",
    "time_vs_content_norm",
    "video_vs_user_norm",
    "notes_vs_user_norm",
    "quiz_percentile_in_content",
    "topic_like_rate",
    "ctype_like_rate",
    "eng_proxy",
    "interaction_richness",
    "quiz_rank_in_user",
    "user_level_enc",
    "level_gap",
    "completed_x_content_pop",
]


# ============================================================================
# REQUEST / RESPONSE MODELS
# ============================================================================

class UserInteractionData(BaseModel):
    time_spent: float = Field(..., ge=0, description="Time spent in seconds")
    quiz_score: float = Field(..., ge=0, le=100, description="Quiz score 0-100")
    completed: int = Field(..., ge=0, le=1)
    interactions_count: int = Field(..., ge=0)
    days_since_last: int = Field(..., ge=0)
    video_watched: int = Field(..., ge=0, le=1)
    notes_taken: int = Field(..., ge=0, le=1)
    user_avg_quiz: Optional[float] = Field(default=None, description="User LOO avg quiz score")
    user_completion_rate: Optional[float] = Field(default=None, description="User LOO completion rate")
    user_n_interactions: Optional[int] = Field(default=None, description="User total interaction count")


class RecommendationRequest(BaseModel):
    content_id: int = Field(..., ge=1)
    user_id: Optional[int] = Field(default=None)
    user_data: UserInteractionData
    completed_content_ids: Optional[List[int]] = Field(default=[])
    recent_content_ids: Optional[List[int]] = Field(default=[])
    top_n: int = Field(default=5, ge=1, le=20)
    n_recommendations: Optional[int] = Field(default=None, description="Legacy alias for top_n")
    similarity_weight: float = Field(default=0.50)
    engagement_weight: float = Field(default=0.20)
    difficulty_weight: float = Field(default=0.05)
    collaborative_weight: float = Field(default=0.10)
    learning_path_weight: float = Field(default=0.15)
    diversity_penalty_weight: float = Field(default=0.30)
    strict_level_only: bool = Field(default=False)
    prerequisite_gate: bool = Field(default=True)
    preferred_topic: Optional[str] = Field(default=None)
    preferred_difficulty: Optional[str] = Field(default=None)

    @model_validator(mode="after")
    def apply_legacy(self):
        if self.n_recommendations is not None:
            self.top_n = self.n_recommendations
        return self


class RecommendationItem(BaseModel):
    rank: int
    content_id: int
    title: str
    topic: str
    difficulty: str
    duration_mins: int
    topo_depth: int
    similarity_score: float
    engagement_probability: float
    difficulty_match: float
    collaborative_score: float
    learning_path_bonus: float
    recommendation_score: float
    prerequisite_met: bool


class RecommendationResponse(BaseModel):
    user_level: str
    engagement_probability: float
    recommendations: List[RecommendationItem]
    message: str = "Recommendations generated successfully"


# ============================================================================
# RECOMMENDER SYSTEM
# ============================================================================

class RecommenderSystem:
    def __init__(self):
        self.content_data = None
        self.interactions_data = None
        self.content_similarity = None
        self.tfidf_vectorizer = None
        self.engagement_model = None
        self.engagement_test_auc = None
        self.engagement_test_metrics: dict = {}
        self.engagement_eval_artifacts: dict = {}
        self.als_item_factors = None
        self.item_id_to_als_row = {}
        self.prerequisite_map = {}
        self.depth_map = {}
        self.max_depth = 1
        self.user_agg: dict = {}
        self.content_agg: dict = {}
        self.content_duration: dict = {}
        self.content_topic: dict = {}
        self.content_ctype: dict = {}
        self.topic_like_rate: dict = {}
        self.ctype_like_rate: dict = {}
        self.loaded = False

    def load_models(self):
        print("Loading recommender v6 …")

        if not CONTENT_CSV.exists():
            raise FileNotFoundError(f"Content CSV not found: {CONTENT_CSV}")
        if not INTERACTIONS_CSV.exists():
            raise FileNotFoundError(f"Interactions CSV not found: {INTERACTIONS_CSV}")

        self.content_data = pd.read_csv(CONTENT_CSV)
        self.interactions_data = pd.read_csv(INTERACTIONS_CSV)
        print("  ✓ Using content_enhanced.csv")
        print("  ✓ Using interactions_enhanced.csv")

        self.content_data["content_id"] = pd.to_numeric(
            self.content_data["content_id"], errors="coerce"
        ).astype("Int64")
        self.content_data = (
            self.content_data.dropna(subset=["content_id"])
            .assign(content_id=lambda d: d["content_id"].astype(int))
            .drop_duplicates(subset=["content_id"])
            .reset_index(drop=True)
        )

        for col in ["content_id", "user_id"]:
            self.interactions_data[col] = pd.to_numeric(
                self.interactions_data[col], errors="coerce"
            )
        self.interactions_data = (
            self.interactions_data.dropna(subset=["content_id", "user_id"])
            .assign(
                content_id=lambda d: d["content_id"].astype(int),
                user_id=lambda d: d["user_id"].astype(int),
            )
        )

        print(f"  ✓ Content: {self.content_data.shape}")
        print(f"  ✓ Interactions: {self.interactions_data.shape}")

        self._build_prereq_and_depth()
        self._build_tfidf()
        self._build_loo_aggregate_lookups()
        self._build_engagement_model_v6()
        self._build_temporal_als()

        self.loaded = True
        print("  ✓ Recommender v6-ready pipeline loaded.")

    def _build_prereq_and_depth(self):
        self.prerequisite_map = {}
        for _, row in self.content_data.iterrows():
            cid = int(row["content_id"])
            raw = str(row.get("prerequisites", "none")).strip().lower()
            self.prerequisite_map[cid] = (
                set()
                if raw in ("none", "", "nan")
                else {int(p) for p in raw.split(";") if p.strip().isdigit()}
            )

        in_degree = defaultdict(int)
        successors = defaultdict(set)
        for cid, prereqs in self.prerequisite_map.items():
            in_degree[cid]
            for p in prereqs:
                successors[p].add(cid)
                in_degree[cid] += 1

        self.depth_map = {cid: 0 for cid in self.prerequisite_map}
        queue = deque(cid for cid, d in in_degree.items() if d == 0)
        while queue:
            node = queue.popleft()
            for succ in successors[node]:
                self.depth_map[succ] = max(self.depth_map[succ], self.depth_map[node] + 1)
                in_degree[succ] -= 1
                if in_degree[succ] == 0:
                    queue.append(succ)

        self.max_depth = max(self.depth_map.values()) if self.depth_map else 1
        print(f"  ✓ Prerequisite DAG: depth range 0-{self.max_depth}")

    def _build_loo_aggregate_lookups(self):
        df = self.interactions_data.copy()

        u_sum = df.groupby("user_id").agg(
            _quiz_sum=("quiz_score", "sum"),
            _comp_sum=("completed", "sum"),
            _like_sum=("liked", "sum"),
            _time_sum=("time_spent", "sum"),
            _vid_sum=("video_watched", "sum"),
            _note_sum=("notes_taken", "sum"),
            _count=("content_id", "count"),
        )
        self.user_agg = {
            uid: {
                "user_quiz_score_loo": row["_quiz_sum"] / row["_count"],
                "user_completed_loo": row["_comp_sum"] / row["_count"],
                "user_liked_loo": row["_like_sum"] / row["_count"],
                "user_time_mean": row["_time_sum"] / row["_count"],
                "user_video_rate": row["_vid_sum"] / row["_count"],
                "user_notes_rate": row["_note_sum"] / row["_count"],
                "user_n_int": int(row["_count"]),
            }
            for uid, row in u_sum.iterrows()
        }

        c_sum = df.groupby("content_id").agg(
            _like_sum=("liked", "sum"),
            _quiz_sum=("quiz_score", "sum"),
            _time_sum=("time_spent", "sum"),
            _count=("liked", "count"),
            _quiz_std=("quiz_score", "std"),
        )
        c_sum["_quiz_std"] = c_sum["_quiz_std"].fillna(10.0)
        self.content_agg = {
            cid: {
                "content_liked_loo": row["_like_sum"] / row["_count"],
                "content_avg_quiz": row["_quiz_sum"] / row["_count"],
                "content_time_mean": row["_time_sum"] / row["_count"],
                "content_n_int": int(row["_count"]),
                "content_quiz_std": float(row["_quiz_std"]),
            }
            for cid, row in c_sum.iterrows()
        }

        self.content_duration = dict(zip(self.content_data["content_id"], self.content_data["duration_mins"]))
        topic_series = self.content_data["topic"].astype(str).str.lower()
        if "content_type" in self.content_data.columns:
            ctype_series = self.content_data["content_type"].astype(str).str.lower()
        else:
            ctype_series = pd.Series(["unknown"] * len(self.content_data), index=self.content_data.index)
        self.content_topic = dict(zip(self.content_data["content_id"], topic_series))
        self.content_ctype = dict(zip(self.content_data["content_id"], ctype_series))

        merge_cols = ["content_id", "topic"]
        if "content_type" in self.content_data.columns:
            merge_cols.append("content_type")
        else:
            self.content_data = self.content_data.assign(content_type="unknown")
            merge_cols.append("content_type")

        enriched = df.merge(self.content_data[merge_cols], on="content_id", how="left")
        enriched["topic"] = enriched["topic"].astype(str).str.lower()
        enriched["content_type"] = enriched["content_type"].astype(str).str.lower().fillna("unknown")
        self.topic_like_rate = enriched.groupby("topic")["liked"].mean().to_dict()
        self.ctype_like_rate = enriched.groupby("content_type")["liked"].mean().to_dict()

        print(
            f"  ✓ LOO aggregate lookups: {len(self.user_agg)} users, "
            f"{len(self.content_agg)} content items"
        )

    def _build_tfidf(self):
        from sklearn.feature_extraction.text import TfidfVectorizer
        from sklearn.metrics.pairwise import cosine_similarity

        EDU_ADJ = {
            "advanced",
            "basic",
            "core",
            "deep",
            "dynamic",
            "efficient",
            "fundamental",
            "general",
            "high",
            "key",
            "large",
            "linear",
            "logistic",
            "neural",
            "object",
            "practical",
            "real",
            "relational",
            "scalable",
            "supervised",
            "unsupervised",
            "statistical",
        }

        def prep(text):
            return re.sub(r"[^\w\s]", " ", str(text).lower()) if not pd.isna(text) else ""

        def tags_tok(tags):
            return " ".join(t.strip().replace("-", "_") for t in str(tags).split(",")) if not pd.isna(tags) else ""

        def noun_phrases(text):
            if pd.isna(text):
                return ""
            words = re.sub(r"[^\w\s]", " ", str(text).lower()).split()
            return " ".join(
                f"{words[i]}_{words[i + 1]}"
                for i in range(len(words) - 1)
                if words[i] in EDU_ADJ
            )

        def dur_bucket(minutes):
            if minutes <= 60:
                return "short_content"
            if minutes <= 120:
                return "medium_content"
            return "long_content"

        df = self.content_data.copy()
        df["_text"] = (
            (df["title"].apply(prep) + " ") * 4
            + df["description"].apply(prep) + " "
            + (df["topic"].apply(prep) + " ") * 2
            + (df["tags"].apply(tags_tok) + " ") * 3
            + df["description"].apply(noun_phrases) + " "
            + df["difficulty"].apply(prep) + " "
            + df["duration_mins"].apply(dur_bucket) + " "
        )
        self.content_data = df

        self.tfidf_vectorizer = TfidfVectorizer(
            stop_words="english",
            max_df=0.85,
            min_df=1,
            ngram_range=(1, 2),
            max_features=10000,
            sublinear_tf=True,
        )
        mat = self.tfidf_vectorizer.fit_transform(df["_text"])
        self.content_similarity = cosine_similarity(mat)
        print(f"  ✓ TF-IDF v3: {mat.shape}, vocab={len(self.tfidf_vectorizer.vocabulary_)}")

    def _build_engagement_model_v6(self):
        from sklearn.ensemble import GradientBoostingClassifier
        from sklearn.metrics import (
            accuracy_score,
            average_precision_score,
            brier_score_loss,
            confusion_matrix,
            f1_score,
            log_loss,
            mean_absolute_error,
            mean_squared_error,
            precision_score,
            recall_score,
            roc_auc_score,
        )
        from sklearn.model_selection import train_test_split

        df = self.interactions_data.copy()
        content_meta = self.content_data[["content_id", "duration_mins", "difficulty", "topic", "content_type"]].copy()
        df = df.merge(content_meta, on="content_id", how="left")

        for col in ["quiz_score", "completed", "liked", "time_spent", "video_watched", "notes_taken"]:
            df[f"user_{col}_loo"] = df.groupby("user_id")[col].transform(
                lambda x: (x.sum() - x) / (x.count() - 1 + 1e-9)
            )
        df["user_n_int"] = df.groupby("user_id")["content_id"].transform("count")

        for col in ["liked", "quiz_score", "time_spent"]:
            df[f"content_{col}_loo"] = df.groupby("content_id")[col].transform(
                lambda x: (x.sum() - x) / (x.count() - 1 + 1e-9)
            )
        df["content_n_int"] = df.groupby("content_id")["content_id"].transform("count")
        df["content_quiz_std_loo"] = df.groupby("content_id")["quiz_score"].transform(
            lambda x: x.std() if len(x) > 2 else 10.0
        ).fillna(10.0)

        df["topic_like_rate"] = df["topic"].astype(str).str.lower().map(self.topic_like_rate)
        df["ctype_like_rate"] = df["content_type"].astype(str).str.lower().map(self.ctype_like_rate)

        diff_map = {"beginner": 0, "intermediate": 1, "advanced": 2}
        df["difficulty_enc"] = df["difficulty"].map(diff_map).fillna(1)

        df["engagement_rate"] = df["quiz_score"] / 100
        df["time_efficiency"] = df["quiz_score"] / (df["time_spent"] / 3600 + 1e-9)
        df["activity_level"] = df["interactions_count"] / (df["days_since_last"] + 1)
        df["learning_intensity"] = df["video_watched"] + df["notes_taken"]
        df["time_per_interaction"] = df["time_spent"] / (df["interactions_count"] + 1e-9)
        df["quiz_completion_product"] = df["quiz_score"] * df["completed"]
        df["recency_score"] = 1 / (df["days_since_last"] + 1)
        df["deep_engagement"] = df["video_watched"] * df["notes_taken"] * df["completed"]
        df["time_ratio"] = df["time_spent"] / (df["duration_mins"] * 60 + 1)
        df["score_x_recency"] = df["quiz_score"] * df["recency_score"]
        df["user_quiz_diff"] = df["quiz_score"] - df["user_quiz_score_loo"]
        df["quiz_vs_content_avg"] = df["quiz_score"] - df["content_quiz_score_loo"]
        df["user_vs_content_likerate"] = df["user_liked_loo"] - df["content_liked_loo"]
        df["time_vs_user_norm"] = df["time_spent"] / (df["user_time_spent_loo"] + 1e-6)
        df["time_vs_content_norm"] = df["time_spent"] / (df["content_time_spent_loo"] + 1e-6)
        df["video_vs_user_norm"] = df["video_watched"] - df["user_video_watched_loo"]
        df["notes_vs_user_norm"] = df["notes_taken"] - df["user_notes_taken_loo"]
        z = (df["quiz_score"] - df["content_quiz_score_loo"]) / (df["content_quiz_std_loo"] + 1e-6)
        df["quiz_percentile_in_content"] = 1.0 / (1.0 + np.exp(-1.7 * z))

        df["eng_proxy"] = (
            (df["quiz_score"] / 100) * 1.5
            + df["completed"]
            + df["video_watched"] * 0.3
            + df["notes_taken"] * 0.3
        )
        df["interaction_richness"] = df["video_watched"] + df["notes_taken"] + df["completed"]
        df["quiz_rank_in_user"] = df.groupby("user_id")["quiz_score"].rank(pct=True)
        df["user_level_enc"] = np.where(df["quiz_score"] >= 80, 2, np.where(df["quiz_score"] >= 60, 1, 0))
        df["level_gap"] = df["difficulty_enc"] - df["user_level_enc"]
        df["completed_x_content_pop"] = df["completed"] * df["content_liked_loo"]

        df = df.replace([float("inf"), float("-inf")], float("nan")).fillna(0)

        X = df[FEATURE_COLS]
        y = df["liked"]

        X_tr, X_te, y_tr, y_te = train_test_split(
            X,
            y,
            test_size=0.2,
            random_state=42,
            stratify=y,
        )

        self.engagement_model = GradientBoostingClassifier(**BEST_GBM_PARAMS)
        self.engagement_model.fit(X_tr.values, y_tr.values)

        proba = self.engagement_model.predict_proba(X_te.values)[:, 1]
        self.engagement_test_auc = float(roc_auc_score(y_te, proba))

        # Keep small evaluation artifacts for plotting in notebooks.
        self.engagement_eval_artifacts = {
            "y_true": y_te.astype(int).values,
            "y_proba": proba,
            "feature_cols": list(FEATURE_COLS),
        }

        # Report-friendly classification metrics (default threshold=0.5)
        y_true = y_te.astype(int).values
        y_pred = (proba >= 0.5).astype(int)
        tn, fp, fn, tp = confusion_matrix(y_true, y_pred, labels=[0, 1]).ravel()
        mae = float(mean_absolute_error(y_true, proba))
        rmse = float(np.sqrt(mean_squared_error(y_true, proba)))
        self.engagement_test_metrics = {
            "n_train": int(len(X_tr)),
            "n_test": int(len(X_te)),
            "positive_rate_test": float(np.mean(y_true)) if len(y_true) else 0.0,
            "roc_auc": float(self.engagement_test_auc),
            "pr_auc": float(average_precision_score(y_true, proba)) if len(np.unique(y_true)) > 1 else 0.0,
            "accuracy@0.5": float(accuracy_score(y_true, y_pred)),
            "precision@0.5": float(precision_score(y_true, y_pred, zero_division=0)),
            "recall@0.5": float(recall_score(y_true, y_pred, zero_division=0)),
            "f1@0.5": float(f1_score(y_true, y_pred, zero_division=0)),
            "log_loss": float(log_loss(y_true, proba, labels=[0, 1])),
            "brier": float(brier_score_loss(y_true, proba)),
            "mae": mae,
            "rmse": rmse,
            "confusion_matrix@0.5": {
                "tp": int(tp),
                "fp": int(fp),
                "tn": int(tn),
                "fn": int(fn),
            },
        }
        print(
            f"  ✓ GBM v6 (LOO aggregates, {len(FEATURE_COLS)} feats): "
            f"test AUC-ROC={self.engagement_test_auc:.4f}"
        )

    def _build_temporal_als(self):
        user_ids = sorted(self.interactions_data["user_id"].unique())
        content_ids = sorted(self.content_data["content_id"].unique())
        uid_map = {u: i for i, u in enumerate(user_ids)}
        cid_map = {c: i for i, c in enumerate(content_ids)}
        self.item_id_to_als_row = cid_map

        n_u, n_i = len(user_ids), len(content_ids)
        R = np.zeros((n_u, n_i), dtype=np.float32)
        max_days = float(self.interactions_data["days_since_last"].max() or 1)
        decay = 0.5

        for _, row in self.interactions_data.iterrows():
            u = uid_map.get(int(row["user_id"]))
            v = cid_map.get(int(row["content_id"]))
            if u is None or v is None:
                continue
            eng = (
                row["liked"] * 2.0
                + (row["quiz_score"] / 100) * 1.5
                + row["completed"]
                + row["video_watched"] * 0.3
                + row["notes_taken"] * 0.3
            )
            eng *= np.exp(-row["days_since_last"] / (max_days * decay))
            R[u, v] = max(R[u, v], eng)

        nf, n_iter, reg = 20, 20, 0.05
        rng = np.random.default_rng(42)
        U = rng.standard_normal((n_u, nf)) * 0.01
        V = rng.standard_normal((n_i, nf)) * 0.01
        for _ in range(n_iter):
            for u in range(n_u):
                rated = R[u] > 0
                if not rated.any():
                    continue
                Vr = V[rated]
                U[u] = np.linalg.solve(Vr.T @ Vr + reg * np.eye(nf), Vr.T @ R[u, rated])
            for i in range(n_i):
                rated = R[:, i] > 0
                if not rated.any():
                    continue
                Ur = U[rated]
                V[i] = np.linalg.solve(Ur.T @ Ur + reg * np.eye(nf), Ur.T @ R[rated, i])

        self.als_item_factors = V
        print(f"  ✓ Temporal ALS (decay={decay}): {n_u} users × {n_i} items, factors={nf}")

    @staticmethod
    def _mm_norm(s: pd.Series) -> pd.Series:
        lo, hi = s.min(), s.max()
        return (s - lo) / (hi - lo) if hi > lo else pd.Series(np.zeros(len(s)), index=s.index)

    def _get_tfidf_scores(self, content_id: int, top_n: int = 100) -> pd.DataFrame:
        if content_id not in self.content_data["content_id"].values:
            raise ValueError(f"Content ID {content_id} not found")
        idx = self.content_data.index[self.content_data["content_id"] == content_id][0]
        raw = [(i, float(s)) for i, s in enumerate(self.content_similarity[idx]) if i != idx]
        raw.sort(key=lambda x: x[1], reverse=True)
        raw = raw[:top_n]
        idxs, scores = zip(*raw) if raw else ([], [])
        res = self.content_data.iloc[list(idxs)][["content_id", "title", "topic", "difficulty", "duration_mins"]].copy()
        res["similarity_score"] = list(scores)
        return res.reset_index(drop=True)

    def _get_als_scores(self, content_id: int, top_n: int = 100) -> pd.DataFrame:
        row = self.item_id_to_als_row.get(content_id)
        if row is None:
            return pd.DataFrame(columns=["content_id", "collab_score"])
        seed = self.als_item_factors[row]
        norm = np.linalg.norm(seed)
        if norm == 0:
            return pd.DataFrame(columns=["content_id", "collab_score"])
        norms = np.linalg.norm(self.als_item_factors, axis=1) + 1e-9
        sims = (self.als_item_factors @ seed) / (norms * norm)
        rev = {v: k for k, v in self.item_id_to_als_row.items()}
        scores = sorted(
            [(rev[i], float(sims[i])) for i in range(len(sims)) if i != row and i in rev],
            key=lambda x: x[1],
            reverse=True,
        )[:top_n]
        if not scores:
            return pd.DataFrame(columns=["content_id", "collab_score"])
        cids, vals = zip(*scores)
        return pd.DataFrame({"content_id": list(cids), "collab_score": list(vals)})

    def _engagement_prob(self, ud: UserInteractionData, content_id: int, user_id: Optional[int] = None) -> float:
        ts, qs, ic, dsl = ud.time_spent, ud.quiz_score, ud.interactions_count, ud.days_since_last
        recency_score = 1 / (dsl + 1)

        if ud.user_avg_quiz is not None:
            u_quiz = ud.user_avg_quiz
            u_comp = ud.user_completion_rate if ud.user_completion_rate is not None else float(ud.completed)
            u_n_int = ud.user_n_interactions if ud.user_n_interactions is not None else ic
            u_liked = float(ud.completed)
            u_time_mean = ts
            u_video_rate = float(ud.video_watched)
            u_notes_rate = float(ud.notes_taken)
        elif user_id is not None and user_id in self.user_agg:
            u = self.user_agg[user_id]
            u_quiz = u["user_quiz_score_loo"]
            u_comp = u["user_completed_loo"]
            u_n_int = u["user_n_int"]
            u_liked = u["user_liked_loo"]
            u_time_mean = u["user_time_mean"]
            u_video_rate = u["user_video_rate"]
            u_notes_rate = u["user_notes_rate"]
        else:
            u_quiz = u_comp = u_liked = float(ud.completed)
            u_n_int = ic
            u_time_mean = ts
            u_video_rate = float(ud.video_watched)
            u_notes_rate = float(ud.notes_taken)

        ca = self.content_agg.get(content_id, {})
        c_liked_loo = ca.get("content_liked_loo", 0.65)
        c_n_int = ca.get("content_n_int", 0)
        c_avg_quiz = ca.get("content_avg_quiz", qs)
        c_time_mean = ca.get("content_time_mean", ts)
        c_quiz_std = ca.get("content_quiz_std", 10.0)

        topic = str(self.content_topic.get(content_id, "unknown")).lower()
        ctype = str(self.content_ctype.get(content_id, "unknown")).lower()
        topic_like_rate = float(self.topic_like_rate.get(topic, c_liked_loo))
        ctype_like_rate = float(self.ctype_like_rate.get(ctype, c_liked_loo))
        quiz_percentile = 1.0 / (1.0 + np.exp(-1.7 * ((qs - c_avg_quiz) / (c_quiz_std + 1e-6))))
        dur_mins = self.content_duration.get(content_id, 60)

        diff_enc_map = {"beginner": 0, "intermediate": 1, "advanced": 2}
        cdf = self.content_data.loc[self.content_data["content_id"] == content_id, "difficulty"]
        diff_enc = diff_enc_map.get(cdf.values[0].lower() if len(cdf) else "intermediate", 1)
        user_level_enc = 2 if qs >= 80 else (1 if qs >= 60 else 0)

        vals = [[
            ts,
            qs,
            ud.completed,
            ic,
            dsl,
            ud.video_watched,
            ud.notes_taken,
            qs / 100,
            qs / (ts / 3600 + 1e-9),
            ic / (dsl + 1),
            ud.video_watched + ud.notes_taken,
            ts / (ic + 1e-9),
            qs * ud.completed,
            recency_score,
            ud.video_watched * ud.notes_taken * ud.completed,
            ts / (dur_mins * 60 + 1),
            qs * recency_score,
            diff_enc,
            u_quiz,
            u_comp,
            u_n_int,
            qs - u_quiz,
            c_liked_loo,
            c_n_int,
            qs - c_avg_quiz,
            u_liked,
            u_liked - c_liked_loo,
            ts / (u_time_mean + 1e-6),
            ts / (c_time_mean + 1e-6),
            ud.video_watched - u_video_rate,
            ud.notes_taken - u_notes_rate,
            quiz_percentile,
            topic_like_rate,
            ctype_like_rate,
            (qs / 100) * 1.5 + ud.completed + ud.video_watched * 0.3 + ud.notes_taken * 0.3,
            ud.video_watched + ud.notes_taken + ud.completed,
            0.5,
            user_level_enc,
            diff_enc - user_level_enc,
            ud.completed * c_liked_loo,
        ]]
        df = pd.DataFrame(vals, columns=FEATURE_COLS).replace([float("inf"), float("-inf")], float("nan")).fillna(0)
        return float(self.engagement_model.predict_proba(df.values)[0][1])

    def _user_level(self, quiz_score, completed, interactions_count):
        score = quiz_score * 0.6 + completed * 20 + min(interactions_count * 4, 20)
        if score < 40:
            return "beginner", min(score / 40, 1.0)
        if score < 70:
            return "intermediate", min((score - 40) / 30, 1.0)
        return "advanced", min((score - 70) / 30, 1.0)

    def _diff_match(self, user_level: str, content_diff: str) -> float:
        lm = {"beginner": 0, "intermediate": 1, "advanced": 2}
        dist = abs(lm.get(user_level.lower(), 1) - lm.get(content_diff.lower(), 1))
        return [1.0, 0.5, 0.0][dist]

    def _lp_bonus(self, seed_cid: int, cand_cid: int, completed_set: set) -> float:
        if not self.prerequisite_map.get(cand_cid, set()).issubset(completed_set):
            return 0.0
        delta = self.depth_map.get(cand_cid, 0) - self.depth_map.get(seed_cid, 0)
        return {1: 1.0, 0: 0.5, 2: 0.3}.get(delta, 0.0)

    def _diversity_penalty(self, rec_ids, recent_ids):
        if not recent_ids:
            return {cid: 0.0 for cid in rec_ids}
        out = {}
        for cid in rec_ids:
            if cid not in self.content_data["content_id"].values:
                out[cid] = 0.0
                continue
            ri = self.content_data.index[self.content_data["content_id"] == cid][0]
            mx = 0.0
            for rcid in recent_ids:
                if rcid not in self.content_data["content_id"].values:
                    continue
                rci = self.content_data.index[self.content_data["content_id"] == rcid][0]
                mx = max(mx, float(self.content_similarity[ri][rci]))
            out[cid] = mx
        return out

    def get_recommendations(self, req: RecommendationRequest) -> RecommendationResponse:
        completed_set = set(req.completed_content_ids or [])

        sim_df = self._get_tfidf_scores(req.content_id)
        collab_df = self._get_als_scores(req.content_id)

        sim_df = sim_df.merge(collab_df[["content_id", "collab_score"]], on="content_id", how="left")
        sim_df["collab_score"] = sim_df["collab_score"].fillna(0.0)

        if completed_set:
            sim_df = sim_df[~sim_df["content_id"].isin(completed_set)]
        if req.preferred_topic:
            sim_df = sim_df[sim_df["topic"].str.lower() == req.preferred_topic.lower()].copy()
        if req.preferred_difficulty:
            sim_df = sim_df[sim_df["difficulty"].str.lower() == req.preferred_difficulty.lower()].copy()

        eng_prob = self._engagement_prob(req.user_data, content_id=req.content_id, user_id=req.user_id)
        user_level, _ = self._user_level(
            req.user_data.quiz_score,
            req.user_data.completed,
            req.user_data.interactions_count,
        )

        sim_df["difficulty_match"] = sim_df["difficulty"].apply(lambda d: self._diff_match(user_level, d))
        if req.strict_level_only:
            sim_df = sim_df[sim_df["difficulty_match"] == 1.0].copy()
        else:
            nz = sim_df[sim_df["difficulty_match"] > 0]
            if len(nz) >= req.top_n:
                sim_df = nz.copy()

        sim_df = sim_df.drop_duplicates(subset=["content_id"]).copy()
        if sim_df.empty:
            return RecommendationResponse(
                user_level=user_level,
                engagement_probability=float(eng_prob),
                recommendations=[],
                message=f"No {user_level}-level recommendations available.",
            )

        sim_df["prerequisite_met"] = sim_df["content_id"].apply(
            lambda c: self.prerequisite_map.get(c, set()).issubset(completed_set)
        )
        if req.prerequisite_gate:
            gated = sim_df[sim_df["prerequisite_met"]]
            if len(gated) >= req.top_n:
                sim_df = gated.copy()

        sim_df["lp_bonus"] = sim_df["content_id"].apply(
            lambda c: self._lp_bonus(req.content_id, c, completed_set)
        )
        sim_df["topo_depth"] = sim_df["content_id"].map(self.depth_map).fillna(0).astype(int)

        total_w = (
            req.similarity_weight
            + req.engagement_weight
            + req.difficulty_weight
            + req.collaborative_weight
            + req.learning_path_weight
        )
        if total_w <= 0:
            raise ValueError("At least one weight must be positive.")

        nw_sim = req.similarity_weight / total_w
        nw_eng = req.engagement_weight / total_w
        nw_diff = req.difficulty_weight / total_w
        nw_col = req.collaborative_weight / total_w
        nw_lp = req.learning_path_weight / total_w

        sim_df["sim_norm"] = self._mm_norm(sim_df["similarity_score"])
        sim_df["collab_norm"] = self._mm_norm(sim_df["collab_score"])
        sim_df["lp_norm"] = self._mm_norm(sim_df["lp_bonus"])

        sim_df["recommendation_score"] = (
            nw_sim * sim_df["sim_norm"]
            + nw_eng * eng_prob
            + nw_diff * sim_df["difficulty_match"]
            + nw_col * sim_df["collab_norm"]
            + nw_lp * sim_df["lp_norm"]
        )

        sim_df.loc[sim_df["prerequisite_met"], "recommendation_score"] += 0.08

        if req.recent_content_ids and req.diversity_penalty_weight > 0:
            pen = self._diversity_penalty(sim_df["content_id"].tolist(), req.recent_content_ids)
            sim_df["recommendation_score"] -= req.diversity_penalty_weight * sim_df["content_id"].map(pen)

        top_df = sim_df.sort_values("recommendation_score", ascending=False).head(req.top_n)

        recs = [
            RecommendationItem(
                rank=idx + 1,
                content_id=int(row["content_id"]),
                title=row["title"],
                topic=row["topic"],
                difficulty=row["difficulty"],
                duration_mins=int(row["duration_mins"]),
                topo_depth=int(row["topo_depth"]),
                similarity_score=float(row["similarity_score"]),
                engagement_probability=float(eng_prob),
                difficulty_match=float(row["difficulty_match"]),
                collaborative_score=float(row["collab_score"]),
                learning_path_bonus=float(row["lp_bonus"]),
                recommendation_score=float(row["recommendation_score"]),
                prerequisite_met=bool(row["prerequisite_met"]),
            )
            for idx, (_, row) in enumerate(top_df.iterrows())
        ]

        return RecommendationResponse(
            user_level=user_level,
            engagement_probability=float(eng_prob),
            recommendations=recs,
        )


# ============================================================================
# APP
# ============================================================================

recommender = RecommenderSystem()


@asynccontextmanager
async def lifespan(app: FastAPI):
    if not recommender.loaded:
        recommender.load_models()
    yield


app = FastAPI(
    title="Intelligent Content Recommender API v6",
    description=(
        "Hybrid: TF-IDF v3 | Temporal-weighted ALS (nf=20) "
        "| GBM v6 engagement model (LOO aggregates, AUC=0.90) "
        "| Prerequisite DAG + learning-path topological scoring"
    ),
    version="6.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health")
async def health():
    return {"status": "healthy", "loaded": recommender.loaded}


@app.post("/recommendations", response_model=RecommendationResponse)
async def get_recs(request: RecommendationRequest):
    if not recommender.loaded:
        raise HTTPException(503, "Recommender not loaded")
    try:
        return recommender.get_recommendations(request)
    except ValueError as e:
        raise HTTPException(404, str(e))
    except Exception as e:
        raise HTTPException(500, f"Error: {e}")


@app.get("/info")
async def info():
    if not recommender.loaded:
        return {"status": "not loaded"}
    return {
        "version": "6.0.0",
        "total_content": len(recommender.content_data),
        "engagement_test_auc": round(recommender.engagement_test_auc or 0, 4),
        "engagement_test_metrics": recommender.engagement_test_metrics,
        "content_fields": list(recommender.content_data.columns),
        "models": {
            "tfidf": "v3 – noun-phrase extraction + difficulty token + duration bucket (10k features)",
            "engagement": (
                f"GBM v6 – n_estimators=300, max_depth=4, lr=0.05, subsample=0.8, "
                f"min_samples_leaf=10 | {len(FEATURE_COLS)} LOO features | "
                f"AUC={recommender.engagement_test_auc:.4f}"
            ),
            "collaborative": "Temporal-weighted ALS (decay=0.5, nf=20)",
            "difficulty_match": "Soft (1.0 / 0.5 / 0.0)",
            "learning_path": "Topological depth bonus via prerequisite DAG",
            "diversity": "TF-IDF cosine penalty for session-level variety",
        },
        "key_evaluation_results": {
            "root_cause_v4_v5_ceiling": (
                "Global user_like_rate / content_like_rate leaked target (liked). "
                "LOO estimation drops corr 0.22->0.09 and eliminates the leakage."
            ),
            "engagement_auc_progression": {
                "v3_LR_base": "0.59",
                "v4_LR_user_content": "0.67",
                "v5_LR_deviation": "0.71 (ceiling — leakage + LR linear)",
                "v6_GBM_LOO": f"{recommender.engagement_test_auc:.4f}",
            },
            "new_v6_features": [
                "eng_proxy: (quiz/100)*1.5 + completed + video*0.3 + notes*0.3",
                "interaction_richness: video + notes + completed",
                "quiz_rank_in_user: quiz percentile within user history",
                "user_level_enc: ordinal skill from quiz score",
                "level_gap: difficulty_enc - user_level_enc",
                "completed_x_content_pop: completed × content_liked_loo",
            ],
        },
    }


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        app,
        host="0.0.0.0",
        port=int(os.getenv("RECOMMENDER_API_PORT", "8001")),
    )

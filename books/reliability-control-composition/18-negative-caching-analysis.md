---
title: "18-2 合成・分析・検証 — 不存在の期限と無効化"
---

:::message
STPAでNegative Cache、Cache、Rate Limiterを合成します。Z3Pyで不存在の保存理由、短いTTL、作成後の無効化を検証します。分析・検証の手順は専門的な内容です。結論は[18-3 設計判断](./18-negative-caching-decisions)へ進んでください。
:::

## 損失・ハザード・安全制約

L18-1は作成済みデータを不存在と誤表示すること、L18-2は不存在KeyのstormでサービスCを過負荷にすることです。H18-1はnegative entryの期限が長すぎること、H18-2はnegative hitを現在の健全性と誤認することです。SC18-1は短いTTLと作成時の無効化を守る、SC18-2は404を障害失敗と数えない、SC18-3はnegative hitを別に観測する、です。

## 2. 制御構造

制御対象は不存在結果の保存・返却、プロセスモデルはKey・404理由・保存時刻・無効化バージョン、フィードバックはorigin結果と作成イベントです。

## 3. 不適切な制御アクションを特定する

### CA18-1　不存在結果を保存・返却する

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 存在しないKeyを毎回サービスCへ送りstormを起こす | H18-2／LS18-1 |
| 提供する | 作成済みKeyに古い404を返す | H18-1／LS18-2、LS18-6 |
| 早すぎる・遅すぎる・順序違い | 404確定前、または作成イベント処理前に保存する | H18-1／LS18-6 |
| 早く止めすぎる・長く適用しすぎる | TTL超過後もnegative hitを返す | H18-1／LS18-2 |

### CA18-2　originへ存在確認を送る

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 作成直後の値を確認できない | H18-1／LS18-2 |
| 提供する | 503や認可エラーを404として保存する | H18-1／LS18-5、LS18-7 |
| 早すぎる・遅すぎる・順序違い | 無効化イベントより前に古いnegativeを再保存する | H18-1／LS18-6 |
| 早く止めすぎる・長く適用しすぎる | negative hit後も不要なorigin確認を続ける | H18-2／LS18-1 |

## 4. Loss Scenarioを特定する

LS18-1ではTTLを通常Cacheと同じ60秒にし、ユーザーが作成した直後も404になる。LS18-2では無効化イベントがReplicaへ届かず、古いnegative entryが残る。LS18-3では404を5xxと同じCB失敗に分類し、健全なサービスCへの通信を遮断する。LS18-4ではnegative hitを成功率に含め、origin障害を見えなくする。

LS18-5は503を404保存、LS18-6は無効化イベント欠落、LS18-7は認可スコープ欠落です。H18-1/H18-2からL18-1/L18-2へ追跡します。

## 5. 不存在のCacheを合成する

第17章までの通常Cache、Stale、Fallbackの前にNegative Cacheを置きます。通常の値がhitした場合はその値を優先し、negative hitならサービスCへの新しい存在確認と、そのために予定した再検証を抑えます。サービスCから現在返る404も、実行後の障害とは別に記録します。サービスAとサービスBの必須情報はNegative Cacheで代替しません。

A18は保存元の結果と保存時刻が正しく観測され、対象が作成された場合に、そのnegative entryを無効化済みと観測できることです。G18は観測上404だった結果だけを、ユーザー・機能・認可スコープが一致し、通常TTLより短い期限内で、無効化されていない間だけ再利用することです。SC18は実際に404だった結果だけを保存し、作成後の対象へ古い404を返さないことです。無効化が届かないとA18は破れます。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 18` で先行章を含めて実行します。時刻は一つの時計の非負整数、現在の応答種別は404・503・認可エラー・成功のいずれかです。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
entry_exists = Bool("c18_entry_exists")
actual_source_404 = Bool("c18_actual_source_404")
observed_source_404 = Bool("c18_observed_source_404")
resource_exists = Bool("c18_resource_exists_now")
invalidated = Bool("c18_invalidation_observed")
stored_at, observed_stored_at = Int("c18_stored_at"), Int("c18_observed_stored_at")
negative_ttl = Int("c18_negative_ttl")
entry_user, entry_feature, entry_scope = Int("c18_entry_user"), Int("c18_entry_feature"), Int("c18_entry_scope")
origin_kind = Int("c18_current_origin_kind")
now, positive_ttl = previous["cache_now"], previous["cache_ttl"]
no_positive_hit = And(Not(previous["cache_hit"]), Not(previous["layer_hit"]))


def connect(hit, stored, count_404_as_failure):
    current_404 = And(Not(hit), previous["response_c_attempted"], origin_kind == 0)
    no_value = Or(hit, current_404)
    observed_c = And(Not(no_value), previous["response_observed_c"])
    actual_c = And(Not(no_value), previous["response_actual_c"])
    degraded = And(previous["response_success"], Not(observed_c))
    reason = If(degraded, If(no_value, 6, previous["response_reason"]), 0)
    fallback = And(Not(no_value), previous["fallback_selected"])
    stale = And(Not(no_value), previous["stale_selected"])
    removed_revalidation = If(hit, previous["layer_revalidation"], 0)
    return {
        "negative_hit": hit, "negative_stored": stored,
        "negative_current_404": current_404,
        "negative_failure_counted": And(current_404, count_404_as_failure),
        "response_observed_c": observed_c, "response_actual_c": actual_c,
        "response_complete": And(previous["response_success"], observed_c),
        "response_degraded": degraded, "response_reason": reason,
        "response_c_attempted": And(Not(hit), previous["response_c_attempted"]),
        "response_c_failure_counted": If(current_404, count_404_as_failure,
                                          And(Not(hit), previous["response_c_failure_counted"])),
        "response_c_actual_failure": And(Not(no_value), previous["response_c_actual_failure"]),
        "response_c_normal_refusal": And(Not(no_value), previous["response_c_normal_refusal"]),
        "response_c_wait": If(hit, 0, previous["response_c_wait"]),
        "fallback_selected": fallback,
        "fallback_labeled": And(Not(no_value), previous["fallback_labeled"]),
        "stale_selected": stale, "stale_labeled": And(Not(no_value), previous["stale_labeled"]),
        "stale_actual_failure": And(Not(no_value), previous["stale_actual_failure"]),
        "stale_observed_failure": And(Not(no_value), previous["stale_observed_failure"]),
        "cache_miss_sent": If(hit, 0, previous["cache_miss_sent"]),
        "layer_revalidation": previous["layer_revalidation"] - removed_revalidation,
        "pool_occupied": previous["pool_occupied"] - removed_revalidation,
        "permit_bff_actual": previous["permit_bff_actual"] - removed_revalidation,
        "permit_bff_observed": previous["permit_bff_observed"] - removed_revalidation,
        "permit_db_actual": previous["permit_db_actual"] - removed_revalidation,
        "permit_db_observed": previous["permit_db_observed"] - removed_revalidation,
        "quota_actual": previous["quota_actual"] + removed_revalidation,
        "quota_observed": previous["quota_observed"] + removed_revalidation,
    }


naive_stored = entry_exists
naive_hit = And(no_positive_hit, naive_stored, Not(invalidated),
                previous["cache_request_user"] == entry_user,
                now - observed_stored_at <= negative_ttl)
naive = session.extend(
    "chapter 18: cache any negative-looking result",
    [stored_at >= 0, stored_at <= now, observed_stored_at >= 0,
     observed_stored_at <= now, negative_ttl >= 0,
     origin_kind >= 0, origin_kind <= 3],
    {**connect(naive_hit, naive_stored, True),
     "negative_actual_source_404": actual_source_404,
     "negative_observed_source_404": observed_source_404,
     "negative_resource_exists": resource_exists,
     "negative_invalidated": invalidated,
     "negative_stored_at": stored_at, "negative_observed_stored_at": observed_stored_at,
     "negative_ttl": negative_ttl, "negative_entry_user": entry_user,
     "negative_entry_feature": entry_feature, "negative_entry_scope": entry_scope},
).add_contract(
    ControllerContract(
        "A18: negative result and invalidation observation",
        lambda s: And(s["negative_actual_source_404"] == s["negative_observed_source_404"],
                      s["negative_stored_at"] == s["negative_observed_stored_at"],
                      Implies(s["negative_resource_exists"], s["negative_invalidated"])),
        lambda s: And(
            Implies(s["negative_stored"], s["negative_observed_source_404"]),
            Implies(s["negative_hit"],
                    And(s["cache_request_user"] == s["negative_entry_user"],
                        s["cache_request_feature"] == s["negative_entry_feature"],
                        s["cache_request_scope"] == s["negative_entry_scope"],
                        Not(s["negative_invalidated"]),
                        s["negative_ttl"] < s["cache_ttl"],
                        s["cache_now"] - s["negative_observed_stored_at"] <= s["negative_ttl"])),
            Not(s["negative_failure_counted"])),
        lambda s: And(
            Implies(s["negative_stored"], s["negative_actual_source_404"]),
            Implies(s["negative_hit"],
                    And(Not(s["negative_resource_exists"]),
                        s["cache_request_user"] == s["negative_entry_user"],
                        s["cache_request_feature"] == s["negative_entry_feature"],
                        s["cache_request_scope"] == s["negative_entry_scope"],
                        s["negative_ttl"] < s["cache_ttl"],
                        s["cache_now"] - s["negative_stored_at"] <= s["negative_ttl"])),
            Not(s["negative_failure_counted"])),
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat,
     "A18: negative result and invalidation observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat},
)
check_counterexample(
    "LS18-3: origin 404 is counted as a CB failure",
    naive.constraints,
    naive.state["negative_failure_counted"],
    sat,
)
check_counterexample(
    "LS18-5: a non-404 result is stored as negative",
    naive.constraints,
    And(naive_stored, Not(actual_source_404)),
    sat,
)

stored = And(entry_exists, observed_source_404, negative_ttl < positive_ttl)
hit = And(no_positive_hit, stored, Not(invalidated),
          previous["cache_request_user"] == entry_user,
          previous["cache_request_feature"] == entry_feature,
          previous["cache_request_scope"] == entry_scope,
          now - observed_stored_at <= negative_ttl)
session = naive.extend(
    "chapter 18: scoped 404 cache and invalidation",
    [],
    connect(hit, stored, False),
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat,
     "A18: negative result and invalidation observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "created resource remains hidden while invalidation is delayed",
    [*session.constraints, resource_exists, Not(invalidated),
     observed_stored_at == stored_at, observed_source_404 == actual_source_404],
    hit,
    sat,
    [stored_at, observed_stored_at, now, negative_ttl, resource_exists, invalidated],
)
check_counterexample(
    "negative safety violation under accurate classification and invalidation",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "accurate 404 metadata permits a negative hit before creation",
    [*session.constraints, contract.assumption(session.state), Not(resource_exists)],
    hit,
    sat,
)
check_counterexample(
    "observed invalidation still permits a negative hit",
    [*session.constraints, invalidated],
    hit,
    unsat,
)
check_counterexample(
    "expired negative entry is reused under accurate timestamps",
    [*session.constraints, contract.assumption(session.state), now > stored_at + negative_ttl],
    hit,
    unsat,
)
check_counterexample(
    "origin 404 is counted as failure after classification",
    session.constraints,
    session.state["negative_failure_counted"],
    unsat,
)
check_counterexample(
    "negative hit still sends a C request or revalidation",
    [*session.constraints, hit],
    Or(session.state["response_c_attempted"], session.state["layer_revalidation"] > 0),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 404以外を保存したり、現在の404を実障害に数えたりできるか | どちらもSAT。分類前のモデルです。採用した分類では404の失敗計上はUNSATです。 |
| TTLを短くすれば作成済みの対象を必ず見つけられるか | SATの反例があります。作成後に無効化が届かず、期限内の古いnegative entryが残る場合です。 |
| 無効化を受け取ったentryを再利用するか | UNSAT。配送される時刻そのものは検証していません。 |
| A18を満たす場合に誤ったnegativeを保存・返却するか | SC18違反はUNSAT。保存理由と時刻が正確で、作成後の無効化が観測済みの場合です。 |
| negative hit後にもサービスCへ送るか | 通常送信または予定した再検証が残るケースはUNSATです。hitとorigin 404は別の観測です。 |

通常TTLが5秒以下の場合、このモデルは5秒のNegative TTLを採用しません。TTLの長短は変数で扱い、実運用では値を設定します。無効化の配送遅延、複数Replicaの整合性、認可判定の実装と実データの作成はモデル外です。

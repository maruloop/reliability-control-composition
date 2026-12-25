---
title: "15-2 合成・分析・検証 — Cacheが障害を隠す条件"
---

:::message
STPAでCache ControllerとCB、Fallbackを合成します。Z3Pyで認可境界、TTL、Cache missと前章の観測への影響を検証します。検証の手順は専門的な内容です。結論は[15-3 設計判断](./15-cache-decisions)へ進んでください。
:::

## 損失・ハザード・制約

L15-1は他ユーザーのデータを返すこと、L15-2は期限切れを最新として返すことです。H15-1はKeyの分離不足、H15-2は期限切れhitです。SC15-1は認可境界をKeyに含める、SC15-2はTTLを超えた値をhitにしない、SC15-3はhit率とmiss後の下流失敗を別に観測する、です。

## 2. 制御構造

制御対象は保存値返却とmiss時のサービスC呼び出し、プロセスモデルはKey・認可スコープ・origin時刻・TTL、フィードバックはhit・miss・下流結果・無効化です。

## 3. 不適切な制御アクションを特定する

### CA15-1　Cache hitを返す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | TTL内のC値を捨て下流を不要に呼ぶ | H15-2／LS15-6 |
| 提供する | 認可Keyが異なるユーザーへ返す | H15-1／LS15-5 |
| 早すぎる・遅すぎる・順序違い | origin時刻の検査前、または無効化通知前に返す | H15-2／LS15-2 |
| 早く止めすぎる・長く適用しすぎる | 無効化後も同じentryを返す | H15-1／LS15-5 |

### CA15-2　Cache missをサービスCへ送る

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | サービスCの新しい値が必要なのに取得しない | H15-2／LS15-2 |
| 提供する | Cache Store障害で全Replicaからstormを起こす | H15-2／LS15-6 |
| 早すぎる・遅すぎる・順序違い | 同一Keyのin-flight確認前に重複送信する | H15-2／LS15-6 |
| 早く止めすぎる・長く適用しすぎる | hit後も再検証を送り続ける | H15-2／LS15-7 |

## 4. Loss Scenarioを特定する

LS15-1では認可識別子をKeyに含めず、ユーザー1の値をユーザー2へ返す。LS15-2ではアプリケーションの時計とCacheの時計が違い、TTL後もhitになる。LS15-3ではCache Store障害をmissとして扱い、すべてのReplicaがサービスCへ殺到する。LS15-4ではhitを成功としてCBの観測から除外し、サービスCの障害を検知できない。

LS15-5は認可Key欠落、LS15-6はCache Store障害時の全miss、LS15-7はhitだけを成功としてCB観測から除外する経路です。H15-1/H15-2からL15-1/L15-2へ追跡します。

## 5. Cacheを部分応答とFallbackに合成する

第14章までのサービスCへの送信より前にCacheを置きます。hitならサービスCへ送らず、Cacheの値を部分応答の任意情報に使います。missではサービスCへの送信案を引き継ぎ、Cache Store障害でmissが増えた場合も同じ受付上限を適用します。Fallbackは、このCacheを通過した後に実行後失敗を観測した場合だけ選びます。

Cache Controllerはユーザー、機能、認可スコープ、世代、元の取得時刻、無効化状態、現在時刻を観測します。A15は元の取得時刻、世代、無効化状態の観測が実際と一致することです。G15は観測上のKeyと世代が一致し、TTL内で有効な値だけをhitとし、missの送信を上限以内にすることです。SC15は実際にも認可境界と世代が一致し、TTL内で無効化されていない値だけを返し、miss送信の上限を守ることです。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 15` で先行章を含めて実行します。Cacheは一つのKeyと一つの代表要求を扱い、miss件数は同じ期間の集計値です。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
request_user, entry_user = Int("c15_request_user"), Int("c15_entry_user")
request_feature, entry_feature = Int("c15_request_feature"), Int("c15_entry_feature")
request_scope, entry_scope = Int("c15_request_scope"), Int("c15_entry_scope")
request_generation = Int("c15_request_generation")
actual_generation, observed_generation = Int("c15_actual_generation"), Int("c15_observed_generation")
actual_origin, observed_origin = Int("c15_actual_origin"), Int("c15_observed_origin")
actual_valid, observed_valid = Bool("c15_actual_valid"), Bool("c15_observed_valid")
store_ok, entry_exists = Bool("c15_store_ok"), Bool("c15_entry_exists")
origin_healthy = Bool("c15_origin_healthy")
ttl, incoming, miss_limit = Int("c15_ttl"), Int("c15_incoming"), Int("c15_miss_limit")
now = previous["fallback_now"]
actual_entry_safe = And(request_user == entry_user, request_feature == entry_feature,
                        request_scope == entry_scope, request_generation == actual_generation,
                        actual_valid, now - actual_origin <= ttl)


def connect(hit, miss_sent):
    live = And(Not(hit), miss_sent > 0)
    observed_c = Or(hit, And(live, previous["response_observed_c"]))
    actual_c = If(hit, actual_entry_safe, And(live, previous["response_actual_c"]))
    complete = And(previous["response_success"], observed_c)
    degraded = And(previous["response_success"], Not(observed_c))
    reason = If(degraded, If(live, previous["response_reason"], 5), 0)
    fallback = And(live, previous["fallback_selected"])
    return {"cache_hit": hit, "cache_miss_sent": miss_sent,
            "response_observed_c": observed_c, "response_actual_c": actual_c,
            "response_complete": complete, "response_degraded": degraded,
            "response_reason": reason,
            "response_c_attempted": And(live, previous["response_c_attempted"]),
            "response_c_failure_counted": And(live, previous["response_c_failure_counted"]),
            "response_c_actual_failure": And(live, previous["response_c_actual_failure"]),
            "response_c_normal_refusal": And(live, previous["response_c_normal_refusal"]),
            "response_c_wait": If(live, previous["response_c_wait"], 0),
            "fallback_selected": fallback,
            "fallback_labeled": And(live, previous["fallback_labeled"])}


naive_hit = And(store_ok, entry_exists, request_user == entry_user,
                request_feature == entry_feature, now - observed_origin <= ttl)
naive_misses = If(naive_hit, 0, incoming)
naive = session.extend(
    "chapter 15: incomplete cache key and unrestricted misses",
    [actual_origin >= 0, actual_origin <= now, observed_origin >= 0,
     observed_origin <= now, ttl >= 0, incoming > 0, miss_limit >= 0,
     request_generation >= 0, actual_generation >= 0, observed_generation >= 0],
    {**connect(naive_hit, naive_misses),
     "cache_request_user": request_user, "cache_entry_user": entry_user,
     "cache_request_feature": request_feature, "cache_entry_feature": entry_feature,
     "cache_request_scope": request_scope, "cache_entry_scope": entry_scope,
     "cache_request_generation": request_generation,
     "cache_actual_generation": actual_generation,
     "cache_observed_generation": observed_generation,
     "cache_actual_origin": actual_origin, "cache_observed_origin": observed_origin,
     "cache_actual_valid": actual_valid, "cache_observed_valid": observed_valid,
     "cache_now": now, "cache_ttl": ttl, "cache_miss_limit": miss_limit},
).add_contract(
    ControllerContract(
        "A15: cache metadata observation",
        lambda s: And(s["cache_actual_origin"] == s["cache_observed_origin"],
                      s["cache_actual_generation"] == s["cache_observed_generation"],
                      s["cache_actual_valid"] == s["cache_observed_valid"]),
        lambda s: And(
            Implies(s["cache_hit"],
                    And(s["cache_request_user"] == s["cache_entry_user"],
                        s["cache_request_feature"] == s["cache_entry_feature"],
                        s["cache_request_scope"] == s["cache_entry_scope"],
                        s["cache_request_generation"] == s["cache_observed_generation"],
                        s["cache_observed_valid"],
                        s["cache_now"] - s["cache_observed_origin"] <= s["cache_ttl"])),
            s["cache_miss_sent"] <= s["cache_miss_limit"],
            Implies(s["cache_hit"], Not(s["response_c_attempted"]))),
        lambda s: And(
            Implies(s["cache_hit"],
                    And(s["cache_request_user"] == s["cache_entry_user"],
                        s["cache_request_feature"] == s["cache_entry_feature"],
                        s["cache_request_scope"] == s["cache_entry_scope"],
                        s["cache_request_generation"] == s["cache_actual_generation"],
                        s["cache_actual_valid"],
                        s["cache_now"] - s["cache_actual_origin"] <= s["cache_ttl"])),
            s["cache_miss_sent"] <= s["cache_miss_limit"],
            Implies(s["cache_hit"], Not(s["response_c_attempted"]))),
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
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat},
)
check_counterexample(
    "LS15-1: cache key omits authorization scope",
    naive.constraints,
    And(naive_hit, request_scope != entry_scope),
    sat,
    [request_user, entry_user, request_scope, entry_scope],
)
check_counterexample(
    "LS15-3: cache store failure sends all misses beyond capacity",
    [*naive.constraints, Not(store_ok)],
    naive_misses > miss_limit,
    sat,
    [incoming, miss_limit, naive_misses],
)
prior_response = next(c for c in session.contracts if c.name == "A13: response result observation")
check_counterexample(
    "cache composition breaks previously accurate response observation",
    [*naive.constraints, prior_response.assumption(previous)],
    Not(prior_response.assumption(naive.state)),
    sat,
)

hit = And(store_ok, entry_exists, request_user == entry_user,
          request_feature == entry_feature, request_scope == entry_scope,
          request_generation == observed_generation, observed_valid,
          now - observed_origin <= ttl)
misses = If(hit, 0, incoming)
miss_sent = If(misses < miss_limit, misses, miss_limit)
session = naive.extend(
    "chapter 15: scoped cache and bounded misses",
    [],
    connect(hit, miss_sent),
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "cache safety violation under accurate metadata",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "cache still breaks response observation under accurate metadata",
    [*session.constraints, contract.assumption(session.state),
     prior_response.assumption(previous)],
    Not(prior_response.assumption(session.state)),
    unsat,
)
check_counterexample(
    "inaccurate origin time admits an expired cache entry",
    session.constraints,
    And(hit, now - actual_origin > ttl),
    sat,
    [now, actual_origin, observed_origin, ttl],
)
check_counterexample(
    "positive cache hit still sends a C request",
    session.constraints,
    And(hit, session.state["response_c_attempted"]),
    unsat,
)
check_counterexample(
    "cache hit masks an unhealthy origin",
    [*session.constraints, Not(origin_healthy)],
    And(hit, Not(session.state["response_c_attempted"]),
        Not(session.state["response_c_failure_counted"])),
    sat,
)
check_counterexample(
    "bounded misses exceed the configured limit",
    session.constraints,
    miss_sent > miss_limit,
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| Keyから認可スコープを省くとどうなるか | SAT。同じユーザーと機能でも異なるスコープの値をhitとして返せます。 |
| Cache Store障害時に全missを送るとどうなるか | SAT。到着件数が上限を超える割当てがあります。採用した送信上限の超過はUNSATです。 |
| Cacheは前章の結果観測を破り得るか | SAT。安全でない値をhitとして完全な結果に見せると、元の応答観測が正確でもA13を破れます。正しいCacheメタデータA15と元のA13の下では、この破壊はUNSATです。 |
| CacheのKeyとTTLを検査すれば常に安全か | SC15違反はSAT。元取得時刻や無効化状態などが不正確な場合です。A15の下では違反はUNSATです。 |
| Cache hitはサービスCの健全性を示すか | SATの反例があります。サービスCが不健全でもhitでき、その判断ではサービスCへの送信も失敗観測もありません。 |

このモデルはKeyの比較と一つの期限判断です。ユーザー識別や認可の実装、分散無効化の配送、同時更新、送信上限の原子的な共有は前提です。hit率の推移や、複数期間の制御ループの回復は検証していません。

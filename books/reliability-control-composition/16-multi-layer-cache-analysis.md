---
title: "16-2 合成・分析・検証 — 層をまたぐ鮮度契約"
---

:::message
STPAで三層のCache Controllerを合成し、元データ時刻を保持する条件を調べます。Z3Pyで各層の受信時刻と元時刻を区別し、再検証が共有枠に与える影響も確認します。検証の手順は専門的な内容です。結論は[16-3 設計判断](./16-multi-layer-cache-decisions)へ進んでください。
:::

## 損失・ハザード・制約

L16-1はユーザーが許容鮮度を超えた値を見ること、L16-2は更新直後の値を古いまま返すこと、L16-3は再検証が共有枠を奪い必須情報の応答を遅らせることです。H16-1はユーザーへ渡す値が元データの許容年齢を超えているか、無効化済みの世代に属する状態、H16-2は再検証がサービスAとサービスBの必須処理枠を占有する状態です。SC16-1はorigin時刻を伝播し、SC16-2はエンドツーエンドの最大年齢で判断し、SC16-3は層ごとのhitとorigin到達を別に観測し、SC16-4は再検証に独立した共有枠を割り当てます。

## 2. 制御構造

各層の制御対象は保存値とorigin時刻、プロセスモデルは保存時刻・バージョン・再検証状態、フィードバックはhit・miss・無効化です。

## 3. 不適切な制御アクションを特定する

### CA16-1　origin時刻とバージョンを層間で引き継ぐ

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 元データの年齢を計算できない | H16-1／LS16-1 |
| 提供する | 受信時刻をorigin時刻として上書きする | H16-1／LS16-1 |
| 早すぎる・遅すぎる・順序違い | 無効化前のentryを新しい層へ伝播する | H16-1／LS16-5 |
| 早く止めすぎる・長く適用しすぎる | 古いバージョンを全層で使い続ける | H16-1／LS16-5 |

### CA16-2　下位層へ再検証を送る

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | ClientやBFFが古い値を使い続ける | H16-1／LS16-4 |
| 提供する | サービスC向けの再検証を同時に開始し、必須の要求を処理する枠を使う | H16-2／LS16-6 |
| 早すぎる・遅すぎる・順序違い | サービスAとサービスBへの必須呼び出しの枠を確保する前に再検証する | H16-2／LS16-6 |
| 早く止めすぎる・長く適用しすぎる | 復旧後も全層で再検証を繰り返す | H16-2／LS16-6 |

## 4. Loss Scenarioを特定する

1. LS16-1　サービスCのLocal Cacheは取得後60秒以内に応答する。BFFとクライアントが、その応答を受け取った時点からそれぞれTTLを再起算する。どの層も自分の期限を守る一方、ユーザーが使う時点で元データの年齢は許容範囲を超える。［CA16-1の提供する → H16-1 → L16-1］
2. LS16-2　BFFが新しい値を取得していても、クライアントが古い値の失効を観測する前は保存値を返す。［CA16-1の長く適用しすぎる → H16-1 → L16-2］
3. LS16-3　時計の差で元時刻が現在より先に見える。年齢をゼロに丸める実装では、期限を過ぎていても保存値を有効と判断する。［CA16-1の提供する → H16-1 → L16-1］
4. LS16-4　再検証を一時的に抑える制御を解除する信号が届かず、クライアントの古い値を更新できない。［CA16-2の提供しない → H16-1 → L16-1］
5. LS16-5　無効化通知を受け取った後で古い世代の値が届く。受信順だけを使う層がその値を保存すると、無効になった値が引き続きユーザーに返る。［CA16-1の順序違い → H16-1 → L16-2］
6. LS16-6　同じ元時刻を使う複数のキャッシュで、期限が同時に切れる。各層が期限内の値だけを返す方針を守っていても、再検証が集中してBFFの共有枠を使い、サービスAとサービスBの必須情報の取得が遅れる。［CA16-2の提供する → H16-2 → L16-3］

## 5. 上位Cacheと再検証を合成する

第15章のCacheより上位に、同じ値を受け取る中間Cacheと最上位Cacheを置きます。下位層から値を受け取った時刻と、元データを取得した時刻を分けます。上位hit時は下位CacheとサービスCへの新しい送信を抑え、応答の完全性とFallbackを更新します。第15章のユーザー、機能、認可スコープ、世代、無効化の判定も同じ値に適用します。

A16は上位層が元の取得時刻と世代・無効化状態を正しく観測することです。G16は観測した元時刻からエンドツーエンドの許容年齢を超えた値を返さないこと、SC16は実際の元時刻からの年齢も上限以内にすることです。時刻は同じ時計で比較し、下位層は上位層へ渡す時点では自分のTTL内の値を返したとします。

上位層の期限切れに伴うサービスCの再検証も表します。最初は既存の送信と別々に同じBFF・DB・Quotaの空きを見るため、前章までの予約が破れるかを調べます。次に、既存送信後の残り枠を再検証に割り当てます。再検証数は同じ期間の集計値で、各枠で共通の単位とします。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 16` で第1章から累積して実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
middle_received = Int("c16_middle_received_at")
middle_ttl = Int("c16_middle_ttl")
received = Int("c16_received_at")
local_ttl = Int("c16_local_ttl")
max_age = Int("c16_end_to_end_max_age")
outer_exists = Bool("c16_outer_exists")
revalidation_demand = Int("c16_revalidation_demand")
now, origin = previous["cache_now"], previous["cache_actual_origin"]
key_matches = And(previous["cache_request_user"] == previous["cache_entry_user"],
                  previous["cache_request_feature"] == previous["cache_entry_feature"],
                  previous["cache_request_scope"] == previous["cache_entry_scope"],
                  previous["cache_request_generation"] == previous["cache_observed_generation"],
                  previous["cache_observed_valid"])
actual_entry_safe = And(
    previous["cache_request_user"] == previous["cache_entry_user"],
    previous["cache_request_feature"] == previous["cache_entry_feature"],
    previous["cache_request_scope"] == previous["cache_entry_scope"],
    previous["cache_request_generation"] == previous["cache_actual_generation"],
    previous["cache_actual_valid"], now - origin <= max_age,
    now - origin <= previous["cache_ttl"])


def minimum(left, right):
    return If(left < right, left, right)


def cap_revalidation(amount, reserve_existing):
    existing = previous["sent"] if reserve_existing else 0
    bounds = (previous["pool_capacity"] - previous["pool_occupied"] - existing,
              previous["permit_bff_limit"] - previous["permit_bff_actual"] - existing,
              previous["permit_db_limit"] - previous["permit_db_actual"] - existing,
              previous["quota_actual"] - existing)
    for bound in bounds:
        amount = minimum(amount, bound)
    return amount


def connect(hit, observed_origin, revalidation, atomic):
    observed_c = Or(hit, previous["response_observed_c"])
    actual_c = If(hit, actual_entry_safe, previous["response_actual_c"])
    complete = And(previous["response_success"], observed_c)
    degraded = And(previous["response_success"], Not(observed_c))
    bff_used = previous["permit_bff_actual"] + revalidation
    db_used = previous["permit_db_actual"] + revalidation
    quota_left = previous["quota_actual"] - revalidation
    return {
        "layer_hit": hit, "layer_observed_origin": observed_origin,
        "layer_max_age": max_age, "layer_revalidation": revalidation,
        "cache_observed_origin": If(hit, observed_origin, previous["cache_observed_origin"]),
        "cache_hit": And(Not(hit), previous["cache_hit"]),
        "cache_miss_sent": If(hit, 0, previous["cache_miss_sent"]),
        "response_observed_c": observed_c, "response_actual_c": actual_c,
        "response_complete": complete, "response_degraded": degraded,
        "response_reason": If(degraded, previous["response_reason"], 0),
        "response_c_attempted": And(Not(hit), previous["response_c_attempted"]),
        "response_c_failure_counted": And(Not(hit), previous["response_c_failure_counted"]),
        "response_c_actual_failure": And(Not(hit), previous["response_c_actual_failure"]),
        "response_c_normal_refusal": And(Not(hit), previous["response_c_normal_refusal"]),
        "response_c_wait": If(hit, 0, previous["response_c_wait"]),
        "fallback_selected": And(Not(hit), previous["fallback_selected"]),
        "fallback_labeled": And(Not(hit), previous["fallback_labeled"]),
        "pool_occupied": previous["pool_occupied"] + revalidation,
        "permit_bff_actual": bff_used, "permit_db_actual": db_used,
        "permit_bff_observed": bff_used if atomic else previous["permit_bff_observed"],
        "permit_db_observed": db_used if atomic else previous["permit_db_observed"],
        "quota_actual": quota_left,
        "quota_observed": quota_left if atomic else previous["quota_observed"],
    }


naive_hit = And(outer_exists, key_matches, now - received <= local_ttl)
naive_demand = If(And(outer_exists, Not(naive_hit)), revalidation_demand, 0)
naive_revalidation = cap_revalidation(naive_demand, False)
naive = session.extend(
    "chapter 16: reset origin time and allocate revalidation independently",
    [origin <= middle_received, middle_received <= received, received <= now,
     middle_received - origin <= previous["cache_ttl"],
     received - middle_received <= middle_ttl, middle_ttl >= 0,
     local_ttl >= 0, max_age >= local_ttl, max_age >= middle_ttl,
     revalidation_demand >= 0],
    connect(naive_hit, received, naive_revalidation, False),
).add_contract(
    ControllerContract(
        "A16: layered origin observation",
        lambda s: And(s["layer_observed_origin"] == s["cache_actual_origin"],
                      s["cache_observed_generation"] == s["cache_actual_generation"],
                      s["cache_observed_valid"] == s["cache_actual_valid"]),
        lambda s: Implies(s["layer_hit"],
                          And(s["cache_now"] - s["layer_observed_origin"] <= s["layer_max_age"],
                              Not(s["cache_hit"]), s["cache_miss_sent"] == 0,
                              Not(s["response_c_attempted"]))),
        lambda s: Implies(s["layer_hit"],
                          And(s["cache_now"] - s["cache_actual_origin"] <= s["layer_max_age"],
                              s["cache_request_generation"] == s["cache_actual_generation"],
                              s["cache_actual_valid"])),
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": sat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": sat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat},
    {"A0: BFF pool capacity": sat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat},
    {"A0: BFF pool capacity": sat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": sat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": sat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat},
)
check_counterexample(
    "LS16-1: locally fresh entry exceeds end-to-end age",
    naive.constraints,
    And(naive_hit, now - origin > max_age),
    sat,
    [origin, middle_received, received, now, previous["cache_ttl"],
     middle_ttl, local_ttl, max_age],
)
prior_cache = next(c for c in session.contracts if c.name == "A15: cache metadata observation")
check_counterexample(
    "resetting origin breaks an accurate prior cache assumption",
    [*naive.constraints, prior_cache.assumption(previous)],
    Not(prior_cache.assumption(naive.state)),
    sat,
)
check_counterexample(
    "LS16-6: independent revalidation consumes existing BFF capacity",
    naive.constraints,
    previous["pool_occupied"] + naive_revalidation + previous["sent"] > previous["pool_capacity"],
    sat,
    [previous["pool_capacity"], previous["pool_occupied"], previous["sent"], naive_revalidation],
)

observed_origin = previous["cache_observed_origin"]
hit = And(outer_exists, key_matches, now - observed_origin <= max_age,
          now - observed_origin <= previous["cache_ttl"])
demand = If(And(outer_exists, Not(hit)), revalidation_demand, 0)
revalidation = cap_revalidation(demand, True)
session = naive.extend(
    "chapter 16: carry origin and reserve existing traffic",
    [],
    connect(hit, observed_origin, revalidation, True),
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
     "A16: layered origin observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "layered cache violates age or generation under accurate observations",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "carrying origin still breaks a previously accurate cache observation",
    [*session.constraints, prior_cache.assumption(previous)],
    Not(prior_cache.assumption(session.state)),
    unsat,
)
check_counterexample(
    "upper-layer hit still sends to the origin",
    session.constraints,
    And(hit, Or(session.state["cache_hit"], session.state["cache_miss_sent"] > 0,
                session.state["response_c_attempted"])),
    unsat,
)
check_counterexample(
    "reserved revalidation exceeds BFF, DB, or quota capacity",
    session.constraints,
    Or(previous["pool_occupied"] + previous["sent"] + revalidation > previous["pool_capacity"],
       previous["permit_bff_actual"] + previous["sent"] + revalidation > previous["permit_bff_limit"],
       previous["permit_db_actual"] + previous["sent"] + revalidation > previous["permit_db_limit"],
       previous["sent"] + revalidation > previous["quota_actual"]),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 各層のTTLを守っていても元データが期限切れになるか | SAT。三層がそれぞれ受信時刻からのTTLを守っていても、元取得時刻からの年齢が上限を超えます。 |
| 元時刻の上書きは第15章の前提を破るか | SAT。元のCacheメタデータが正確でも、上位層が受信時刻を元時刻として渡せます。 |
| 元時刻を引き継いだ場合はどうなるか | 元のA15が成立する場合、引き継ぎ後のA15違反はUNSATです。A16の下では実際の年齢・世代・無効化の違反もUNSATです。 |
| 再検証を独立に開始するとどうなるか | SAT。既存送信と同じBFF余力を別々に確保して合計上限を超え、第1章のG0とSC0を破れます。共有Quotaやpermitの前提・安全制約も破れます。 |
| 既存送信後の枠だけを使えばどうなるか | BFF、DB、Quotaの上限超過はUNSAT。前章までのA0、A3、A10を再検査します。 |

値と時刻が同一の時計基準で伝わり、予約の確認と更新が原子的に行われることが前提です。再検証は上位の期限切れから導く一回の集計判断で、複数層の通信遅延、無効化通知の配送、再検証完了後の解放や進行性は検証していません。

---
title: "10-2 合成・分析・検証 — permitの二重計上と解放順序"
---

:::message
STPAでBFFとサービスAのbulkhead、Deadline、Cancellationを合成します。Z3Pyで下位permit数が上限を超えず、release後に再利用できる条件を確認します。分析・検証の手順は専門的な内容です。設計判断は[10-3 設計判断](./10-concurrency-limiting-decisions)へ進んでください。
:::

## Loss、Hazard、安全制約

L10-1はサービスAの過負荷で必須情報が遅れること、L10-2はサービスAの枠の占有により後続のクライアントまで集約結果を待たされることです。H10-1はpermitの二重取得・二重計上、H10-2は下位だけ解放して上位を保持する状態、H10-3は必要な枠に余力があるのに実行可能な要求が待ち続ける状態です。SC10-1は各in-flightを一つのpermitで数える、SC10-2はcompletionまたはconfirmation後に下位・上位の順で解放する、SC10-3はサービス別poolを分離する、SC10-4は必要な各poolに余力があれば対象の要求に取得機会を設ける、です。

## UCA（4つのガイドワード）

| 制御器 | 制御対象 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|---|
| BFF Bulkhead | BFFでのリクエスト受付 | pool別permit・待機数 | 取得・解放 | BFF入口の同時実行 |
| Service A Bulkhead | サービスAでのリクエスト実行 | 実in-flight・confirmation | 完了・Cancellation確認 | サービスA実行枠 |
| DB Budget | サービスAから共有DBへの処理 | 共有流量・Partition負荷 | DB処理時間・枯渇 | DB向け同時流量 |
| Retry Controller | BFFからサービスAへの再送 | 元要求のpermit取得状態 | Timeout・再送結果 | 追加送信 |

| 制御アクション | 提供しない | 提供する | 早すぎる・遅すぎる・順序が違う | 早く止めすぎる・長く適用しすぎる |
|---|---|---|---|---|
| permitを与える | 必要な各poolに余力がある要求にもpermitを与えません。［H10-3］ | 容量超過で与え、H10-1になります。 | 実処理開始前に複数層へ重複付与します。［H10-1］ | 取消不能な処理へ長く保持します。［H10-2］ |
| permitを解放する | 後続要求が枯渇しH10-2になります。 | 二重解放で上限以上を許可します。［H10-1］ | completion・confirmation前に解放します。［H10-1］ | 下位だけを解放し、上位を保持します。［H10-2］ |
| サービス別poolを選ぶ | サービスA向けpoolに空きがあるのにサービスAへの送信が待ち続けます。［H10-3］ | サービスCの任意処理が必須のサービスAとサービスBのpoolを奪います。［H10-1］ | Deadline・優先度より先に共有poolを選びます。［H10-1］ | 障害後も同じpoolへ流し続けます。［H10-2］ |

## Loss Scenario

LS10-1ではRetryが同じ要求のpermitを二重取得し、サービスAの6枠を越える。LS10-2ではBFFがTimeoutで上位permitを解放するが、サービスAの処理は続き、実in-flightと認識値がずれる。LS10-3ではサービスA permitだけを解放しBFF permitを保持するため、後続のリクエストがサービスA向けの送信枠を取得できなくなる。LS10-4では局所poolを合算せず、各Replicaの6 permitsが共有DBへ同時に流れる。LS10-5ではpermitの解放後もBFF Bulkheadの占有数が更新されず、必要な各poolに実際には空きがあるのに後続要求が待ち続ける。［H10-3 → L10-2］

SC10-4の進行保証には公平な待ち行列などの追加条件が必要です。以下のモデルはその進行保証を検証しません。

## permitの観測と取得を送信判断に合成する

第8章では、BFFがTimeoutしてもサービスAの処理が続く場合を扱いました。BFF、サービスA、共有DBの各permitについて、実際に占有している数と送信側が観測した数を別に置きます。第9章までの送信案は、三つのpoolで観測した空き枠より多く開始できません。

Assumption A10は「各poolの観測数が実占有数と一致し、空き枠の確認と取得の間に別の取得・解放が割り込まないこと」です。G10は観測した空き枠以内に送信を制限すること、SC10は実際の占有数が各poolの上限を超えないことです。BFFの待機終了をサービスAの終了と取り違えると、A10を破り得ます。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 10` で第1章からの送信案を引き継いで実行します。

```python
from z3 import And, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample, check_guarantee

previous = session.state
bff_limit, service_limit, db_limit = Int("c10_bff_limit"), Int("c10_service_limit"), Int("c10_db_limit")
bff_actual, service_actual, db_actual = Int("c10_bff_actual"), Int("c10_service_actual"), Int("c10_db_actual")
bff_observed, service_observed, db_observed = Int("c10_bff_observed"), Int("c10_service_observed"), Int("c10_db_observed")


def apply_limits(amount, bff_used, service_used, db_used):
    amount = If(amount < bff_limit - bff_used, amount, bff_limit - bff_used)
    amount = If(amount < service_limit - service_used, amount, service_limit - service_used)
    return If(amount < db_limit - db_used, amount, db_limit - db_used)


naive_sent = apply_limits(previous["sent"], bff_observed, service_observed, db_observed)
naive = session.extend(
    "chapter 10: observed permit counts",
    [bff_limit > 0, service_limit > 0, db_limit > 0,
     bff_actual >= 0, bff_actual <= bff_limit,
     service_actual >= 0, service_actual <= service_limit,
     db_actual >= 0, db_actual <= db_limit,
     bff_observed >= 0, bff_observed <= bff_limit,
     service_observed >= 0, service_observed <= service_limit,
     db_observed >= 0, db_observed <= db_limit],
    {
        "permit_bff_limit": bff_limit, "permit_service_limit": service_limit,
        "permit_db_limit": db_limit, "permit_bff_actual": bff_actual,
        "permit_service_actual": service_actual, "permit_db_actual": db_actual,
        "permit_bff_observed": bff_observed, "permit_service_observed": service_observed,
        "permit_db_observed": db_observed, "sent": naive_sent,
        "limiter_admitted": naive_sent, "limiter_total_arrivals": naive_sent,
        "cancellation_retry_started": And(previous["cancellation_retry_started"],
                                            naive_sent > previous["retry_base_offered"]),
    },
).add_contract(
    ControllerContract(
        "A10: permit accounting",
        lambda s: And(s["permit_bff_observed"] == s["permit_bff_actual"],
                      s["permit_service_observed"] == s["permit_service_actual"],
                      s["permit_db_observed"] == s["permit_db_actual"]),
        lambda s: And(s["permit_bff_observed"] + s["sent"] <= s["permit_bff_limit"],
                      s["permit_service_observed"] + s["sent"] <= s["permit_service_limit"],
                      s["permit_db_observed"] + s["sent"] <= s["permit_db_limit"]),
        lambda s: And(s["permit_bff_actual"] + s["sent"] <= s["permit_bff_limit"],
                      s["permit_service_actual"] + s["sent"] <= s["permit_service_limit"],
                      s["permit_db_actual"] + s["sent"] <= s["permit_db_limit"]),
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": sat},
)

limit, in_flight = Int("c10_shared_limit"), Int("c10_shared_inflight")
first, second = Int("c10_first_allocation"), Int("c10_second_allocation")
check_counterexample(
    "LS10-1: independent allocations exceed a shared permit limit",
    [limit > 0, in_flight >= 0, in_flight < limit, first > 0, second > 0,
     first <= limit - in_flight, second <= limit - in_flight],
    in_flight + first + second > limit,
    sat,
    [limit, in_flight, first, second],
)
check_counterexample(
    "LS10-2: early release undercounts the still-running service",
    [*naive.constraints, previous["cancellation_running"],
     service_actual == service_limit, service_observed < service_actual],
    service_actual + naive_sent > service_limit,
    sat,
    [service_limit, service_actual, service_observed, naive_sent],
)

sent = apply_limits(previous["sent"], bff_actual, service_actual, db_actual)
session = naive.extend(
    "chapter 10: atomic permit accounting",
    [],
    {
        "permit_bff_observed": bff_actual, "permit_service_observed": service_actual,
        "permit_db_observed": db_actual, "sent": sent,
        "limiter_admitted": sent, "limiter_total_arrivals": sent,
        "cancellation_retry_started": And(previous["cancellation_retry_started"],
                                            sent > previous["retry_base_offered"]),
    },
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat},
)
check_counterexample(
    "LS10-3: BFF permits retained after service release block new work",
    [*session.constraints, previous["sent"] > 0,
     bff_actual == bff_limit, service_actual == 0],
    sent == 0,
    sat,
    [bff_limit, bff_actual, service_actual, previous["sent"]],
)
check_counterexample(
    "LS10-4: independent replica work exceeds shared DB permits",
    [limit > 0, in_flight >= 0, in_flight < limit, first > 0, second > 0,
     first <= limit - in_flight, second <= limit - in_flight],
    in_flight + first + second > limit,
    sat,
    [limit, in_flight, first, second],
)
check_counterexample(
    "atomic permit allocation exceeds a pool limit",
    session.constraints,
    Or(bff_actual + sent > bff_limit, service_actual + sent > service_limit,
       db_actual + sent > db_limit),
    unsat,
)

confirmed = And(previous["cancellation_confirmed"], previous["cancellation_same_attempt"])
released = If(And(confirmed, service_actual > 0), service_actual - 1, service_actual)
confirmation_contract = next(c for c in session.contracts if c.name == "A8: cancellation confirmation")
check_counterexample(
    "a running service releases a permit under truthful confirmation",
    [*session.constraints, previous["cancellation_running"],
     confirmation_contract.assumption(session.state)],
    released < service_actual,
    unsat,
)
check_counterexample(
    "confirmed completion fails to release one occupied permit",
    [service_actual > 0, confirmed],
    released != service_actual - 1,
    unsat,
)
check_guarantee(
    "an unconfirmed service retains its permit",
    [service_actual > 0],
    Not(confirmed),
    released == service_actual,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 同じ空き枠を別々に取得すると合算上限を超えるか | SAT。各取得が独立に同じ残余枠以下でも、合計は超え得ます。 |
| Timeout後も実処理が続いているのに解放済みと数えるとどうなるか | SAT。サービスAの実上限に達していても追加送信できます。 |
| 正確な占有数を使い、確認と取得を一緒に行うとどうなるか | A10とSC10の違反はUNSAT。BFF・サービスA・共有DBの三つの枠を同じ送信数に適用します。 |
| 下位だけ解放し、BFFの枠を保持するとどうなるか | SAT。サービスAに余力があってもBFFの空き枠がなければ次の送信を開始できません。 |
| 未確認の処理のpermitを解放するか | UNSAT。同じ試行のconfirmationが実終了を示す前提では、処理中の早すぎる解放もUNSATです。 |

取得の原子性はモデルの境界条件で、分散したpool間の実装や障害時の補償処理を検証したわけではありません。サービスAの複数Replicaが共有DBを使う場合、全Replicaの使用量が同じDB予算に計上される必要があります。サービス別poolの実際の分離と優先度別予約は、この章のモデルには含めていません。

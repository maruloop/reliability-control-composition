---
title: "22-2 合成・分析・検証 — Slow Startと下流負荷"
---

:::message
新Replicaの重みを増やすLBと、DB負荷を受けるCacheをSTPAで分析します。Z3Pyで配分の観測、増加幅、Cold CacheのDB流量と共有枠を検証します。分析・検証の手順は専門的な内容です。設計判断は[22-3 設計判断](./22-slow-start-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L22-1 | Slow Start中の過負荷でサービスAの応答が遅れる。 | H22-1　Cold Cacheへの重みがDBのBudgetを超える。 | SC22-1　重み増加はDB流量とin-flight上限を満たすときだけ行う。 |
| L22-2 | 追加Replicaが永遠に使われず容量を失う。 | H22-2　悪化後も重みを増やさず、回復後も増やさない。 | SC22-2　停止条件と再開条件を観測可能にする。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Cache Warming | Keyが温まったか | hit/miss | 限定Keyを先に取得 |
| LB Slow Start | 新Replicaの処理能力 | 重み、DB待ち、拒否 | 送信重みを増減 |
| Rate Limiter | 局所受付予算 | admitted/rejected | Replica受付を制限 |

DBは負荷を観測するが、重みを変更するのはLBです。

LBはReady Replicaへ重みを配り、CacheはhitならDBを読まずmissなら読む。Rate LimiterはReplica局所の受付を制限し、Autoscalerは拒否とDB待ちを入力にする。LBが「Readyなら通常容量」と認識するとCold Cacheを過小評価する。

## 3. UCAとLoss Scenario

### CA22-1　新Replicaへの重みを増やす

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 温まったReplicaがあるのに追加容量を使わない。 | H22-2 |
| 提供する | Cold Cacheへ通常重みを与えDB Budgetを超える。 | H22-1 |
| 早すぎる・遅すぎる・順序が違う | hit率やDB待ち時間の観測前に増量する。 | H22-1 |
| 早く止めすぎる・長く適用しすぎる | 一時的な遅延で固定減量し、回復後も戻さない。 | H22-2 |

### CA22-2　Cache missをDBへ送る

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 必須のサービスAとサービスBの情報を古いまま返す。 | H22-2 |
| 提供する | Hot KeyのmissをDBへ集中させる。 | H22-1 |
| 早すぎる・遅すぎる・順序が違う | Warming前に送る、または回復後も送らない。 | H22-1、H22-2 |
| 早く止めすぎる・長く適用しすぎる | 低重みを固定して利用可能なReplicaを遊休化する。 | H22-2 |



LS22-1　Readyと同時に通常重みを割り当て、missが増えDB遅延がCBへ返る。［CA22-1提供する／Cold状態のFeedback欠落 → H22-1 → L22-1］
LS22-2　DB遅延を新ReplicaのCPUが表さず、LBが重みを増やし続ける。［CA22-1早すぎる／DB負荷観測の範囲不足 → H22-1 → L22-1］
LS22-3　悪化時の減重みが全Replicaの流量を旧Replicaへ寄せ、別のHotspotを作る。［CA22-1早く止めすぎる／再配分の影響未観測 → H22-2 → L22-1］

## 4. Slow StartをReadinessと共有枠に合成する

第21章のReady判定と第20章までの予約を引き継ぎます。LBの重みは、この期間に新Replicaへ配分する要求数に換算して表します。換算値と実際に到着する数は別々に置き、重み・需要からの換算が正確に行われることを仮定する場合と、そうでない場合を区別します。

A22はLBが予想した配分数が実際の配分数以上で、DB残余枠の観測が実際を過大評価しないことです。G22は観測したDB枠と一周期の増加上限に配分案を収め、悪化時は増やさないことです。SC22は実際にCold Cacheへ届くDB負荷を先行送信後の共有枠以内に抑えることです。

最初はReadyだけを理由に要求された配分を与えます。次にReplica別のCold Cache上限、DB枠と増加幅を使い、さらにCB・Deadline・Throttle・Admissionを通してから、BFF・サービスA・DB permit、共有Quotaと優先度別予約の残余を原子的に取得します。これによりLBの予測が外れても、取得できた枠を超えて送信しません。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 22` で先行章を含めて実行します。ここで重みの換算値、流量、枠は同じ期間の要求数です。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample
from verification.z3_model.components import priority_headroom

previous = session.state
offered, requested, actual_load = Int("c22_offered"), Int("c22_requested"), Int("c22_actual_load")
observed_free = Int("c22_observed_db_free")
old_weight, max_increase = Int("c22_previous_allocation"), Int("c22_max_increase")
cold_limit = Int("c22_cold_replica_limit")
new_replica_id = Int("c22_new_replica_id")
feedback_bad = Bool("c22_feedback_bad")
ready = previous["readiness_ready"]
can_send = And(ready, previous["scale_new_allowed"])
old_new = previous["scale_new_db"]
base_sent = previous["sent"] - old_new
base_admitted = previous["limiter_admitted"] - old_new
base_arrivals = previous["limiter_total_arrivals"] - old_new
base_held = previous["scale_other_held"] + old_new
new_critical = previous["scale_new_critical"]
base_critical_admitted = previous["priority_critical_admitted"] - If(new_critical, old_new, 0)
base_normal_admitted = previous["priority_normal_admitted"] - If(new_critical, 0, old_new)
base_critical_offered = previous["priority_critical_offered"] - If(new_critical, old_new, 0)
base_normal_offered = previous["priority_normal_offered"] - If(new_critical, 0, old_new)


def minimum(left, right):
    return If(left < right, left, right)


def available(reserve_existing):
    existing = base_sent if reserve_existing else 0
    bounds = (previous["pool_capacity"] - previous["pool_occupied"] - existing,
              previous["permit_bff_limit"] - previous["permit_bff_actual"] - existing,
              previous["permit_service_limit"] - previous["permit_service_actual"] - existing,
              previous["permit_db_limit"] - previous["permit_db_actual"] - existing,
              previous["quota_actual"] - existing,
              previous["throttle_limit"] - base_sent,
              previous["limiter_budget"] - base_admitted,
              previous["limiter_frontdoor_capacity"] - base_arrivals,
              previous["replica_observed"] - base_sent,
              If(previous["panic"], previous["panic_budget"] - base_sent, base_held),
              base_held)
    if reserve_existing:
        bounds += (priority_headroom(previous, base_critical_admitted,
                                     base_normal_admitted, new_critical),)
    value = bounds[0]
    for bound in bounds[1:]:
        value = minimum(value, bound)
    return value


raw_free = available(False)
safe_free = available(True)


def connect(plan, actual, atomic):
    return {
        "slowstart_plan": plan, "slowstart_actual": actual,
        "slowstart_requested": requested, "slowstart_input_load": actual_load,
        "slowstart_observed_free": observed_free, "slowstart_actual_free": safe_free,
        "slowstart_old_weight": old_weight, "slowstart_max_increase": max_increase,
        "slowstart_cold_limit": cold_limit,
        "slowstart_input_replica": new_replica_id, "slowstart_target_replica": new_replica_id,
        "slowstart_feedback_bad": feedback_bad,
        "readiness_new_db": actual, "scale_new_db": actual,
        "priority_critical_admitted": base_critical_admitted + If(new_critical, actual, 0),
        "priority_normal_admitted": base_normal_admitted + If(new_critical, 0, actual),
        "priority_critical_offered": base_critical_offered + If(new_critical, actual, 0),
        "priority_normal_offered": base_normal_offered + If(new_critical, 0, actual),
        "scale_current_flow": base_sent + actual,
        "scale_other_held": base_held - actual,
        "sent": base_sent + actual,
        "limiter_admitted": base_admitted + actual,
        "limiter_total_arrivals": base_arrivals + actual,
    }


naive_plan = If(can_send, requested, 0)
naive_actual = If(can_send, minimum(actual_load, raw_free), 0)
naive = session.extend(
    "chapter 22: immediate traffic on readiness",
    [offered >= 0, requested >= 0, requested <= offered,
     actual_load >= 0, actual_load <= offered, observed_free >= 0,
     old_weight >= 0, max_increase >= 0, cold_limit >= 0],
    connect(naive_plan, naive_actual, False),
).add_contract(
    ControllerContract(
        "A22: slow-start traffic and capacity observation",
        lambda s: And(s["slowstart_input_load"] <= s["slowstart_plan"],
                      s["slowstart_observed_free"] <= s["slowstart_actual_free"]),
        lambda s: And(s["slowstart_target_replica"] == s["slowstart_input_replica"],
                      s["slowstart_plan"] <= s["slowstart_observed_free"],
                      s["slowstart_plan"] <= s["slowstart_cold_limit"],
                      s["slowstart_plan"] <= s["slowstart_old_weight"] + s["slowstart_max_increase"],
                      Implies(s["slowstart_feedback_bad"],
                              s["slowstart_plan"] <= s["slowstart_old_weight"]),
                      Implies(Not(s["readiness_ready"]), s["slowstart_plan"] == 0)),
        lambda s: And(s["slowstart_actual"] <= s["slowstart_actual_free"],
                      s["slowstart_actual"] <= s["slowstart_cold_limit"],
                      Implies(Not(s["readiness_ready"]), s["slowstart_actual"] == 0)),
    )
)
assumptions_sat = {
    "A2: admission budget", "A4: health evidence",
    "A5: registration and readiness feedback", "A6: retry replay safety", "A7: throttle feedback",
    "A8: cancellation confirmation", "A9: deadline observation and estimate",
    "A11: hedge failure-domain observation", "A12: priority capacity observation",
    "A13: response result observation", "A14: fallback metadata and failure observation",
    "A15: cache metadata observation", "A16: layered origin observation",
    "A17: stale metadata and failure observation", "A18: negative result and invalidation observation",
    "A19: coalescing registry and waiter observation", "A20a: CPU demand proxy",
    "A20b: upstream demand observation", "A21: readiness observation",
    "A22: slow-start traffic and capacity observation",
}
safety_sat = assumptions_sat - {"A6: retry replay safety"}
safety_sat |= {"A0: BFF pool capacity", "A3: quota observation", "A10: permit accounting"}


def check_all(composition, unsafe):
    names = [contract.name for contract in composition.contracts]
    a_sat = assumptions_sat
    g_sat = {"A4: health evidence"}
    if unsafe:
        g_sat |= {"A0: BFF pool capacity", "A3: quota observation",
                  "A10: permit accounting", "A12: priority capacity observation",
                  "A22: slow-start traffic and capacity observation"}
    s_sat = safety_sat if unsafe else safety_sat - {
        "A0: BFF pool capacity", "A3: quota observation", "A10: permit accounting",
        "A22: slow-start traffic and capacity observation",
    }
    composition.check_contracts(
        {name: sat if name in a_sat else unsat for name in names},
        {name: sat if name in g_sat else unsat for name in names},
        {name: sat if name in s_sat else unsat for name in names},
    )


check_all(naive, True)
check_counterexample(
    "LS22-1: ready cold replica exceeds remaining shared capacity",
    [*naive.constraints, actual_load == requested, observed_free == safe_free],
    naive_actual > safe_free,
    sat,
    [offered, requested, actual_load, observed_free, safe_free, naive_actual],
)
check_counterexample(
    "example: 200 of 1000 requests exceed a remaining DB budget of 100",
    [*naive.constraints, offered == 1000, requested == 200, actual_load == 200,
     observed_free == 100, safe_free == 100, naive_actual == 200],
    naive_actual > safe_free,
    sat,
    [offered, requested, actual_load, observed_free, safe_free, naive_actual],
)
check_counterexample(
    "LS22-2: weight increases despite bad feedback",
    naive.constraints,
    And(feedback_bad, naive_plan > old_weight),
    sat,
    [old_weight, naive_plan],
)

step_limit = If(feedback_bad, old_weight, old_weight + max_increase)
plan = If(can_send, minimum(minimum(minimum(requested, observed_free),
                                    step_limit), cold_limit), 0)
actual = If(can_send, minimum(minimum(actual_load, plan), safe_free), 0)
session = naive.extend(
    "chapter 22: bounded increase and atomic shared reservation",
    [],
    connect(plan, actual, True),
)
check_all(session, False)
contract = session.contracts[-1]
check_counterexample(
    "bad feedback still increases the allocation",
    [*session.constraints, feedback_bad],
    plan > old_weight,
    unsat,
)
priority_contract = next(c for c in session.contracts if c.name == "A12: priority capacity observation")
check_counterexample(
    "slow-start traffic violates a previously valid priority reservation",
    [*session.constraints, priority_contract.assumption(session.state)],
    Not(priority_contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "cold-cache allocation exceeds actual shared capacity",
    session.constraints,
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "limiting cold traffic changes the replica identity",
    session.constraints,
    session.state["slowstart_target_replica"] != session.state["slowstart_input_replica"],
    unsat,
)
check_counterexample(
    "cold replica exceeds its own allocation limit",
    session.constraints,
    actual > cold_limit,
    unsat,
)
check_counterexample(
    "traffic observation assumption can fail despite the admission guard",
    session.constraints,
    Not(contract.assumption(session.state)),
    sat,
)
check_counterexample(
    "ready cold replica can receive a positive bounded allocation",
    session.constraints,
    actual > 0,
    sat,
    [requested, actual_load, observed_free, safe_free, plan, actual],
)
```

| 問い | 結果と条件 |
| --- | --- |
| Readyと同時に通常配分を与えるとどうなるか | SAT。配分と残余枠の観測が正確でも、実流量が既存送信後のDB枠を超え得ます。需要1,000・配分200・残余100の例もSATです。 |
| 悪いFeedbackを無視して配分を増やせるか | SAT。採用した増加停止条件の下ではUNSATです。 |
| Replica別のCold Cache上限を超えるか | UNSAT。共有DB枠とは別にReplicaごとの上限を適用します。 |
| 配分案とDB枠の観測は常に正確か | A22違反はSATのままです。実送信前の原子的な取得は、その前提が破れても実負荷を残余枠以内にします。 |
| ReadyでないReplicaへCold Cache負荷を送るか | SC22違反はUNSAT。第21章の準備状態が正しいという条件は別に必要です。 |
| 制御が常にゼロ配分になるのではないか | 正の配分が可能な例はSATです。ただし回復後に必ず増えるという進行性は示していません。 |

このモデルの重みは一定期間の要求数への換算値で、LBの確率的配分や均等性そのものは検証していません。共有枠の原子的な予約と、同じ期間・単位での計測が必要です。Hot Key・Partition別の偏りや、複数周期での回復はモデル外です。

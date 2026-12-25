---
title: "24-2 合成・分析・検証 — DrainとRetryの境界"
---

:::message
Scale In、LB、Connection Draining、BFFのRetryをSTPAで合成します。Z3PyでEndpoint観測、猶予、Cancellation確認とRetryの予算を検証します。分析・検証の手順は専門的な内容です。設計判断は[24-3 設計判断](./24-connection-draining-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L24-1 | 実行中処理が切断され、ユーザーが失敗する。 | H24-1　Drain中に新規受付または即時切断を行う。 | SC24-1　新規受付を止め、期限内の処理を完了させる。 |
| L24-2 | 切断を通常障害と誤認しRetryが負荷を増やす。 | H24-2　停止理由を失敗理由から区別しない。 | SC24-2　Draining理由と残りDeadlineを伝える。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Autoscaler | Replicaを減らしても処理が残る | in-flight数 | Drain開始 |
| LB | 除外後は新規送信しない | Endpoint状態 | 候補から除外 |
| Replica | 処理が期限内に終わる | Deadline・Cancellation | 完了・取消し・終了 |

BFFは停止理由を観測し、通常障害と区別してRetryの有無を決めます。

AutoscalerがDrainを開始し、LBは候補から外す。Replicaはin-flight処理を追跡し、BFFは応答理由に応じてRetryを選ぶ。Endpoint情報の遅れは新規送信をDrain中へ戻す。Process Modelの「候補外」と「接続終了」は別時刻である。

## 3. UCAとLoss Scenario

### CA24-1　新規送信を止める

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Drain中Replicaへ新規要求を送り続ける。 | H24-1 |
| 提供する | 既存のサービスAとサービスBの処理まで即時切断する。 | H24-1、H24-2 |
| 早すぎる・遅すぎる・順序が違う | LB除外前に接続を閉じる、または除外後もEndpointを使う。 | H24-1 |
| 早く止めすぎる・長く適用しすぎる | 必須処理を早期終了、または停止を無期限に待つ。 | H24-1、H24-2 |

### CA24-2　Retryを開始する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Deadline内で救える一時的停止を再試行しない。 | H24-2 |
| 提供する | Drain理由を障害と誤認して重複処理を始める。 | H24-2 |
| 早すぎる・遅すぎる・順序が違う | Cancellation確認前、またはDeadline後に再送する。 | H24-2 |
| 早く止めすぎる・長く適用しすぎる | Retry Budgetを使い切る、または停止後も再送する。 | H24-2 |



LS24-1　LBの除外が遅れ、Drain中Replicaが新規要求を受け、接続を閉じてBFFのRetryを誘発する。［CA24-1提供しない／Endpoint観測の遅延 → H24-1、H24-2 → L24-1、L24-2］
LS24-2　期限を超えた処理が下流で続き、BFFが再送して二重のDB処理を作る。［CA24-2提供する／停止理由とCancellation状態の欠落 → H24-2 → L24-2］

## 4. Drainを送信、Cancellation、Retryに合成する

第23章までのScale InまたはRestartが停止対象のReplicaを生んだ場合にDrainを開始します。LBが見ているEndpoint状態と、実際のDrain状態を分けます。既存処理の実行状態とCancellation確認は第8章から引き継ぎます。猶予が残る間は強制終了せず、猶予後は処理中と観測された場合に停止を指示し、その指示と実際の処理終了を区別します。

A24はLBと停止理由の観測が実際のDrain状態に一致し、Cancellation確認が同じ試行の終了を示すことです。G24はDrain中の新規受付を防ぎ、猶予後のRetryに理由、同一試行の確認、Deadline、共有Budgetと冪等性を要求することです。SC24は実行中の処理を猶予前に強制終了せず、その処理が残っている間は重複Retryを開始しないことです。

LBが古い場合でもReplica自身が新規受付を拒否する構成を採用します。拒否された対象分は共通の送信数と元の優先度クラスから外して保留に戻します。対象分とRetryはそれぞれ重要または通常の一つのクラスとします。Retryを開始する場合は同じCB、Deadline、Throttle、Admission、共有Quotaとpermitを通し、第6章のRetry・Hedge共有Budget、第8章の確認条件、第12章の優先度別予約にも加算します。ここでは、対象に割り当てた送信のうち拒否された分だけを戻し、別Replicaへの再配分は表しません。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 24` で第1章から累積して実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample
from verification.z3_model.components import priority_headroom

previous = session.state
elapsed, grace = Int("c24_elapsed"), Int("c24_grace")
targeted = Int("c24_targeted_requests")
target_critical = Bool("c24_target_is_critical")
retry_critical = Bool("c24_retry_is_critical")
observed_drain = Bool("c24_observed_draining")
observed_reason = Bool("c24_observed_drain_reason")
observed_running = Bool("c24_observed_running")
draining = Or(previous["scale_down"], previous["liveness_restart"])
running = previous["cancellation_running"]
expired = elapsed >= grace
lb_target = If(And(draining, Not(observed_drain)), targeted, 0)


def minimum(left, right):
    return If(left < right, left, right)


def connect(drop, retry, force, failure_counted):
    base_sent = previous["sent"] - drop
    removed_new = If(target_critical == previous["scale_new_critical"],
                     minimum(previous["scale_new_db"], drop), 0)
    new_db = previous["scale_new_db"] - removed_new
    total = base_sent + retry
    return {
        "drain_active": draining, "drain_observed": observed_drain,
        "drain_reason_observed": observed_reason,
        "drain_actual_running": running, "drain_observed_running": observed_running,
        "drain_expired": expired, "drain_target_admitted": lb_target - drop,
        "drain_retry_started": retry > 0, "drain_force": force,
        "drain_failure_counted": failure_counted,
        "sent": total,
        "limiter_admitted": previous["limiter_admitted"] - drop + retry,
        "limiter_total_arrivals": previous["limiter_total_arrivals"] - drop + retry,
        "scale_current_flow": total,
        "scale_other_held": previous["scale_other_held"] + drop - retry,
        "scale_new_db": new_db, "readiness_new_db": new_db, "slowstart_actual": new_db,
        "priority_critical_admitted": previous["priority_critical_admitted"] -
            If(target_critical, drop, 0) + If(retry_critical, retry, 0),
        "priority_normal_admitted": previous["priority_normal_admitted"] -
            If(target_critical, 0, drop) + If(retry_critical, 0, retry),
        "priority_critical_offered": previous["priority_critical_offered"] -
            If(target_critical, drop, 0) + If(retry_critical, retry, 0),
        "priority_normal_offered": previous["priority_normal_offered"] -
            If(target_critical, 0, drop) + If(retry_critical, 0, retry),
        "retry_permitted": previous["retry_permitted"] + retry,
        "cancellation_retry_started": Or(previous["cancellation_retry_started"], retry > 0),
    }


naive_retry = If(And(draining, expired, previous["scale_other_held"] > 0), 1, 0)
naive = session.extend(
    "chapter 24: stale endpoint and unconfirmed drain retry",
    [elapsed >= 0, grace > 0, targeted >= 0, targeted <= previous["sent"],
     targeted <= If(target_critical, previous["priority_critical_admitted"],
                    previous["priority_normal_admitted"])],
    connect(0, naive_retry, draining, And(draining, Not(observed_reason))),
).add_contract(
    ControllerContract(
        "A24: drain and cancellation observation",
        lambda s: And(s["drain_observed"] == s["drain_active"],
                      s["drain_reason_observed"] == s["drain_active"],
                      s["drain_observed_running"] == s["drain_actual_running"],
                      Implies(s["cancellation_confirmed"],
                              And(s["cancellation_same_attempt"], Not(s["drain_actual_running"])))),
        lambda s: And(
            Implies(s["drain_active"], s["drain_target_admitted"] == 0),
            Implies(s["drain_retry_started"],
                    And(s["drain_expired"], s["drain_reason_observed"],
                        s["timeout_expired"], s["cancellation_confirmed"],
                        s["cancellation_same_attempt"], s["retry_safe_replay"],
                        s["retry_permitted"] + s["hedge_permitted"] <= s["retry_budget"])),
            Implies(s["drain_force"], s["drain_expired"]),
            Not(s["drain_failure_counted"])),
        lambda s: And(
            Implies(s["drain_active"], s["drain_target_admitted"] == 0),
            Implies(s["drain_retry_started"], Not(s["drain_actual_running"])),
            Implies(s["drain_force"], s["drain_expired"]),
            Not(s["drain_failure_counted"])),
    )
)
assumptions_sat = {
    "A2: admission budget", "A4: health evidence", "A5: registration and readiness feedback",
    "A6: retry replay safety", "A7: throttle feedback", "A8: cancellation confirmation",
    "A9: deadline observation and estimate", "A11: hedge failure-domain observation",
    "A12: priority capacity observation", "A13: response result observation",
    "A14: fallback metadata and failure observation", "A15: cache metadata observation",
    "A16: layered origin observation", "A17: stale metadata and failure observation",
    "A18: negative result and invalidation observation", "A19: coalescing registry and waiter observation",
    "A20a: CPU demand proxy", "A20b: upstream demand observation", "A21: readiness observation",
    "A22: slow-start traffic and capacity observation", "A23: liveness progress observation",
    "A24: drain and cancellation observation",
}
safety_sat = assumptions_sat - {"A6: retry replay safety", "A22: slow-start traffic and capacity observation"}


def check_all(composition, unsafe):
    names = [contract.name for contract in composition.contracts]
    g_sat = {"A4: health evidence"}
    s_sat = set(safety_sat)
    if unsafe:
        g_sat |= {"A0: BFF pool capacity", "A2: admission budget", "A3: quota observation",
                  "A5: registration and readiness feedback", "A6: retry replay safety",
                  "A7: throttle feedback", "A8: cancellation confirmation",
                  "A9: deadline observation and estimate", "A10: permit accounting",
                  "A12: priority capacity observation", "A24: drain and cancellation observation"}
        s_sat |= {"A0: BFF pool capacity", "A3: quota observation", "A6: retry replay safety",
                  "A10: permit accounting"}
    composition.check_contracts(
        {name: sat if name in assumptions_sat else unsat for name in names},
        {name: sat if name in g_sat else unsat for name in names},
        {name: sat if name in s_sat else unsat for name in names},
    )


check_all(naive, True)
check_counterexample(
    "LS24-1: stale LB endpoint sends to a draining replica",
    naive.constraints,
    lb_target > 0,
    sat,
    [elapsed, grace, targeted, observed_drain, lb_target],
)
check_counterexample(
    "LS24-2: retry overlaps a still-running operation",
    naive.constraints,
    And(naive_retry > 0, running),
    sat,
    [elapsed, grace, running, naive_retry],
)
check_counterexample(
    "drain force-stops running work before grace",
    naive.constraints,
    And(draining, running, elapsed < grace),
    sat,
)

drop = lb_target
base_sent = previous["sent"] - drop
base_admitted = previous["limiter_admitted"] - drop
base_arrivals = previous["limiter_total_arrivals"] - drop
base_held = previous["scale_other_held"] + drop
base_critical = previous["priority_critical_admitted"] - If(target_critical, drop, 0)
base_normal = previous["priority_normal_admitted"] - If(target_critical, 0, drop)
headrooms = (
    previous["pool_capacity"] - previous["pool_occupied"] - base_sent,
    previous["permit_bff_limit"] - previous["permit_bff_actual"] - base_sent,
    previous["permit_service_limit"] - previous["permit_service_actual"] - base_sent,
    previous["permit_db_limit"] - previous["permit_db_actual"] - base_sent,
    previous["quota_actual"] - base_sent,
    previous["throttle_limit"] - base_sent,
    previous["limiter_budget"] - base_admitted,
    previous["limiter_frontdoor_capacity"] - base_arrivals,
    previous["replica_observed"] - base_sent,
    If(previous["panic"], previous["panic_budget"] - base_sent, 1),
    priority_headroom(previous, base_critical, base_normal, retry_critical),
)
retry_allowed = And(
    draining, expired, observed_reason, previous["timeout_expired"],
    previous["cancellation_confirmed"], previous["cancellation_same_attempt"],
    previous["retry_safe_replay"],
    previous["retry_permitted"] + previous["hedge_permitted"] < previous["retry_budget"],
    Not(previous["cb_applied_open"]), previous["health_selected_eligible"],
    previous["panic_selected_available"],
    previous["deadline_actual_remaining"] >= previous["deadline_estimated_cost"] + previous["deadline_reserve"],
    base_held > 0, *[headroom >= 1 for headroom in headrooms],
)
retry = If(retry_allowed, 1, 0)
force = And(draining, expired, observed_running)
session = naive.extend(
    "chapter 24: server admission guard and confirmed retry",
    [],
    connect(drop, retry, force, False),
)
check_all(session, False)
contract = session.contracts[-1]
check_counterexample(
    "a draining replica admits a new request despite the server guard",
    session.constraints,
    And(draining, session.state["drain_target_admitted"] > 0),
    unsat,
)
check_counterexample(
    "retry overlaps running work under truthful cancellation feedback",
    [*session.constraints, contract.assumption(session.state)],
    And(retry > 0, running),
    unsat,
)
priority_contract = next(c for c in session.contracts if c.name == "A12: priority capacity observation")
check_counterexample(
    "drain retry violates a previously valid priority reservation",
    [*session.constraints, priority_contract.assumption(session.state)],
    Not(priority_contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "retry exceeds the shared retry and hedge budget",
    session.constraints,
    session.state["retry_permitted"] + session.state["hedge_permitted"] > session.state["retry_budget"],
    unsat,
)
check_counterexample(
    "running drain work receives no stop request after grace",
    [*session.constraints, contract.assumption(session.state), draining, expired, running],
    Not(force),
    unsat,
)
check_counterexample(
    "unconfirmed downstream work continues after grace",
    [*session.constraints, contract.assumption(session.state), draining, expired,
     running, Not(previous["cancellation_confirmed"])],
    And(force, retry == 0),
    sat,
)
check_counterexample(
    "a confirmed drain retry can use the remaining shared budget",
    [*session.constraints, contract.assumption(session.state)],
    retry > 0,
    sat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| LBのEndpointが古いとどうなるか | SAT。Drain中のReplicaに新規要求を送り得ます。Replica自身の受付拒否を加えると、この受付はUNSATです。 |
| 猶予後のRetryは既存処理と重なるか | 確認前に開始するモデルではSATです。同一試行のCancellation確認が正しいというA24の下では、採用したRetryとの重複はUNSATです。 |
| 猶予後の停止指示は処理終了を意味するか | いいえ。指示後も下流処理が続き、確認されない例がSATです。その間はRetryを開始しません。 |
| RetryとHedgeの共有Budgetは守られるか | 上限超過はUNSAT。同じCB、Deadline、Admission、Quotaとpermitにも送信数を反映します。 |
| 確認済みのRetryを実際に開始できるか | A24と各予算を満たす条件でSAT。進行や確認の配送を保証するものではありません。 |

Drain開始と猶予は一回の判断として表し、LB更新、停止指示やCancellationの配送、実行中処理の実際の終了、停止後の別Replicaへの配分を保証しません。停止理由の分類と、同一試行についての確認は実装で検証する必要があります。

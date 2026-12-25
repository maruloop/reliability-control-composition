---
title: "25-2 合成・分析・検証 — 新旧Replicaの契約をそろえる"
---

:::message
Rolling Update中のReadiness、Slow Start、Draining、CBの観測をSTPAで分析します。Z3Pyで世代別の応答分類、CBへのFeedback、Ready容量とDrainの順序を検証します。分析・検証の手順は専門的な内容です。設計判断は[25-3 設計判断](./25-rolling-update-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L25-1 | 更新中に提供可能な機能をCBが遮断する。 | H25-1　旧新Replicaの同じ `503` の意味が違う。 | SC25-1　応答分類と理由契約を世代間で互換にする。 |
| L25-2 | 更新でReady容量が不足する。 | H25-2　旧ReplicaをDrainする前に新Replicaが実処理可能でない。 | SC25-2　最小Ready数とDrain期限を同時に満たす。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Deployment | 新Replicaが互換でReady | Probe・契約検査 | 新旧の台数を変更 |
| LB | 世代別に処理能力が違う | 重み・遅延 | 新Replicaへ段階配分 |
| BFFのCB | 応答理由が世代間で同じ意味 | status・reason | 失敗分類・遮断 |

サービスAの所有者が契約を公開し、BFFの所有者が分類を更新します。

Deployment Controllerが新Replicaを作り、Readinessが候補参加を決め、LBがSlow Startする。旧ReplicaにはDrainを命じる。BFFのCBは両世代の結果を一つの観測窓で分類する。Process Modelが世代を持たないと、理由コードの差を失う。

## 3. UCAとLoss Scenario

### CA25-1　新ReplicaをReadyにする

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 互換確認済みの新Replicaを候補に加えない。 | H25-2 |
| 提供する | 理由コードやCB分類が旧Replicaと異なるままReadyにする。 | H25-1 |
| 早すぎる・遅すぎる・順序が違う | Contract CheckやWarming前にReadyを返す。 | H25-1、H25-2 |
| 早く止めすぎる・長く適用しすぎる | 検証前に旧ReplicaをDrain、または新世代を低重みのまま固定する。 | H25-2 |

### CA25-2　旧ReplicaをDrainする

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 更新失敗後も旧Replicaを安全に残さない。 | H25-2 |
| 提供する | 新Replicaの容量・互換性確認前に旧Replicaを外す。 | H25-2 |
| 早すぎる・遅すぎる・順序が違う | maxUnavailableを先に適用し、Ready数を下げる。 | H25-2 |
| 早く止めすぎる・長く適用しすぎる | Rollbackに必要な旧Replicaを削除、または旧版を残し続ける。 | H25-1、H25-2 |



LS25-1　旧Replicaが理由なし `503`、新Replicaが正常拒否理由を返す。CBが両方を障害として数え、サービスA全体をOPENにする。［CA25-1提供する／世代別契約の観測欠落 → H25-1 → L25-1］
LS25-2　maxUnavailableの設定で旧Replicaを先にDrainし、新ReplicaのCache準備前に負荷が集中する。［CA25-2早すぎる／Ready数とWarmingの観測欠落 → H25-2 → L25-2］
LS25-3　Rollbackで旧Replicaを戻すが、旧契約の分類をCBが既に変更している。更新の巻戻しが別の遮断を作る。［CA25-1長く適用しすぎる／世代認識の欠落 → H25-1 → L25-1］

## 4. 世代別の応答と更新順序を合成する

第24章までの構成に、旧Replicaと新Replicaの同じ `503` に対する意味を追加します。ここでは各世代の意味を「実行後の障害」または「正常な受付拒否」の二値で表します。一つの完了結果を第1章のCB観測窓へ加え、CBが開けば共通の送信数、Admission、優先度別受付、HedgeとDrain Retryの開始判断を更新します。以前に完了した応答とAutoscalerの過去の判断は、その時点の結果として残します。新しい流量から次のScale Inを再判断する周期は含めません。

A25は選択世代、両世代の分類、互換性、Ready数、実行中処理と需要の観測が正しいことです。G25は互換性と新ReplicaのReadyを確認してから新世代を選び、分類を正規化し、旧ReplicaのDrain前に残るReady数・需要・処理状態を確認することです。SC25は実際の意味をCBへ誤伝達せず、実際のReady容量を不足させず、猶予前の実行中処理を切らないことです。

最初は旧世代の分類を全世代に適用し、観測上の旧Replicaがあれば即座にDrainします。採用構成では、互換性を確認した新世代だけを候補にし、世代に対応する分類を使います。旧ReplicaのDrainは最低Ready数、観測した需要、既存処理の終了または猶予満了を満たす場合だけ実行します。観測や契約検査自体の正しさは別の前提です。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 25` で第1章から累積して実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
old_meaning, new_meaning = Bool("c25_old_503_is_failure"), Bool("c25_new_503_is_failure")
observed_old, observed_new = Bool("c25_observed_old_meaning"), Bool("c25_observed_new_meaning")
new_candidate, observed_generation = Bool("c25_new_candidate"), Bool("c25_observed_new_generation")
observed_compatible = Bool("c25_observed_compatible")
old_ready, new_ready = Int("c25_old_ready"), Int("c25_new_ready")
observed_old_ready, observed_new_ready = Int("c25_observed_old_ready"), Int("c25_observed_new_ready")
minimum_ready = Int("c25_minimum_ready")
update_requested = Bool("c25_update_requested")
actual_compatible = old_meaning == new_meaning
remaining_capacity = previous["scale_post_capacity"] - previous["scale_per_replica"]


def connect(selected_new, classified_failure, drain_old):
    actual_failure = If(selected_new, new_meaning, old_meaning)
    actual_samples = previous["actual_samples"] + 1
    observed_samples = previous["observed_samples"] + 1
    actual_failures = previous["actual_failures"] + If(actual_failure, 1, 0)
    observed_failures = previous["observed_failures"] + If(classified_failure, 1, 0)
    cb_open = And(observed_samples >= previous["min_samples"],
                  observed_failures >= previous["failure_threshold"])
    sent = If(cb_open, 0, previous["sent"])
    dropped = previous["sent"] - sent
    new_db = If(previous["scale_new_db"] < sent, previous["scale_new_db"], sent)
    return {
        "rollout_selected_new": selected_new, "rollout_actual_failure": actual_failure,
        "rollout_classified_failure": classified_failure,
        "rollout_old_meaning": old_meaning, "rollout_new_meaning": new_meaning,
        "rollout_observed_old": observed_old, "rollout_observed_new": observed_new,
        "rollout_observed_generation": observed_generation,
        "rollout_actual_compatible": actual_compatible,
        "rollout_observed_compatible": observed_compatible,
        "rollout_old_ready": old_ready, "rollout_new_ready": new_ready,
        "rollout_observed_old_ready": observed_old_ready,
        "rollout_observed_new_ready": observed_new_ready,
        "rollout_minimum_ready": minimum_ready, "rollout_drain_old": drain_old,
        "rollout_remaining_capacity": remaining_capacity,
        "actual_samples": actual_samples, "observed_samples": observed_samples,
        "actual_failures": actual_failures, "observed_failures": observed_failures,
        "cb_open": cb_open, "cb_applied_open": cb_open, "sent": sent,
        "limiter_admitted": previous["limiter_admitted"] - dropped,
        "limiter_total_arrivals": previous["limiter_total_arrivals"] - dropped,
        "priority_critical_admitted": If(cb_open, 0, previous["priority_critical_admitted"]),
        "priority_normal_admitted": If(cb_open, 0, previous["priority_normal_admitted"]),
        "hedge_permitted": If(cb_open, 0, previous["hedge_permitted"]),
        "cancellation_retry_started": And(previous["cancellation_retry_started"], sent > 0),
        "drain_retry_started": And(previous["drain_retry_started"], sent > 0),
        "drain_active": Or(previous["drain_active"], drain_old),
        "scale_current_flow": sent,
        "scale_blocked": previous["scale_blocked"] + dropped,
        "scale_new_db": new_db, "readiness_new_db": new_db, "slowstart_actual": new_db,
        "scale_post_capacity": If(drain_old, remaining_capacity, previous["scale_post_capacity"]),
    }


naive_new = new_candidate
naive_drain = And(update_requested, observed_old_ready > 0)
naive = session.extend(
    "chapter 25: status-only classification and immediate old drain",
    [old_ready > 0, new_ready >= 0, observed_old_ready >= 0, observed_new_ready >= 0,
     minimum_ready >= 0, previous["scale_post_capacity"] >= previous["scale_per_replica"]],
    connect(naive_new, observed_old, naive_drain),
).add_contract(
    ControllerContract(
        "A25: rollout contract and capacity observation",
        lambda s: And(s["rollout_observed_old"] == s["rollout_old_meaning"],
                      s["rollout_observed_new"] == s["rollout_new_meaning"],
                      s["rollout_observed_generation"] == s["rollout_selected_new"],
                      s["rollout_observed_compatible"] == s["rollout_actual_compatible"],
                      s["rollout_observed_old_ready"] == s["rollout_old_ready"],
                      s["rollout_observed_new_ready"] == s["rollout_new_ready"],
                      s["drain_observed_running"] == s["drain_actual_running"],
                      s["scale_observed_demand"] == s["scale_demand"]),
        lambda s: And(
            s["rollout_classified_failure"] == s["rollout_actual_failure"],
            Implies(s["rollout_selected_new"],
                    And(s["rollout_observed_compatible"], s["rollout_observed_new_ready"] > 0,
                        s["readiness_ready"])),
            Implies(s["rollout_drain_old"],
                    And(s["rollout_observed_compatible"], s["rollout_observed_old_ready"] > 0,
                        s["rollout_observed_new_ready"] > 0, s["readiness_ready"],
                        s["rollout_observed_old_ready"] + s["rollout_observed_new_ready"] - 1 >=
                            s["rollout_minimum_ready"],
                        s["scale_observed_demand"] <= s["rollout_remaining_capacity"],
                        Or(Not(s["drain_observed_running"]), s["drain_force"])))),
        lambda s: And(
            s["rollout_classified_failure"] == s["rollout_actual_failure"],
            Implies(s["rollout_selected_new"],
                    And(s["rollout_actual_compatible"], s["rollout_new_ready"] > 0)),
            Implies(s["rollout_drain_old"],
                    And(s["rollout_old_ready"] > 0, s["rollout_new_ready"] > 0,
                        s["rollout_actual_compatible"],
                        s["rollout_old_ready"] + s["rollout_new_ready"] - 1 >= s["rollout_minimum_ready"],
                        s["scale_demand"] <= s["scale_post_capacity"],
                        Or(Not(s["drain_actual_running"]), s["drain_force"])))),
    )
)
assumptions_sat = {
    "A1: CB feedback", "A2: admission budget", "A4: health evidence",
    "A5: registration and readiness feedback", "A6: retry replay safety", "A7: throttle feedback",
    "A8: cancellation confirmation", "A9: deadline observation and estimate",
    "A11: hedge failure-domain observation", "A12: priority capacity observation",
    "A13: response result observation", "A14: fallback metadata and failure observation",
    "A15: cache metadata observation", "A16: layered origin observation",
    "A17: stale metadata and failure observation", "A18: negative result and invalidation observation",
    "A19: coalescing registry and waiter observation", "A20a: CPU demand proxy",
    "A20b: upstream demand observation", "A21: readiness observation",
    "A22: slow-start traffic and capacity observation", "A23: liveness progress observation",
    "A24: drain and cancellation observation", "A25: rollout contract and capacity observation",
}
safety_sat = assumptions_sat - {"A1: CB feedback", "A6: retry replay safety",
                                "A22: slow-start traffic and capacity observation"}


def check_all(composition, unsafe):
    names = [contract.name for contract in composition.contracts]
    g_sat = {"A4: health evidence"}
    if unsafe:
        g_sat.add("A25: rollout contract and capacity observation")
    composition.check_contracts(
        {name: sat if name in assumptions_sat else unsat for name in names},
        {name: sat if name in g_sat else unsat for name in names},
        {name: sat if name in safety_sat else unsat for name in names},
    )


check_all(naive, True)
check_counterexample(
    "LS25-1: a normal new-generation refusal falsely opens the CB",
    [*naive.constraints, Not(previous["cb_applied_open"]), previous["sent"] > 0,
     new_candidate, old_meaning, Not(new_meaning), observed_old,
     previous["actual_failures"] + 1 == previous["failure_threshold"],
     previous["actual_samples"] + 1 >= previous["min_samples"]],
    And(naive.state["cb_open"],
        naive.state["actual_failures"] < naive.state["failure_threshold"],
        naive.state["sent"] == 0),
    sat,
)
check_counterexample(
    "LS25-2: immediate old drain leaves insufficient ready replicas",
    naive.constraints,
    And(naive_drain, old_ready + new_ready - 1 < minimum_ready),
    sat,
    [old_ready, new_ready, minimum_ready],
)
check_counterexample(
    "old replica is drained while unfinished work still has grace",
    [*naive.constraints, previous["drain_actual_running"],
     Not(previous["drain_expired"]), Not(previous["drain_force"])],
    naive_drain,
    sat,
)

selected_new = And(new_candidate, observed_compatible,
                   observed_new_ready > 0, previous["readiness_ready"])
classified = If(observed_generation, observed_new, observed_old)
drain_old = And(update_requested, observed_old_ready > 0, observed_new_ready > 0,
                observed_compatible, previous["readiness_ready"],
                observed_old_ready + observed_new_ready - 1 >= minimum_ready,
                previous["scale_observed_demand"] <= remaining_capacity,
                Or(Not(previous["drain_observed_running"]), previous["drain_force"]))
session = naive.extend(
    "chapter 25: compatible generation and guarded rollout",
    [],
    connect(selected_new, classified, drain_old),
)
check_all(session, False)
contract = session.contracts[-1]
cb_contract = next(c for c in session.contracts if c.name == "A1: CB feedback")
check_counterexample(
    "rollout safety violation under accurate contract and capacity feedback",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "generation-aware feedback breaks a previously accurate CB observation",
    [*session.constraints, contract.assumption(session.state), cb_contract.assumption(previous)],
    Not(cb_contract.assumption(session.state)),
    unsat,
)
check_counterexample(
    "normal refusal with capacity and subthreshold failures blocks a send",
    [*session.constraints, contract.assumption(session.state), cb_contract.assumption(previous),
     previous["sent"] > 0, previous["limiter_refusals"] > 0,
     previous["actual_failures"] < previous["failure_threshold"],
     Not(session.state["rollout_actual_failure"])],
    session.state["sent"] == 0,
    unsat,
)
check_counterexample(
    "current CB masking can hide demand from the next CPU observation",
    [*session.constraints, session.state["cb_applied_open"]],
    And(2 * session.state["sent"] < previous["scale_capacity_before"],
        previous["scale_demand"] > previous["scale_capacity_after"]),
    sat,
)
check_counterexample(
    "inaccurate generation metadata can still misclassify a 503",
    session.constraints,
    session.state["rollout_classified_failure"] != session.state["rollout_actual_failure"],
    sat,
)
check_counterexample(
    "old drain proceeds before a running operation has completed or grace expired",
    [*session.constraints, contract.assumption(session.state), previous["drain_actual_running"],
     Not(previous["drain_force"])],
    drain_old,
    unsat,
)
priority_contract = next(c for c in session.contracts if c.name == "A12: priority capacity observation")
check_counterexample(
    "final composition sends while shared quota is exhausted",
    [*session.constraints, session.state["quota_actual"] == 0],
    session.state["sent"] > 0,
    unsat,
)
check_counterexample(
    "final composition sends after the deadline veto",
    [*session.constraints,
     session.state["deadline_actual_remaining"] <
         session.state["deadline_estimated_cost"] + session.state["deadline_reserve"]],
    session.state["sent"] > 0,
    unsat,
)
check_counterexample(
    "final retry starts without same-attempt confirmation",
    session.constraints,
    And(session.state["cancellation_retry_started"],
        Or(Not(session.state["cancellation_confirmed"]),
           Not(session.state["cancellation_same_attempt"]))),
    unsat,
)
check_counterexample(
    "final retry reservation survives without confirmation",
    [*session.constraints, Not(session.state["cancellation_confirmed"])],
    session.state["retry_permitted"] > 0,
    unsat,
)
check_counterexample(
    "final retry and hedge exceed the shared budget",
    session.constraints,
    session.state["retry_permitted"] + session.state["hedge_permitted"] > session.state["retry_budget"],
    unsat,
)
check_counterexample(
    "final composition violates priority reservation under accurate observation",
    [*session.constraints, priority_contract.assumption(session.state)],
    Not(priority_contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "compatible ready generation can be selected",
    [*session.constraints, contract.assumption(session.state)],
    selected_new,
    sat,
)
check_counterexample(
    "compatible rollout can drain an old replica under capacity and grace conditions",
    [*session.constraints, contract.assumption(session.state)],
    drain_old,
    sat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 新世代の正常な503を旧世代の障害分類に混ぜるとどうなるか | SAT。追加の実障害がなくてもCBがOPENになり、利用可能だった送信を止める例です。 |
| 新ReplicaのReady確認前に旧ReplicaをDrainするとどうなるか | SAT。Drain後のReady数が最低数を下回る例です。実行中処理の猶予を待たない例もSATです。 |
| 容量があり失敗数が閾値未満なら、正常な受付拒否だけで送信を止めるか | 正確な分類の下ではUNSATです。期限や候補など先行条件を満たし、更新前に送信できる場合です。 |
| 互換性・世代・Ready数・需要・実行状態の観測が正確ならどうなるか | A25の下でSC25違反はUNSATです。第1章のCB観測がそれ以前に正確なら、世代別分類の追加後もA1違反はUNSATです。 |
| 世代の観測が誤っても安全か | いいえ。正常な503を誤分類できる割当てがSATです。契約検査と世代の伝達は別途必要です。 |
| 最終構成は先行する送信制約を保つか | 共有Quota枯渇時とDeadline不足時の送信、確認なしRetry、Retry・Hedgeの予算超過はいずれもUNSATです。正確な観測の下では優先度予約の違反もUNSATです。 |
| 採用条件は常に更新を止めるのか | 互換な新Replicaの選択と、容量・処理条件を満たした旧ReplicaのDrainはいずれもSATです。 |

このモデルは一つの応答分類と一台のDrain判断を表します。Ready数から独立に扱う容量の抽象化、観測の時刻と範囲、共有予約の原子性、世代別の理由伝達は前提です。実際のHTTP契約、複数世代の同時更新、Rollback、Graceの配送や更新全体の完了は検証していません。

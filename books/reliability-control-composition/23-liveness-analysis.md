---
title: "23-2 合成・分析・検証 — Restartを復旧に使う条件"
---

:::message
Liveness、Readiness、CBを別の制御器としてSTPAで分析します。Z3Pyで進捗の観測、Restart中の候補除外、再起動による容量低下を検証します。分析・検証の手順は専門的な内容です。設計判断は[23-3 設計判断](./23-liveness-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L23-1 | 再起動ループでサービスAの容量が失われる。 | H23-1　依存先の一時遅延をLiveness失敗として再起動する。 | SC23-1　Livenessはプロセスの進行不能に限定する。 |
| L23-2 | 処理可能なReplicaまで候補から外れる。 | H23-2　ReadinessとLivenessの観測を共有し全体を停止する。 | SC23-2　候補除外と再起動の責務を分離する。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Liveness Probe | プロセスが進行中 | 進行カウンタ | Restart要求 |
| Readiness | 要求経路を処理可能 | 受付Probe | LB候補から離脱 |
| Runtime | 再起動が復旧になる | 起動回数・時間 | プロセス再生成 |

依存先の遅延はサービスAのCBとReadinessへ渡し、Livenessの直接入力にはしません。

Liveness Probeはプロセスの進行を観測し、Restartを命じる。ReadinessはLB候補を制御し、CBは依存先への送信を制御する。Autoscalerは再起動中のReady数を観測する。Process ModelがDB遅延をプロセス停止と誤認すると、Cache消失が外乱になる。

## 3. UCAとLoss Scenario

### CA23-1　Liveness失敗を通知する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | デッドロックで進行しないReplicaを残す。 | H23-1 |
| 提供する | DB遅延やサービスB障害だけでRestartを要求する。 | H23-1 |
| 早すぎる・遅すぎる・順序が違う | 進行カウンタの更新前に失敗、または再起動ループ後に検知する。 | H23-1 |
| 早く止めすぎる・長く適用しすぎる | Cacheを消す再起動を連続し、復旧後も続ける。 | H23-1 |

### CA23-2　Readinessを下げる

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Restart中のReplicaへ新規送信する。 | H23-2 |
| 提供する | Liveness失敗を全Replicaへ広げる。 | H23-2 |
| 早すぎる・遅すぎる・順序が違う | プロセス停止前に外さない、または復旧後も候補に戻さない。 | H23-1、H23-2 |
| 早く止めすぎる・長く適用しすぎる | 一時的な依存遅延で容量を長く失う。 | H23-2 |



LS23-1　共有DB遅延をLiveness失敗と判定して再起動し、Cache missが増えてDB遅延が続く。［CA23-1提供する／依存遅延と進行停止の観測混同 → H23-1 → L23-1］
LS23-2　再起動中のReady数低下をAutoscalerが負荷増加と解釈し、Cold Cache Replicaを追加する。［CA23-2提供しない／Restart状態のFeedback欠落 → H23-2 → L23-1］

## 4. RestartをReadinessと容量に合成する

第22章までの新ReplicaにLiveness Controllerを追加します。プロセスの実際の進捗とProbeが観測した進捗を分け、共有依存先の現在状態も別に置きます。A23はProbeの進捗観測が正確であることです。G23は観測上の進行停止からRestartを要求し、容量条件を満たして実行する場合に、そのReplicaのReadinessを下げることです。SC23は実際に進行しているプロセスをRestartせず、Restart中のReplicaへ新規のCold Cache負荷を送らないことです。

一台をRestartすると、その台がReadyだった場合は第20章の利用可能容量から一台分を引く単純なモデルにします。Restartの前に需要に対する残容量を確認し、足りなければ実行を延期します。延期はデッドロックの解消を保証しません。すでに進行不能なReplicaが実際に処理できないことや、他のReplicaの故障はこの容量計算には含めません。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 23` で第1章から累積して実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
actual_progress, observed_progress = Bool("c23_actual_progress"), Bool("c23_observed_progress")
dependency_available = Bool("c23_dependency_available")
removed_capacity = If(previous["readiness_ready"], previous["scale_per_replica"], 0)
remaining_capacity = previous["scale_post_capacity"] - removed_capacity


def connect(request, restart, exclude):
    ready = And(previous["readiness_ready"], Not(restart)) if exclude else previous["readiness_ready"]
    new_db = If(ready, previous["scale_new_db"], 0)
    returned = previous["scale_new_db"] - new_db
    return {
        "liveness_actual_progress": actual_progress,
        "liveness_observed_progress": observed_progress,
        "liveness_restart_requested": request, "liveness_restart": restart,
        "liveness_remaining_capacity": remaining_capacity,
        "readiness_ready": ready, "readiness_new_db": new_db,
        "slowstart_plan": If(ready, previous["slowstart_plan"], 0),
        "slowstart_actual": new_db, "scale_new_db": new_db,
        "scale_post_capacity": If(restart, remaining_capacity, previous["scale_post_capacity"]),
        "priority_critical_admitted": previous["priority_critical_admitted"] -
            If(previous["scale_new_critical"], returned, 0),
        "priority_normal_admitted": previous["priority_normal_admitted"] -
            If(previous["scale_new_critical"], 0, returned),
        "priority_critical_offered": previous["priority_critical_offered"] -
            If(previous["scale_new_critical"], returned, 0),
        "priority_normal_offered": previous["priority_normal_offered"] -
            If(previous["scale_new_critical"], 0, returned),
        "scale_current_flow": previous["scale_current_flow"] - returned,
        "scale_other_held": previous["scale_other_held"] + returned,
        "sent": previous["sent"] - returned,
        "limiter_admitted": previous["limiter_admitted"] - returned,
        "limiter_total_arrivals": previous["limiter_total_arrivals"] - returned,
    }


naive_request = Or(Not(observed_progress), Not(dependency_available))
naive = session.extend(
    "chapter 23: dependency-triggered immediate restart",
    [],
    connect(naive_request, naive_request, False),
).add_contract(
    ControllerContract(
        "A23: liveness progress observation",
        lambda s: s["liveness_actual_progress"] == s["liveness_observed_progress"],
        lambda s: And(
            s["liveness_restart_requested"] == Not(s["liveness_observed_progress"]),
            Implies(s["liveness_restart"],
                    And(s["liveness_restart_requested"],
                        s["scale_observed_demand"] <= s["liveness_remaining_capacity"],
                        Not(s["readiness_ready"])))),
        lambda s: Implies(s["liveness_restart"],
                          And(Not(s["liveness_actual_progress"]), Not(s["readiness_ready"]),
                              s["slowstart_actual"] == 0)),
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
}
safety_sat = assumptions_sat - {"A6: retry replay safety", "A22: slow-start traffic and capacity observation"}


def check_all(composition, unsafe):
    names = [contract.name for contract in composition.contracts]
    g_sat = {"A4: health evidence"}
    if unsafe:
        g_sat.add("A23: liveness progress observation")
    composition.check_contracts(
        {name: sat if name in assumptions_sat else unsat for name in names},
        {name: sat if name in g_sat else unsat for name in names},
        {name: sat if name in safety_sat else unsat for name in names},
    )


check_all(naive, True)
contract = naive.contracts[-1]
upstream = next(c for c in naive.contracts if c.name == "A20b: upstream demand observation")
check_counterexample(
    "LS23-1: dependency outage restarts a progressing process",
    [*naive.constraints, contract.assumption(naive.state), actual_progress, Not(dependency_available)],
    naive.state["liveness_restart"],
    sat,
)
check_counterexample(
    "a justified immediate restart loses capacity despite accurate demand",
    [*naive.constraints, contract.assumption(naive.state), upstream.assumption(naive.state),
     Not(actual_progress), previous["readiness_ready"],
     previous["scale_post_capacity"] >= previous["scale_demand"]],
    naive.state["scale_post_capacity"] < previous["scale_demand"],
    sat,
    [previous["scale_demand"], previous["scale_post_capacity"], removed_capacity, remaining_capacity],
)

request = Not(observed_progress)
restart = And(request, previous["scale_observed_demand"] <= remaining_capacity)
session = naive.extend(
    "chapter 23: local progress and capacity-aware restart",
    [],
    connect(request, restart, True),
)
check_all(session, False)
contract = session.contracts[-1]
check_counterexample(
    "restart violates local progress or readiness under accurate probe",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "restart loses required capacity under accurate upstream demand",
    [*session.constraints, upstream.assumption(session.state)],
    session.state["scale_post_capacity"] < session.state["scale_demand"],
    unsat,
)
check_counterexample(
    "a stalled replica has its restart deferred for capacity",
    [*session.constraints, contract.assumption(session.state),
     upstream.assumption(session.state), Not(actual_progress)],
    Not(restart),
    sat,
)

elapsed_steps, recovery_work, recovery_bound = Int("c23_elapsed_steps"), Int("c23_recovery_work"), Int("c23_recovery_bound")
recovery_conditions = [*session.constraints, restart, elapsed_steps >= 0,
                       recovery_work >= 0, recovery_bound > 0]
check_counterexample(
    "restart may remain unfinished without runtime progress",
    [*recovery_conditions, elapsed_steps >= recovery_bound],
    recovery_work < recovery_bound,
    sat,
    [elapsed_steps, recovery_work, recovery_bound],
)
check_counterexample(
    "recovery exceeds its bound when every scheduled step advances",
    [*recovery_conditions, elapsed_steps >= recovery_bound, recovery_work >= elapsed_steps],
    recovery_work < recovery_bound,
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 依存先障害をLivenessに含めるとどうなるか | SAT。Probeが正確でも、進行中のプロセスをRestartできます。 |
| 正しい停止検知なら即Restartしてよいか | SATの反例があります。需要の観測が正確でも、一台分を失うと以前の容量制約を破る場合です。 |
| 進捗と残容量を確認したRestartは安全か | A23の下で、進行中プロセスのRestartとRestart中の新規負荷はUNSATです。A20bの下で、Restartによる需要超過もUNSATです。 |
| 容量が足りないときはどうなるか | Restartが延期される例はSAT。停止したプロセスの回復には、別の容量確保が必要です。 |
| Restart後に必ず回復するか | 進行の前提がなければ、期限を過ぎても未完了の例がSATです。各予定ステップで作業が一単位以上進み、境界回数に達する前提では、未完了はUNSATです。 |

時刻ごとのProbe配送、実際のプロセス生成、進行不能中の処理能力、Cache復元、全Replicaの同時Restartはモデル化していません。最後の結果は指定した進捗条件の下の有界な性質であり、無条件の進行性ではありません。

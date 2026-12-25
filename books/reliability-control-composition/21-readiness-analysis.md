---
title: "21-2 合成・分析・検証 — Readyの意味を限定する"
---

:::message
STPAでStartup Check、Readiness、CB、Autoscalerの境界を調べます。Z3Pyで初期化・Startupの観測と実状態を分け、Ready後の送信と共有依存先の一時障害を検証します。分析・検証の手順は専門的な内容です。設計判断は[21-3 設計判断](./21-readiness-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L21-1 | 準備前のReplicaに要求が送られ、ユーザーが失敗する。 | H21-1　接続・Cache未準備のReplicaがReadyになる。 | SC21-1　Readyは対象経路の処理条件を満たした後だけtrueにする。 |
| L21-2 | 共有依存先の一時障害で提供可能な機能まで停止する。 | H21-2　継続的依存確認が全ReplicaをNot Readyにする。 | SC21-2　稼働中の依存障害はCB等へ委譲し、Readiness範囲を限定する。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Startup Check | 必須依存が起動可能 | 接続・設定の応答 | 初回Ready判定 |
| Readiness | Replicaが要求を処理可能 | Probe成功率 | LB候補への参加・離脱 |
| BFFのCB | サービスAの実障害 | 応答理由・遅延 | 新規送信の許可・遮断 |

AutoscalerはReady数と実流量を観測しますが、Readiness自身はReplica候補だけを制御します。

Startup Checkは初回の依存応答、ReadinessはLB候補への参加、AutoscalerはReady数と負荷を入力にする。CBは稼働後のサービスBの一時失敗を扱う。Process Modelが「プロセス起動済み」と「処理可能」を混同すると、Readyが早くなる。

## 3. UCAとLoss Scenario

### CA21-1　Readinessをtrueにする

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 接続・Cacheが準備済みなのに候補へ戻さない。 | H21-1 |
| 提供する | 必須依存の応答前にReadyを返す。 | H21-1 |
| 早すぎる・遅すぎる・順序が違う | Startup Check前にtrue、または復旧後も古いNot Readyを使う。 | H21-1、H21-2 |
| 早く止めすぎる・長く適用しすぎる | 任意依存の短い障害で全Replicaを外し続ける。 | H21-2 |

### CA21-2　Startup Checkを要求する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | サービスAとサービスBの必須接続を確認せず起動する。 | H21-1 |
| 提供する | 任意のサービスCまで必須にして候補を失う。 | H21-2 |
| 早すぎる・遅すぎる・順序が違う | Cache準備前に確認を終える、または循環依存で待ち続ける。 | H21-1 |
| 早く止めすぎる・長く適用しすぎる | 復旧済みのReplicaを再確認せずNot Readyに固定する。 | H21-2 |



LS21-1　新Replicaがプロセス起動だけでReadyとなり、CB解除直後にCold CacheからDBへ流量を送る。［CA21-1提供する／Startup観測欠落 → H21-1 → L21-1］
LS21-2　サービスBの一時障害を継続Readinessが検知し、サービスAの全Replicaを候補から外す。サービスAのCacheで返せる要求まで失う。［CA21-1長く適用しすぎる／依存範囲の誤認 → H21-2 → L21-2］
LS21-3　サービスAとサービスBが互いのReadyを待ち、最初から両方Not Readyの循環になる。［CA21-2早すぎる・順序違い／依存グラフ未観測 → H21-1 → L21-1］

## 4. 新ReplicaのReadinessを合成する

第20章の新Replica向けCold Cache負荷を、Readinessの判定後にだけ開始します。既存Replicaへの送信と確保済み容量は引き継ぎます。新Replicaが候補から外れる場合は、そのReplica向けの未送信分を共通の送信数と元の優先度クラスのAdmission計上から外し、保留需要へ戻します。

Readiness Controllerは、プロセス、必須設定、接続プール、Cache機能の初期化、初回Startup Checkを観測します。Cache機能の初期化とデータが温まっていることは別です。A21はこれらの観測が実際の状態と一致することです。G21は観測上すべての準備が完了した場合だけReadyとすること、SC21は実際の準備が完了したReplicaだけを新規送信先にすることです。

まずプロセス起動と共有依存先の現在状態だけでReadyを決めた場合を調べます。次に、必須のStartup完了とReplica自身の準備を確認し、Startup後の依存先の一時的な変化は該当する要求のCBへ委譲します。どの機能が依存先なしで実行できるかは別の条件です。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 21` で第1章から累積して実行します。

```python
from z3 import And, Bool, If, Implies, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
actual_process, observed_process = Bool("c21_actual_process"), Bool("c21_observed_process")
actual_config, observed_config = Bool("c21_actual_config"), Bool("c21_observed_config")
actual_pool, observed_pool = Bool("c21_actual_pool"), Bool("c21_observed_pool")
actual_cache, observed_cache = Bool("c21_actual_cache_initialized"), Bool("c21_observed_cache_initialized")
actual_startup, observed_startup = Bool("c21_actual_startup"), Bool("c21_observed_startup")
dependency_available = Bool("c21_dependency_available")
local_cache_serves = Bool("c21_local_cache_serves")
actual_local_ready = And(actual_process, actual_config, actual_pool, actual_cache, actual_startup)
observed_local_ready = And(observed_process, observed_config, observed_pool, observed_cache, observed_startup)


def connect(ready):
    new_db = If(ready, previous["scale_new_db"], 0)
    returned = previous["scale_new_db"] - new_db
    return {
        "readiness_ready": ready, "readiness_new_db": new_db,
        "readiness_actual_process": actual_process, "readiness_observed_process": observed_process,
        "readiness_actual_config": actual_config, "readiness_observed_config": observed_config,
        "readiness_actual_pool": actual_pool, "readiness_observed_pool": observed_pool,
        "readiness_actual_cache": actual_cache, "readiness_observed_cache": observed_cache,
        "readiness_actual_startup": actual_startup, "readiness_observed_startup": observed_startup,
        "scale_new_db": new_db,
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


naive_ready = And(previous["scale_new_ready"], observed_process, dependency_available)
naive = session.extend(
    "chapter 21: process and live dependency readiness",
    [],
    connect(naive_ready),
).add_contract(
    ControllerContract(
        "A21: readiness observation",
        lambda s: And(s["readiness_actual_process"] == s["readiness_observed_process"],
                      s["readiness_actual_config"] == s["readiness_observed_config"],
                      s["readiness_actual_pool"] == s["readiness_observed_pool"],
                      s["readiness_actual_cache"] == s["readiness_observed_cache"],
                      s["readiness_actual_startup"] == s["readiness_observed_startup"]),
        lambda s: Implies(s["readiness_ready"],
                          And(s["readiness_observed_process"], s["readiness_observed_config"],
                              s["readiness_observed_pool"], s["readiness_observed_cache"],
                              s["readiness_observed_startup"])),
        lambda s: Implies(Or(s["readiness_ready"], s["readiness_new_db"] > 0),
                          And(s["readiness_actual_process"], s["readiness_actual_config"],
                              s["readiness_actual_pool"], s["readiness_actual_cache"],
                              s["readiness_actual_startup"])),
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
}
safety_sat = assumptions_sat - {"A6: retry replay safety"}


def check_all(composition, readiness_guarantee):
    names = [contract.name for contract in composition.contracts]
    guarantees_sat = {"A4: health evidence"}
    if readiness_guarantee == sat:
        guarantees_sat.add("A21: readiness observation")
    composition.check_contracts(
        {name: sat if name in assumptions_sat else unsat for name in names},
        {name: sat if name in guarantees_sat else unsat for name in names},
        {name: sat if name in safety_sat else unsat for name in names},
    )


check_all(naive, sat)
contract = naive.contracts[-1]
check_counterexample(
    "LS21-1: process-only readiness sends to an uninitialized replica",
    [*naive.constraints, contract.assumption(naive.state)],
    And(naive_ready, previous["scale_new_db"] > 0, Not(actual_local_ready)),
    sat,
    [actual_process, actual_config, actual_pool, actual_cache, actual_startup],
)
check_counterexample(
    "LS21-2: shared dependency outage removes a locally usable replica",
    [*naive.constraints, contract.assumption(naive.state), previous["scale_new_ready"],
     actual_local_ready, local_cache_serves, Not(dependency_available)],
    Not(naive_ready),
    sat,
)
ready_a, ready_b = Bool("c21_cycle_ready_a"), Bool("c21_cycle_ready_b")
check_counterexample(
    "LS21-3: mutual startup readiness has an all-unready fixed point",
    [ready_a == ready_b, ready_b == ready_a],
    And(Not(ready_a), Not(ready_b)),
    sat,
)

ready = And(previous["scale_new_ready"], observed_local_ready)
session = naive.extend(
    "chapter 21: startup and local readiness",
    [],
    connect(ready),
)
check_all(session, unsat)
contract = session.contracts[-1]
check_counterexample(
    "unprepared replica receives new traffic under accurate readiness feedback",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "false readiness observation permits an unprepared replica",
    session.constraints,
    And(ready, Not(actual_local_ready)),
    sat,
)
check_counterexample(
    "initialized replica fails readiness under accurate observation",
    [*session.constraints, contract.assumption(session.state),
     previous["scale_new_ready"], actual_local_ready],
    Not(ready),
    unsat,
)
check_counterexample(
    "initialized replica remains ready during a later dependency outage",
    [*session.constraints, contract.assumption(session.state), previous["scale_new_ready"],
     actual_local_ready, local_cache_serves, Not(dependency_available)],
    ready,
    sat,
)
check_counterexample(
    "new-replica DB traffic starts when readiness is false",
    [*session.constraints, Not(ready)],
    session.state["scale_new_db"] > 0,
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| プロセス起動だけでReadyにするとどうなるか | SAT。観測が正確でも、Cache機能などが未初期化のReplicaを候補にできます。 |
| 共有依存先の現在状態を全経路のReady条件にするとどうなるか | SAT。ローカルで提供できる機能があっても、依存先障害だけで候補を外す例です。 |
| 相互に相手のReadyを待つとどうなるか | 双方Not Readyの固定点がSATです。この一状態から、実際に永久停止するとは断定しません。 |
| ローカル準備とStartupを確認すれば安全か | 観測誤りによるSC21違反はSATです。A21の下では違反はUNSATです。 |
| Readyを外した新Replicaへの送信は残るか | UNSAT。第20章の新Replica向け未送信分を共通の送信数から戻し、先行する共有容量の契約を再検査します。 |

Startup後に依存先が使えないときに、どの要求をCacheで処理できるかは機能契約で定める必要があります。このモデルは一つの新Replicaの判断で、実際のProbe配送・成功判定、複数Replicaの起動、Startupの進行性、Cacheの温まり方は保証しません。ReadyはCacheが温まっていることを意味しません。

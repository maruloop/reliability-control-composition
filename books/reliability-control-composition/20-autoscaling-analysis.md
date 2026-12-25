---
title: "20-2 合成・分析・検証 — CBが隠す需要とCold Cache"
---

:::message
この節ではSTPAで、BFFのCB、サービスAのRate Limiter、Autoscaler、LB、キャッシュの相互作用を分析します。Z3PyでAutoscalerの需要に関する前提がCBやRate Limiterによって破れるか、またCold Cacheが共有DB予算を破るかを検証します。分析・検証の手順は専門的な内容です。

設計上の結論から読むこともできます。[20-3 設計判断へ進む](./20-autoscaling-decisions)
:::

## 1. 分析の目的を定める

各Replicaは自分が引き受ける流量を制御し、BFFはサービスA向けの通信をCBで止められます。サービスAのReplicaはLocal Cacheで問い合わせの一部を処理し、missは共有DBへ送ります。ここではサービスAとサービスBの処理が共有DBの容量の一部を使うとします。

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L20-1　ユーザーが集約APIで必要なサービスAの情報を得られない。 | H20-1　サービスAに戻る需要が、現在受付可能なReplicaの合計の処理能力を上回る。 | SC20-1　Scale Inと通常送信の再開の判断に、CBで遮断された需要とRate Limiterで拒否された需要を含める。 |
| L20-2　共有DBの滞留が、サービスAとサービスBを使う機能に波及する。 | H20-2　旧Replicaと新Replicaが共有DBや同じPartitionに送る合計の処理量が、処理能力を上回る。 | SC20-2　新Replicaへの流量を増やすときに共同で使う資源の残り枠を確認し、その範囲から始める。 |
| L20-1　ユーザーが集約APIで必要なサービスAの情報を得られない。 | H20-3　サービスAとBFFに余力が戻り必要な情報を返せるときも、BFFがサービスAへの通常送信を遮断している。 | SC20-3　復旧試行と現在の受付余力を照合し、戻せる分の送信を再開する。 |

## 2. 制御構造を描く

```mermaid
graph LR
  U[Users] -->|Demand| C[BFF Circuit Breaker]
  C -->|Allowed requests| R[Service A Admission]
  R -->|Accepted flow| P[Service A Replicas]
  P -->|CPU feedback| A[Autoscaler]
  U -->|Upstream demand| A
  A -->|Desired replicas| W[Workload Controller]
  W -->|Ready replicas| P
  P -->|Cache misses| D[Shared Database]
  D -->|Remaining quota| L[Load Balancer]
  L -->|Traffic allocation| P
```

| 制御器 | 制御対象とアクション | フィードバック | プロセスモデル |
| --- | --- | --- | --- |
| BFFのサービスA向けCB | 通常呼び出しを遮断し、復旧試行を許可する。 | サービスAへの完了結果と拒否理由。 | サービスAへの通信を続けるか、試行だけを許可するか。 |
| サービスAのRate Limiter | 各Replicaが受け付ける要求数を制御する。 | 受付上限と使用済み予算。 | 自分の受付余力。ほかのReplicaの残予算は独立に変わる。 |
| Autoscaler | サービスAの希望Replica数を更新する。実際の起動・停止はWorkload Controllerに指示する。 | 観測窓内の総需要、実際の受付、安定時間、実際に稼働するReplica数。 | 現在の台数で需要を処理できるか。希望台数と受付可能な台数は別に追う。 |
| LB | Readyの新Replicaに流す重みを調整する。 | 候補、Local Cacheのhit率、共有DBの残余枠と待ち時間。 | 各Replicaが今受け付けられる要求の量と、その要求が共有DBに及ぼす負荷。 |
| Cache Controller | hitで応答するか、missで取得元を呼ぶかを決める。 | 保存状態と有効期限。 | 対象のデータをローカルから返せるか。起動直後に他のReplicaの内容を引き継ぐとは限らない。 |

CBとRate Limiterが流入を抑えると、サービスAで観測できる「今受け付けた件数」が減ります。Autoscalerがこれを需要とみなすと、制御により見えなくなった要求を数えなくなります。逆にReplicaの台数を増やすと、LBが同じ需要を振り分けても、Cache missが増えて共有DBに流れる割合が変わります。

## 3. 不適切な制御アクションを特定する

### CA20-1　Autoscalerが希望Replica数を更新する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA20-1　受付後の流量は低くても、遮断や拒否から戻る需要が現在の処理能力を上回るとき、Autoscalerが必要な増設を要求しない。［H20-1］ |
| 提供する | UCA20-2　CBの遮断中に受付後の流量だけを見て目標台数を減らし、需要が戻ったときに必要な台数を下回る。［H20-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA20-3　前の増設で予定したReplicaが準備されていない間に、同じ観測への応答として追加の増設を繰り返し、投入時のDB負荷を同時に増やす。［H20-2］ |
| 早く止めすぎる・長く適用しすぎる | 一回のアクションは目標台数の更新です。旧目標が維持されて補充が遅れる場合は、UCA20-1として扱います。 |

### CA20-2　LBが新Replicaへの流量配分を変更する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA20-4　既存Replicaが上限に達しており、共有DBの枠も含めて新Replicaに余力があるとき、LBがその余力を使える配分にしない。［H20-1］ |
| 提供する | UCA20-5　Local Cacheが空のReplicaに既存Replicaと同じ重みを指定し、共有DBの残り容量より多くのmissを発生させる。［H20-2］ |
| 早すぎる・遅すぎる・順序が違う | UCA20-6　新Replicaのmissの割合やDB負荷の観測が届く前に、次の重みに引き上げる。［H20-2］ |
| 早く止めすぎる・長く適用しすぎる | UCA20-7　増やした重みが共有DBを飽和させた後も、その重みを下げずに維持する。［H20-2］ |

### CA20-3　BFFのCBがサービスAへの通常送信を再開する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA20-8　必要量を処理できるReplicaと共有枠を利用でき、復旧を確認したときも通常送信を再開しない。［H20-3］ |
| 提供する | UCA20-9　少数の試行だけが通る状態で通常流量を一気に戻し、現在の受付余力を上回る。［H20-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA20-10　Scale Outで予定したReplicaがReadyになる前に、増設後の容量を当てにして送信を再開する。［H20-1］ |
| 早く止めすぎる・長く適用しすぎる | 再開の判断自体の継続時間と、再開後の重み・流量を維持する時間は別です。この節では、継続する重みをCA20-2で扱います。 |

## 4. Loss Scenarioを特定する

1. LS20-1　BFFのCBが送信を止めたため、サービスAでは受付が観測されない。Autoscalerは受付後の件数が低いという入力に従い、安定時間を待ってScale Inする。復旧試行が成功した後に通常流量が戻ると、ReplicaごとのRate Limiterは上限を守って拒否する。BFFは必要なサービスAの情報を取得できない。［UCA20-2、UCA20-9 → H20-1 → L20-1］
2. LS20-2　サービスAの台数を増やしLBは同じ重みで配分する。新Replicaは要求を受け付けられるが、Local Cacheが空である。Replicaごとの受付制限は守れていても、合計のDB流量が増え、DBの滞留がサービスAの失敗率を通じてBFFのCBに戻る。［UCA20-5、UCA20-6 → H20-2 → L20-2］
3. LS20-3　Rate Limiterが正常な `503` を返した件数が、受付数のメトリクスに含まれない。Autoscalerは受付数を需要として必要な増設を見送り、増設の契機になるはずの拒否が続く。［UCA20-1 → H20-1 → L20-1］
4. LS20-4　DB全体の使用率しか観測していないため、一つのPartitionの残り容量が尽きたことにLBが気づかない。旧Replicaと新Replicaのそれぞれが局所の許容範囲で送信しても、同じPartitionへの合計が上限を超える。［UCA20-5、UCA20-7 → H20-2 → L20-2］

5. LS20-5　CBの復旧試行と受付余力の観測に使う範囲が合わないと、サービスAに必要な容量が戻っても通常送信を再開できない。［UCA20-8 → H20-3 → L20-1］

## 5. CBとAutoscalerの前提を合成する

第19章までの送信案をサービスAへの実流入とし、同じ期間・同じ試行集合について潜在需要、CBで遮断された件数、Admissionで拒否された件数、その他の未到達件数に分けます。ここで数えるのは試行です。初回要求数を別途集計するときはRetryやHedgeを重複して加算しないことが必要です。

一回のScale Inで減る容量と、その後に残る容量を変数にします。残る容量が削除するReplica一台分以上という条件は、Scale In前に少なくとも二台分の容量があるという抽象化です。低CPUは「実流入の二倍が現在の容量未満」とします。CPUが流入に比例し、同じ単位・同じ期間で測れる単純なモデルです。

A20aは「低CPUならScale In後も潜在需要を処理できる」という従来のCPU代理指標の前提です。G20aは低CPUの場合だけScale Inを選ぶこと、SC20aはScale In後の容量が潜在需要以上であることです。需要を入口で別途観測する制御のA20bは、その観測が実際の需要と一致することです。G20bは観測した需要がScale In後の容量に収まる場合だけ縮小し、流入・遮断・拒否・保留の合計を保つこと、SC20bも実際の需要を処理できる容量を保つことです。

さらに、新ReplicaのLocal Cacheが冷えている間は、新しい要求一件が共有DB処理を最大一件使うとします。第19章までの送信をCPU観測時点の流量とし、まだ保留中の需要から新たに送る分を同じCB・Deadline・Throttle・優先度別Admission経路に加算します。一回の追加判断では、追加要求が重要か通常かを入力として区別します。新旧の送信が同じ空き枠を独立に取る場合と、先行送信後の残余枠から予約する場合を比較します。各共有枠は同じ時間窓の同じ単位に正規化した集計値です。追加送信は先行候補が観測上適格な場合にも限定する保守的なモデルです。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 20` で第1章から累積して実行します。

```python
from z3 import And, Bool, BoolSort, Function, If, Implies, Int, IntSort, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample
from verification.z3_model.components import priority_headroom

previous = session.state
demand, observed_demand = Int("c20_demand"), Int("c20_observed_demand")
blocked, rejected, other_held = Int("c20_blocked"), Int("c20_rejected"), Int("c20_other_held")
per_replica = Int("c20_capacity_per_removed_replica")
capacity_after = Int("c20_capacity_after_scale_in")
capacity_before = capacity_after + per_replica
flow = previous["sent"]
low_cpu = 2 * flow < capacity_before
new_ready, new_cache_warm = Bool("c20_new_ready"), Bool("c20_new_cache_warm")
new_critical = Bool("c20_new_priority_is_critical")
new_demand = Int("c20_new_replica_demand")
new_allowed = And(new_ready, Not(new_cache_warm), Not(previous["cb_applied_open"]),
                  previous["deadline_actual_remaining"] >=
                  previous["deadline_estimated_cost"] + previous["deadline_reserve"],
                  previous["health_selected_eligible"], previous["panic_selected_available"])
new_requested = If(new_allowed, If(new_demand < other_held, new_demand, other_held), 0)


def minimum(left, right):
    return If(left < right, left, right)


def allocate(amount, reserve_existing):
    existing = flow if reserve_existing else 0
    bounds = (previous["pool_capacity"] - previous["pool_occupied"] - existing,
              previous["permit_bff_limit"] - previous["permit_bff_actual"] - existing,
              previous["permit_service_limit"] - previous["permit_service_actual"] - existing,
              previous["permit_db_limit"] - previous["permit_db_actual"] - existing,
              previous["quota_actual"] - existing,
              previous["throttle_limit"] - flow,
              previous["limiter_budget"] - previous["limiter_admitted"],
              previous["limiter_frontdoor_capacity"] - previous["limiter_total_arrivals"],
              previous["replica_observed"] - flow,
              If(previous["panic"], previous["panic_budget"] - flow, new_demand))
    if reserve_existing:
        bounds += (priority_headroom(previous, previous["priority_critical_admitted"],
                                     previous["priority_normal_admitted"], new_critical),)
    for bound in bounds:
        amount = minimum(amount, bound)
    return amount


def connect(scale_down, new_db):
    total = flow + new_db
    return {
        "scale_demand": demand, "scale_observed_demand": observed_demand,
        "scale_flow": flow, "scale_current_flow": total,
        "scale_blocked": blocked, "scale_rejected": rejected,
        "scale_other_held": other_held - new_db, "scale_per_replica": per_replica,
        "scale_capacity_before": capacity_before, "scale_capacity_after": capacity_after,
        "scale_low_cpu": low_cpu, "scale_down": scale_down,
        "scale_post_capacity": If(scale_down, capacity_after, capacity_before),
        "scale_new_db": new_db, "scale_new_ready": new_ready,
        "scale_new_cache_warm": new_cache_warm, "scale_new_allowed": new_allowed,
        "scale_new_critical": new_critical,
        "priority_critical_admitted": previous["priority_critical_admitted"] + If(new_critical, new_db, 0),
        "priority_normal_admitted": previous["priority_normal_admitted"] + If(new_critical, 0, new_db),
        "priority_critical_offered": previous["priority_critical_offered"] + If(new_critical, new_db, 0),
        "priority_normal_offered": previous["priority_normal_offered"] + If(new_critical, 0, new_db),
        "sent": total,
        "limiter_admitted": previous["limiter_admitted"] + new_db,
        "limiter_total_arrivals": previous["limiter_total_arrivals"] + new_db,
    }


naive_db = allocate(new_requested, False)
naive = session.extend(
    "chapter 20: CPU-only scale-in and independent cold-cache load",
    [demand >= flow, observed_demand >= 0, per_replica > 0,
     capacity_after >= per_replica, demand <= capacity_before,
     blocked >= 0, rejected >= 0, other_held >= 0,
     demand == flow + blocked + rejected + other_held,
     blocked == If(previous["cb_applied_open"], demand, 0),
     rejected <= previous["limiter_refusals"], new_demand >= 0],
    connect(low_cpu, naive_db),
).add_contract(
    ControllerContract(
        "A20a: CPU demand proxy",
        lambda s: Implies(s["scale_low_cpu"], s["scale_demand"] <= s["scale_capacity_after"]),
        lambda s: Implies(s["scale_down"], s["scale_low_cpu"]),
        lambda s: s["scale_demand"] <= s["scale_post_capacity"],
    )
).add_contract(
    ControllerContract(
        "A20b: upstream demand observation",
        lambda s: s["scale_observed_demand"] == s["scale_demand"],
        lambda s: And(
            Implies(s["scale_down"], s["scale_observed_demand"] <= s["scale_capacity_after"]),
            s["scale_current_flow"] == s["sent"],
            s["sent"] <= s["scale_demand"],
            s["scale_demand"] == s["scale_current_flow"] + s["scale_blocked"] +
                s["scale_rejected"] + s["scale_other_held"]),
        lambda s: s["scale_demand"] <= s["scale_post_capacity"],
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
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat,
     "A20a: CPU demand proxy": sat, "A20b: upstream demand observation": sat},
    {"A0: BFF pool capacity": sat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": sat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": sat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": sat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat,
     "A18: negative result and invalidation observation": unsat,
     "A19: coalescing registry and waiter observation": unsat,
     "A20a: CPU demand proxy": unsat, "A20b: upstream demand observation": sat},
    {"A0: BFF pool capacity": sat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": sat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": sat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat,
     "A20a: CPU demand proxy": sat, "A20b: upstream demand observation": sat},
)
cpu_contract = next(c for c in naive.contracts if c.name == "A20a: CPU demand proxy")
check_counterexample(
    "before: unmasked demand violates the CPU proxy",
    [*naive.constraints, Not(previous["cb_applied_open"]), demand == flow],
    Not(cpu_contract.assumption(naive.state)),
    unsat,
)
check_counterexample(
    "LS20-1: open CB hides demand and permits unsafe scale-in",
    [*naive.constraints, previous["cb_applied_open"]],
    And(Not(cpu_contract.assumption(naive.state)),
        demand > naive.state["scale_post_capacity"]),
    sat,
    [demand, flow, blocked, per_replica, capacity_before, capacity_after],
)
check_counterexample(
    "example: 180 requests and two 100-capacity replicas after CB opens",
    [*naive.constraints, previous["cb_applied_open"], demand == 180,
     per_replica == 100, capacity_after == 100],
    demand > naive.state["scale_post_capacity"],
    sat,
    [demand, flow, per_replica, capacity_before, naive.state["scale_post_capacity"]],
)
check_counterexample(
    "LS20-3: blocking scale-in only while CB is open misses admission refusals",
    [*naive.constraints, Not(previous["cb_applied_open"]), rejected > 0, other_held == 0],
    And(low_cpu, demand > capacity_after),
    sat,
    [demand, flow, rejected, capacity_before, capacity_after],
)
check_counterexample(
    "LS20-2: independent cold-cache traffic exhausts shared quota",
    naive.constraints,
    flow + naive_db > previous["quota_actual"],
    sat,
    [flow, naive_db, previous["quota_actual"], new_ready, new_cache_warm],
)

overloaded_capacity = Int("c20_overloaded_capacity")
overloaded_after = Int("c20_overloaded_capacity_after")
overloaded_demand = Int("c20_overloaded_demand")
overloaded_observed = Int("c20_overloaded_observed")
overloaded_low_cpu = Bool("c20_overloaded_low_cpu")
overloaded_scale_in = And(overloaded_low_cpu, overloaded_observed <= overloaded_after)
check_counterexample(
    "accurate demand permits scale-in while already overloaded",
    [overloaded_after >= 0, overloaded_capacity > overloaded_after,
     overloaded_demand > overloaded_capacity, overloaded_observed == overloaded_demand],
    overloaded_scale_in,
    unsat,
)

window = Int("c20_low_window")
missing_duration = Int("c20_missing_duration")
recovery_delay = Int("c20_recovery_delay")
low_duration = Int("c20_continuous_low_duration")
window_conditions = [window > 0, missing_duration >= 0, recovery_delay >= 0,
                     low_duration >= 0, low_duration <= missing_duration + recovery_delay]
check_counterexample(
    "short missing feedback cannot satisfy a continuous-low window",
    [*window_conditions, missing_duration + recovery_delay < window],
    low_duration >= window,
    unsat,
)
check_counterexample(
    "long missing feedback can satisfy a continuous-low window",
    [*window_conditions, missing_duration + recovery_delay >= window],
    low_duration >= window,
    sat,
    [window, missing_duration, recovery_delay, low_duration],
)

db_capacity, db_used = Int("c20_generic_db_capacity"), Int("c20_generic_db_used")
db_per_request, db_offered = Int("c20_generic_db_per_request"), Int("c20_generic_db_offered")
db_headroom = If(db_per_request == 0, db_offered, (db_capacity - db_used) / db_per_request)
db_granted = If(db_offered < db_headroom, db_offered, db_headroom)
check_counterexample(
    "symbolic per-request DB cost exceeds shared capacity",
    [db_capacity >= 0, db_used >= 0, db_used <= db_capacity,
     db_per_request >= 0, db_offered >= 0],
    db_used + db_granted * db_per_request > db_capacity,
    unsat,
)

low_demand = Int("c20_indistinguishable_low_demand")
high_demand = Int("c20_indistinguishable_high_demand")
blocked_a, blocked_b = Bool("c20_state_a_cb_open"), Bool("c20_state_b_cb_open")
flow_a = If(blocked_a, 0, low_demand)
flow_b = If(blocked_b, 0, high_demand)
choose = Function("c20_deterministic_scale_choice", IntSort(), IntSort(), BoolSort())
check_counterexample(
    "identical CPU and capacity cannot produce opposite deterministic decisions",
    [per_replica > 0, capacity_after >= per_replica, Not(blocked_a), blocked_b,
     low_demand == 0, high_demand > capacity_after, high_demand <= capacity_before],
    And(choose(flow_a, capacity_before), Not(choose(flow_b, capacity_before))),
    unsat,
)

scale_down = And(low_cpu, observed_demand <= capacity_after)
new_db = allocate(new_requested, True)
session = naive.extend(
    "chapter 20: upstream demand and shared capacity reservation",
    [],
    connect(scale_down, new_db),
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
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat,
     "A20a: CPU demand proxy": sat, "A20b: upstream demand observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat,
     "A18: negative result and invalidation observation": unsat,
     "A19: coalescing registry and waiter observation": unsat,
     "A20a: CPU demand proxy": unsat, "A20b: upstream demand observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat,
     "A20a: CPU demand proxy": sat, "A20b: upstream demand observation": sat},
)
upstream = session.contracts[-1]
check_counterexample(
    "safe capacity fails under accurate upstream demand",
    [*session.constraints, upstream.assumption(session.state)],
    Not(upstream.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "CPU proxy remains false even when scale-in is guarded",
    session.constraints,
    And(Not(cpu_contract.assumption(session.state)), Not(scale_down)),
    sat,
)
check_counterexample(
    "rerouting loses or duplicates counted demand",
    session.constraints,
    demand != (session.state["scale_current_flow"] + blocked + rejected +
               session.state["scale_other_held"]),
    unsat,
)
priority_contract = next(c for c in session.contracts if c.name == "A12: priority capacity observation")
check_counterexample(
    "new replica traffic violates a previously valid priority reservation",
    [*session.constraints, priority_contract.assumption(session.state)],
    Not(priority_contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "new replica traffic bypasses an open circuit",
    [*session.constraints, previous["cb_applied_open"]],
    new_db > 0,
    unsat,
)
check_counterexample(
    "new replica traffic exceeds existing throttle or admission limits",
    session.constraints,
    Or(flow + new_db > previous["throttle_limit"],
       previous["limiter_admitted"] + new_db > previous["limiter_budget"],
       previous["limiter_total_arrivals"] + new_db > previous["limiter_frontdoor_capacity"]),
    unsat,
)
check_counterexample(
    "reserved cold-cache work exceeds shared quota or permits",
    session.constraints,
    Or(flow + new_db > previous["quota_actual"],
       previous["pool_occupied"] + flow + new_db > previous["pool_capacity"],
       previous["permit_bff_actual"] + flow + new_db > previous["permit_bff_limit"],
       previous["permit_service_actual"] + flow + new_db > previous["permit_service_limit"],
       previous["permit_db_actual"] + flow + new_db > previous["permit_db_limit"]),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 遮断・拒否がなく潜在需要と流入が一致すれば、低CPUの前提を破れるか | UNSAT。Scale In前の容量が少なくとも二台分で、CPUが流入に比例するモデルです。 |
| CB OPENで需要を隠すとどうなるか | A20aの破壊とScale In後の容量不足が同時にSATです。需要180、二台で各100の例でも、一台への縮小で容量不足になります。 |
| 現在容量を既に超える需要を正しく観測した場合も縮小するか | UNSAT。初期容量が十分という主モデルの条件を外した別の判断です。 |
| CB OPEN中だけ縮小を禁じれば十分か | SATの反例があります。CBが閉じていてもAdmission拒否で流入が需要より少なくなる場合です。 |
| CPUと現在容量だけで二つの需要状態を区別できるか | 同じ入力に異なる決定を要求する条件はUNSAT。決定的な制御器は同じ入力へ同じ結果を返します。 |
| 連続低負荷の待機期間は一時的な情報欠落を防ぐか | 欠落前は低負荷でなく、欠落と観測回復遅延の合計が待機期間未満なら、縮小条件の成立はUNSATです。長ければSATです。 |
| 任意のDB処理数を持つ要求にも共有枠を設けられるか | 既存使用量と、一件あたりのDB処理数を変数にした除算による残余枠で、容量超過はUNSATです。 |
| 上流需要を使うとCPU代理指標の前提も回復するか | いいえ。CPUの前提が偽でも縮小を禁止できる例はSATです。上流需要の観測が正確なA20bの下では、容量不足はUNSATです。 |
| 新Replica向けの追加送信も先行するCBと受付を通るか | OPEN中の追加送信と、Throttle・Admissionの上限超過はいずれもUNSATです。優先度別容量の観測が正確な場合、予約違反もUNSATです。 |
| Cold CacheによるDB負荷はどうなるか | 旧送信と新Replicaが独立に残余枠を見る場合は共有Quota超過がSATです。既存送信後のBFF・サービスA・DB permitとQuotaを予約する場合、超過はUNSATです。 |

このモデルは一回のScale In判断と同じ期間の負荷を表します。CPUの比例関係、観測の範囲、同じ試行の二重計上防止、容量予約の原子性は前提です。連続低負荷モデルは、欠落前は低負荷でなく、回復後の観測が遅延内に戻ることを前提とし、実際のHPAのStabilization Windowを再現するものではありません。共通送信モデルは新Replicaの要求一件あたりDB処理を最大一件とし、任意の処理数の除算は別の予算問い合わせで検査しています。Replicaの起動・停止遅延、復旧試行から通常送信へ戻る進行性、Partitionごとの容量や複数期間のCache温まり方は検証していません。

---
title: "11-2 合成・分析・検証 — 末尾遅延と追加試行を制約する"
---

:::message
この節では、Hedged Requests、Retry、CancellationをSTPAで合成し、サービスAの別Replicaへの追加試行がBFFと共有資源へ与える影響を分析します。Z3Pyで共有Budget、障害ドメインの観測、Cancellationが届かない場合の資源保持を検証します。検証の手順は専門的な内容です。設計判断へ進む場合は[11-3 設計判断](./11-hedged-requests-decisions)を開いてください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L11-1 | サービスAとサービスBを必要とする要求がDeadline内に完了しない。 | H11-1　末尾遅延が共有枠を占有し、追加試行も同じ資源を使う。 | SC11-1　Hedgeは残り時間と共有Budgetの範囲でだけ実行する。 |
| L11-2 | 読み取り以外の操作が二重に適用される。 | H11-2　Cancellation前に一次処理が継続し、Hedgeが副作用を重ねる。 | SC11-2　読み取りまたは明示的冪等性のある操作だけを対象にする。 |

## 2. 制御構造

制御器はHedged Requests、制御対象はBFFの送信、サービスAのAdmission、共有スレッド・接続・DB枠である。Feedbackは成功、失敗、拒否理由、処理時間、Cancellation。Process Modelの推定と実際の処理継続・遅延応答は別状態である。

## 3. UCA（4つのガイドワード）

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Hedge Controller | 一次経過時間・追加Budget・冪等性 | 応答・Cancellation | 別Replicaへの追加送信 |
| Retry Controller | 元要求の残試行数 | 失敗理由・Deadline | Retry送信 |
| Service A Admission | Replica in-flight・共有DB枠 | 受付・完了 | 実行前拒否 |
| BFF CB | サービスA状態・試行枠 | 完了結果・503理由 | 通常送信遮断 |

### CA11-1　別ReplicaへHedgeを送る

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | 末尾遅延でDeadlineに間に合わず、別Replicaに余力と共有BudgetがあるのにHedgeを送らない。［H11-1］ |
| 提供する | 一次試行が成功済み、または読み取り・冪等性がない操作へHedgeを送る。［H11-2］ |
| 早すぎる・遅すぎる・順序が違う | 300msより前に重複を開始する、または残りDeadlineがない後に送る。［H11-1］ |
| 早く止めすぎる・長く適用しすぎる | Hedge成功後も一次試行を止めない、またはBudgetを超えて追加試行を続ける。［H11-1、H11-2］ |

### CA11-2　一次試行をCancellationする

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | Hedge成功後も一次試行を放置し、共有枠を保持する。［H11-1］ |
| 提供する | 先着応答を確認する前に一次試行を取消し、唯一の成功を失う。［H11-1］ |
| 早すぎる・遅すぎる・順序が違う | 応答採用前に取消す、または採用後も取消しを送らない。［H11-1］ |
| 早く止めすぎる・長く適用しすぎる | 必須処理まで取り消す、または取消し未達を無期限に待つ。［H11-2］ |

## 4. Loss Scenario

1. LS11-1　サービスAのReplica 1が300msを超えて未完了になる。BFFは残りDeadlineと追加試行Budgetを確認し、Replica 2へHedgeを送る。Replica 2が成功してもCancellationがReplica 1へ届かず、Replica 1の読み取りはDB枠を保持し続ける。［CA11-1、CA11-2 → H11-1 → L11-1］
2. LS11-2　Retry ControllerとHedge Controllerが別々に「残り1回」を持つ。一次試行の遅延、Retry、RetryからのHedgeが同時に走り、1要求の共有Budgetを超える。［CA11-1 → H11-1 → L11-1］
3. LS11-3　サービスAの読み取りに対する正常なAdmission拒否を一時障害と分類し、BFFが拒否をRetryする。追加試行が同じAdmissionへ集中し、サービスBの必須呼び出し用共有枠を奪う。［CA11-1 → H11-1 → L11-1］
4. LS11-4　副作用のある更新を読み取りと同じ設定でHedgeする。一次更新がCancellation前にコミットし、Replica 2の同じ更新もコミットして二重適用になる。［CA11-1、CA11-2 → H11-2 → L11-2］

## 5. 前章までの制御とHedgeを合成する

第10章までの `session` にHedge Controllerを接続します。Retryを含む先行送信に対し、現在の一次試行が未完了で経過時間が閾値に達し、別の障害ドメインが観測されたときに追加送信を候補とします。候補はCB、Replicaの観測予算、共有Quota、BFF枠、Throttle、Deadline、各permitの残余枠を同じ合計送信数に適用します。このReplica予算は追加先も含む保守的な共通上限で、Replicaごとの異なる容量を表すものではありません。

A11は「追加先の障害ドメインの観測が実際と一致すること」です。G11は観測上異なるドメインにだけHedgeを送ること、SC11は実際にも異なるドメインに送ることです。A6の共有追加試行Budgetと安全な再実行条件も、Hedgeに適用します。先行Retryの対象と、Hedgeの対象となる現在の一次試行は別の試行であり得ます。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 11` で、第1章から累積して実行します。経過時間と閾値は同じ単位の整数で、モデルは一回のHedge判断を表します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
elapsed = Int("c11_elapsed")
threshold = Int("c11_threshold")
primary_done = Bool("c11_primary_done")
primary_domain = Int("c11_primary_domain")
observed_domain = Int("c11_observed_domain")
actual_domain = Int("c11_actual_domain")
extra_capacity = Int("c11_extra_capacity")
triggered = And(Not(primary_done), elapsed >= threshold, previous["sent"] > 0)
selected = observed_domain != primary_domain
current_deadline_fits = previous["deadline_actual_remaining"] >= (
    previous["deadline_estimated_cost"] + previous["deadline_reserve"]
)


def compose_send(requested):
    additional = If(requested < extra_capacity, requested, extra_capacity)
    total = previous["sent"] + additional
    bounds = (
        previous["replica_observed"], previous["quota_actual"],
        previous["pool_capacity"] - previous["pool_occupied"],
        previous["throttle_limit"], previous["limiter_frontdoor_capacity"],
        previous["permit_bff_limit"] - previous["permit_bff_actual"],
        previous["permit_service_limit"] - previous["permit_service_actual"],
        previous["permit_db_limit"] - previous["permit_db_actual"],
    )
    for bound in bounds:
        total = If(total < bound, total, bound)
    total = If(And(previous["panic"], total > previous["panic_budget"]),
               previous["panic_budget"], total)
    return If(Or(previous["cb_applied_open"], Not(current_deadline_fits)), 0, total)


requested = If(And(triggered, selected, previous["retry_safe_replay"]), 1, 0)
independent_total = compose_send(requested)
independent_hedge = If(independent_total > previous["sent"],
                       independent_total - previous["sent"], 0)
naive = session.extend(
    "chapter 11: independent hedge budget",
    [elapsed >= 0, threshold > 0, extra_capacity >= 0],
    {"hedge_triggered": triggered, "hedge_primary_domain": primary_domain,
     "hedge_observed_domain": observed_domain, "hedge_actual_domain": actual_domain,
     "hedge_permitted": independent_hedge, "sent": independent_total,
     "offered": previous["offered"] + independent_hedge,
     "limiter_admitted": independent_total, "limiter_total_arrivals": independent_total},
).add_contract(
    ControllerContract(
        "A11: hedge failure-domain observation",
        lambda s: s["hedge_observed_domain"] == s["hedge_actual_domain"],
        lambda s: Implies(s["hedge_permitted"] > 0,
                          And(s["hedge_triggered"],
                              s["hedge_observed_domain"] != s["hedge_primary_domain"])),
        lambda s: Implies(s["hedge_permitted"] > 0,
                          s["hedge_actual_domain"] != s["hedge_primary_domain"]),
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": sat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat},
)
check_counterexample(
    "LS11-2: independent hedge and retry reservations exceed one budget",
    naive.constraints,
    previous["retry_permitted"] + independent_hedge > previous["retry_budget"],
    sat,
    [previous["retry_permitted"], independent_hedge, previous["retry_budget"]],
)
check_counterexample(
    "a normal admission refusal alone permits a retry",
    [*naive.constraints, previous["limiter_refusals"] > 0,
     previous["actual_failures"] > 0, Not(previous["retry_reason_failure"])],
    previous["retry_permitted"] > 0,
    unsat,
)

remaining_budget = previous["retry_budget"] - previous["retry_permitted"]
shared_request = If(remaining_budget > 0, requested, 0)
sent = compose_send(shared_request)
hedge = If(sent > previous["sent"], sent - previous["sent"], 0)
session = naive.extend(
    "chapter 11: shared retry and hedge budget",
    [],
    {"hedge_permitted": hedge, "sent": sent,
     "offered": previous["offered"] + hedge,
     "limiter_admitted": sent, "limiter_total_arrivals": sent},
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat},
)
check_counterexample(
    "hedging changes the inherited replica admission limit",
    session.constraints,
    session.state["limiter_budget"] != previous["limiter_budget"],
    unsat,
)
check_counterexample(
    "shared retry and hedge budget is exceeded",
    session.constraints,
    previous["retry_permitted"] + hedge > previous["retry_budget"],
    unsat,
)
check_counterexample(
    "hedge starts without safe replay or before its trigger",
    session.constraints,
    And(hedge > 0, Or(Not(previous["retry_safe_replay"]), Not(triggered))),
    unsat,
)
contract = session.contracts[-1]
check_counterexample(
    "hedge shares the actual failure domain despite different observations",
    session.constraints,
    And(hedge > 0, actual_domain == primary_domain),
    sat,
    [primary_domain, observed_domain, actual_domain, hedge],
)
check_counterexample(
    "failure-domain safety violation under accurate observation",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)

hedge_succeeded = Bool("c11_hedge_succeeded")
cancel_delivered = Bool("c11_cancel_delivered")
primary_running_after = And(Not(primary_done),
                            Not(And(hedge_succeeded, cancel_delivered)))
check_counterexample(
    "LS11-1: successful hedge leaves original work running when cancellation is lost",
    [*session.constraints, hedge > 0, hedge_succeeded, Not(cancel_delivered)],
    primary_running_after,
    sat,
    [hedge, hedge_succeeded, cancel_delivered, primary_done],
)
```

| 問い | 結果と条件 |
| --- | --- |
| RetryとHedgeが独立の予算を使うと合算上限を超えるか | SAT。先行Retryの予約と実際の追加Hedgeの合計が共有Budgetを超えます。 |
| 共有Budgetと安全な再実行条件を適用するとどうなるか | A6のGuarantee違反と、安全でない再実行や閾値前のHedgeはUNSATです。Budget取得の原子性は前提です。 |
| 正常な受付拒否だけを根拠にRetryを許可するか | UNSAT。他の試行に実障害があっても、対象試行の理由が受付拒否なら対象にしません。理由の分類が正確であることは前提です。 |
| 異なるドメインと観測したHedgeが実際には同じドメインに届くか | SAT。A11の破壊とSC11違反が起こり得ます。観測が正確というA11の下ではSC11違反はUNSATです。 |
| Hedge成功後にCancellationが未達なら一次処理は続くか | SAT。成功したHedge自体の枠が保持され続けるとは仮定していません。 |
| 先行する契約はどうなるか | A0、A1、A3、A6、A8、A9、A10のGuarantee違反はUNSATです。A2、A4、A5、A7などの観測・容量の前提違反は残ります。 |

このモデルは一回の判断を扱い、観測が正確になる仕組み、異なるドメインの独立性、Cancellationの配送と完了、実装された分散Budgetの原子性を保証しません。追加試行の候補を確保しても実際の応答時間が改善するとは限りません。第8章のRetryは同一試行の終了確認を待ちますが、Hedgeは現在の一次試行と重なる制御です。

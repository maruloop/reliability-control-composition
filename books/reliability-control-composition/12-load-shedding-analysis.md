---
title: "12-2 合成・分析・検証 — 枯渇前の優先度別Admission"
---

:::message
Load Shedding、優先度別Admission、Retry、Adaptive ThrottlingをSTPAで合成します。サービスAの共有容量とクラス別の最低保証を変数にし、Z3Pyで優先度別の予約枠と共有容量の前提を検証します。検証の手順は専門的な内容です。設計判断へ進む場合は[12-3 設計判断](./12-load-shedding-decisions)を開いてください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L12-1 | サービスAとサービスBを必要とする重要要求が利用できない。 | H12-1　通常クラスのSheddingが重要クラスの最低容量を奪う。 | SC12-1　共有容量100のうち重要60と通常20を最低保証する。 |
| L12-2 | 受付後の過負荷で必須処理が遅延する。 | H12-2　枯渇後に拒否し、Retryが流量を増やす。 | SC12-2　実行前にクラス別Admissionし、拒否理由をRetryから除外する。 |

## 2. 制御構造

Load SheddingはBFF入口でクラスを分類し、サービスAのAdmissionが共有容量を割り当てます。Retryは実行後の一時失敗だけを再試行し、Adaptive Throttlingはクラス別受付率、in-flight、DB遅延をFeedbackにします。サービスCは任意情報なので、重要要求のサービスAとサービスBの処理を守るため先に省略できます。

## 3. UCA（4つのガイドワード）

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Load Shedding | 優先度・必須依存・残Capacity | 受付率・in-flight・拒否理由 | 実行前Admission |
| Service A Admission | 共有容量・予約枠 | 受付・処理完了 | サービスA受付 |
| Adaptive Throttling | クラス別上限・観測epoch | p99・DB遅延・拒否率 | 次回送信量 |
| BFF CB/Retry | OPEN状態・元要求Budget | 503理由・完了結果 | 通常送信と追加送信 |

### CA12-1　クラス別に受付する

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | 共有容量が枯渇する前に通常クラスを拒否せず、重要処理の枠を奪う。［H12-2］ |
| 提供する | 通常クラスへ全容量を貸し、重要60または通常20の最低保証を壊す。［H12-1］ |
| 早すぎる・遅すぎる・順序が違う | DB遅延やin-flightを観測する前に拒否し、枯渇後にだけSheddingする。［H12-2］ |
| 早く止めすぎる・長く適用しすぎる | 一時的な圧力で重要クラスまで止める、または回復後も通常を拒否する。［H12-1］ |

### CA12-2　RetryとAdaptive Throttlingを調整する

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | 実行後の一時失敗を抑えず、過負荷を継続させる。［H12-2］ |
| 提供する | Admission拒否をRetryし、Adaptive Throttlingも同じ拒否を失敗として送信量を誤調整する。［H12-2］ |
| 早すぎる・遅すぎる・順序が違う | 受付結果より先にRetryを開始する、または回復後も流量を戻さない。［H12-1、H12-2］ |
| 早く止めすぎる・長く適用しすぎる | 重要クラスの流量まで止める、または共有Budgetを使い切る。［H12-1］ |

## 4. Loss Scenario

1. LS12-1　サービスAの容量100に通常クラスが先に到着し、Admissionが共有余力まで貸し出す。重要クラスが到着した時点で最低60を確保できず、サービスAとサービスBを必要とする集約要求が拒否される。［CA12-1 → H12-1 → L12-1］
2. LS12-2　重要60と通常20を予約せず、DB遅延が見えてから初めてSheddingを始める。受付済み処理が枠を使い切り、サービスAの応答遅延がBFFの共有枠へ波及する。［CA12-1 → H12-2 → L12-2］
3. LS12-3　通常クラスへの理由付き503をRetryが実行後失敗と分類する。Retryが到着率をさらに増やし、Adaptive Throttlingはサービス全体の拒否率だけを見て重要クラスまで絞る。［CA12-2 → H12-1、H12-2 → L12-1］
4. LS12-4　サービスCの任意情報を重要要求と同じAdmission枠で処理し、サービスCの遅延がサービスAとサービスBの必須応答を待たせる。［CA12-1 → H12-2 → L12-1］

## 5. 共有容量と優先度別の予約を合成する

第11章までの送信案を重要クラスと通常クラスに分け、両者を同じAdmissionへ渡します。第11章のRetryとHedge、CB、Deadline、Quota、permitを通った合計が、この章の判定前の送信案です。Admissionはこの合計を増やしません。

A12は、Admissionが観測する共有容量とクラス別使用量が実際と一致し、受付前に未使用の最低予約枠まで収まっていることです。G12は各クラスを観測上の需要と空き容量の範囲で受け付け、その合計を共通の送信数に一致させること、SC12は受付前に予約を守れている場合、受付後も共有容量と未使用の最低予約枠を守ることです。これらは同じ容量単位と同じ判断時点で測定するとします。

まず二つのクラスが同じ空き枠をそれぞれ上限として使う場合を調べます。次に、重要・通常の未使用予約枠を確保してから、残余を重要、通常の順で使う制御に置き換えます。分類が正しいことと、空き枠の確認と更新が一体であることはモデルの前提です。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 12` で第1章から累積して実行します。

```python
from z3 import And, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import (
    ControllerContract, check_counterexample, check_invariant_base,
    check_invariant_step,
)

previous = session.state
critical_offered, normal_offered = Int("c12_critical_offered"), Int("c12_normal_offered")
critical_min, normal_min = Int("c12_critical_min"), Int("c12_normal_min")
capacity, observed_capacity = Int("c12_capacity"), Int("c12_observed_capacity")
critical_used, normal_used = Int("c12_critical_used"), Int("c12_normal_used")
critical_observed, normal_observed = Int("c12_critical_observed"), Int("c12_normal_observed")


def positive(value):
    return If(value > 0, value, 0)


def minimum(left, right):
    return If(left < right, left, right)


def reserved_requirement(critical_in_use, normal_in_use):
    return (critical_in_use + normal_in_use +
            positive(critical_min - critical_in_use) +
            positive(normal_min - normal_in_use))


def updates(critical, normal):
    total = critical + normal
    old_hedge = previous["hedge_permitted"]
    kept_hedge = positive(total - (previous["sent"] - old_hedge))
    return {"priority_critical_offered": critical_offered,
            "priority_normal_offered": normal_offered,
            "priority_critical_admitted": critical,
            "priority_normal_admitted": normal,
            "hedge_permitted": kept_hedge,
            "sent": total, "limiter_admitted": total,
            "limiter_total_arrivals": total,
            "cancellation_retry_started": And(previous["cancellation_retry_started"],
                                                total > previous["retry_base_offered"])}


observed_free = observed_capacity - critical_observed - normal_observed
naive_critical = minimum(critical_offered, observed_free)
naive_normal = minimum(normal_offered, observed_free)
naive = session.extend(
    "chapter 12: independent priority admissions",
    [critical_offered >= 0, normal_offered >= 0,
     critical_offered + normal_offered == previous["sent"],
     critical_min >= 0, normal_min >= 0, capacity >= 0,
     critical_min + normal_min <= capacity,
     critical_used >= 0, normal_used >= 0, critical_used + normal_used <= capacity,
     observed_capacity >= 0, critical_observed >= 0, normal_observed >= 0,
     critical_observed + normal_observed <= observed_capacity],
    {**updates(naive_critical, naive_normal),
     "priority_capacity": capacity, "priority_observed_capacity": observed_capacity,
     "priority_critical_used": critical_used, "priority_normal_used": normal_used,
     "priority_critical_observed": critical_observed,
     "priority_normal_observed": normal_observed,
     "priority_critical_min": critical_min, "priority_normal_min": normal_min},
).add_contract(
    ControllerContract(
        "A12: priority capacity observation",
        lambda s: And(s["priority_observed_capacity"] == s["priority_capacity"],
                      s["priority_critical_observed"] == s["priority_critical_used"],
                      s["priority_normal_observed"] == s["priority_normal_used"],
                      reserved_requirement(s["priority_critical_used"],
                                           s["priority_normal_used"]) <= s["priority_capacity"]),
        lambda s: And(s["priority_critical_admitted"] + s["priority_normal_admitted"] == s["sent"],
                      s["priority_critical_admitted"] <= s["priority_critical_offered"],
                      s["priority_normal_admitted"] <= s["priority_normal_offered"],
                      s["priority_critical_admitted"] <= s["priority_observed_capacity"] -
                          s["priority_critical_observed"] - s["priority_normal_observed"],
                      s["priority_normal_admitted"] <= s["priority_observed_capacity"] -
                          s["priority_critical_observed"] - s["priority_normal_observed"]),
        lambda s: Implies(
            reserved_requirement(s["priority_critical_used"], s["priority_normal_used"]) <=
                s["priority_capacity"],
            reserved_requirement(s["priority_critical_used"] + s["priority_critical_admitted"],
                                 s["priority_normal_used"] + s["priority_normal_admitted"]) <=
                s["priority_capacity"]),
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat},
)
contract = naive.contracts[-1]
check_counterexample(
    "LS12-1: independent admissions consume another class's reservation",
    [*naive.constraints, contract.assumption(naive.state)],
    Not(contract.safety_constraint(naive.state)),
    sat,
    [capacity, critical_min, normal_min, critical_used, normal_used,
     critical_offered, normal_offered, naive_critical, naive_normal],
)

critical_reserved = positive(critical_min - critical_observed)
normal_reserved = positive(normal_min - normal_observed)
feasible = observed_free >= critical_reserved + normal_reserved
critical_base = minimum(critical_offered, critical_reserved)
normal_base = minimum(normal_offered, normal_reserved)
shared_free = positive(observed_free - critical_reserved - normal_reserved)
critical_extra = minimum(critical_offered - critical_base, shared_free)
normal_extra = minimum(normal_offered - normal_base, shared_free - critical_extra)
critical = If(feasible, critical_base + critical_extra, 0)
normal = If(feasible, normal_base + normal_extra, 0)
session = naive.extend(
    "chapter 12: reserve minimums before sharing capacity",
    [],
    updates(critical, normal),
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "protected reservations fail with inaccurate capacity observations",
    session.constraints,
    Not(contract.safety_constraint(session.state)),
    sat,
    [capacity, observed_capacity, critical_used, normal_used,
     critical_observed, normal_observed, critical, normal],
)
check_counterexample(
    "protected reservations fail under A12",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "reserved demand is rejected despite feasible observed reservations",
    [*session.constraints, feasible],
    Or(critical < minimum(critical_offered, critical_reserved),
       normal < minimum(normal_offered, normal_reserved)),
    unsat,
)

before = reserved_requirement(critical_used, normal_used) <= capacity
after = reserved_requirement(critical_used + critical, normal_used + normal) <= capacity
accurate = And(observed_capacity == capacity, critical_observed == critical_used,
               normal_observed == normal_used)
check_invariant_base(
    "priority reservation invariant holds for empty initial usage",
    [critical_min >= 0, normal_min >= 0, capacity >= critical_min + normal_min,
     critical_used == 0, normal_used == 0],
    before,
)
check_invariant_step(
    "priority reservation invariant is preserved by one admission",
    [*session.constraints, accurate],
    before,
    after,
)
```

| 問い | 結果と条件 |
| --- | --- |
| クラスごとに同じ空き枠を個別に確認すれば予約を守れるか | SC12違反はSAT。観測が正確で、受付前に予約を守っていても、個別受付の合計が予約または共有容量を破る割当てがあります。 |
| 最低予約を先に残す制御は常に安全か | SC12違反はSAT。実際の容量や使用量の観測が違えば破れます。A12の下では違反はUNSATです。 |
| 観測上の予約が収まる場合、予約に含まれる需要を拒否するか | UNSAT。この章に到達した送信案に対する性質です。CBやDeadlineなどが既に止めた需要の受付は保証しません。 |
| 予約を守る性質は繰り返し維持されるか | 空の初期使用量について基底はUNSAT。各判断で観測が正確で、同じ容量と予約が維持される遷移の帰納ステップもUNSATです。 |
| 先行契約はどうなるか | A0、A1、A3、A6、A8、A9、A10、A11のGuarantee違反はUNSATです。A2、A4、A5、A7、A11などの観測に関する前提違反は残ります。 |

第6章では、対象の試行が実行後の障害と分類されない場合にRetryを許可しません。分類の正しさ、複数BFF間の予約と更新の原子性、受付後の容量変動、枠の解放、クラス別の実際の待ち時間や進行性は、このモデルでは保証しません。例えば容量100、重要最低60、通常最低20は、変数に代入できる一例です。

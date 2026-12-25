---
title: "7-2 合成・分析・検証 — 受付結果で次の送信量を選ぶ"
---

:::message
この節ではSTPAを使い、Adaptive ThrottlingとRate Limiter、Retryが送信量に与える影響を分析します。Z3Pyで、観測の時点と予算を共有する条件を確かめます。分析・検証の手順は専門的な内容です。

設計上の結論から読む場合は、第3節に進めます。[7-3 設計判断へ進む](./07-adaptive-throttling-decisions)
:::

## 1. 分析の目的を定める

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L7-1　処理可能な集約機能をユーザーが使えない。 | H7-1　受付可能なReplicaがあるとき、BFFがサービスAのすべての送信を抑えている。 | SC7-1　観測した拒否の範囲に合わせて流量を調整する。 |
| L7-2　受付済みの要求も遅れ、ユーザーが応答期限に達する。 | H7-2　新規試行とRetryを合わせた送信数が、対象範囲の上限を超えている。 | SC7-2　最初の送信と追加試行を合わせた予算の上限を守る。 |

## 2. 制御構造を描く

サービスAのRate Limiterは受付を決めます。BFFのAdaptive Throttlingは、受付・拒否の件数、観測期間、ReplicaまたはQuotaの範囲を受け取り、送信前に通す量を決めます。受付結果は過去の処理の観測なので、BFFが見積もる余力と現在の処理能力にはずれがあり得ます。Retryは追加試行を要求し、同じ送信入口で予算を使います。

## 3. 不適切な制御アクションを特定する

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Service A Rate Limiter | Replica別予算と共有Quota | 受付数・拒否理由 | サーバー側Admission |
| Adaptive Throttling | epoch、現在上限、増減幅 | 期間付き受付率・p99 | BFFの次回送信量 |
| Retry Controller | 元要求Budgetと試行数 | 一時失敗・理由付き503 | 追加試行 |
| BFF CB | サービスA全体の状態 | 分類済み完了結果 | 通常送信の遮断 |

| ガイドワード | 送信上限を更新・適用するアクション |
| --- | --- |
| 提供しない | 最初の呼び出しとRetryが合計で許容される量を超えるときに、上限を適用しない。［H7-2］ |
| 提供する | Replica 1だけの受付拒否を根拠に、余力のあるReplica 2にも送信停止を適用する。［H7-1］ |
| 早すぎる・遅すぎる・順序が違う | 現在の容量が減った後に以前の受付件数で上限を増やす。［H7-2］ |
| 早く止めすぎる・長く適用しすぎる | 新しい受付の観測が届いても、局所拒否を理由とした全体の制限を維持する。［H7-1］ |

## 4. Loss Scenarioを特定する

1. LS7-1　受付0件のReplica 1の結果をサービスA全体に適用すると、80件を受け付けたReplica 2への送信まで止まります。［H7-1 → L7-1］
2. LS7-2　以前の期間に100件を受け付けた結果が遅れて届きます。その間に使える予算が40件に減っていれば、以前の結果を使った増加は過剰になります。［H7-2 → L7-2］
3. LS7-3　新規要求70件を上限80件の入口に通した後、Retry 20件を別の入口で送ると、合計90件になります。［H7-2 → L7-2］

## 5. Adaptive Throttlingを送信入口に合成する

前章までの送信案には初回試行とRetryが含まれます。この章では、Adaptive Throttlingが観測した受付件数をもとに一つの上限を決め、その送信案全体を制限します。受付結果の対象Replica、観測期間と受付件数を、現在の対象、期間と処理余力とは別々に表します。

Assumption A7は「受付結果が現在の期間と送信対象に対応し、受付件数から作った見積もりが現在の処理余力を超えないこと」です。Guarantee G7は「初回試行とRetryを合わせた送信数を適用上限以内にすること」、Safety Constraint SC7は「送信数を対象Replicaの現在の処理余力以内にすること」です。受付件数が現時点の余力を表すというA7は、観測結果の到着だけでは保証されません。

ここでは受付件数そのものを見積もりとして使い、増加幅と上限を変数にします。次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 7` で、第1〜6章の制御から順に実行します。

```python
from z3 import And, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
old_limit = Int("c7_old_limit")
increase = Int("c7_max_increase")
epoch = Int("c7_current_epoch")
feedback_epoch = Int("c7_feedback_epoch")
feedback_replica = Int("c7_feedback_replica")
accepted = previous["actual_samples"]
proposed = If(old_limit + increase < accepted, old_limit + increase, accepted)
naive_sent = If(previous["sent"] < proposed, previous["sent"], proposed)

naive = session.extend(
    "chapter 7: unscoped and undated throttle feedback",
    [old_limit >= 0, increase >= 0, epoch >= 0, feedback_epoch >= 0,
     Or(feedback_replica == 1, feedback_replica == 2)],
    {
        "throttle_epoch": epoch, "throttle_feedback_epoch": feedback_epoch,
        "throttle_feedback_replica": feedback_replica,
        "throttle_accepted": accepted, "throttle_limit": proposed,
        "sent": naive_sent, "limiter_admitted": naive_sent,
        "limiter_total_arrivals": naive_sent,
    },
).add_contract(
    ControllerContract(
        "A7: throttle feedback",
        lambda s: And(s["throttle_feedback_epoch"] == s["throttle_epoch"],
                      s["throttle_feedback_replica"] == s["replica_chosen"],
                      s["throttle_accepted"] <= s["replica_actual"]),
        lambda s: s["sent"] <= s["throttle_limit"],
        lambda s: s["sent"] <= s["replica_actual"],
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat},
)
check_counterexample(
    "LS7-1: zero feedback from another replica blocks a usable target",
    [*naive.constraints, feedback_replica == 1,
     previous["replica_chosen"] == 2, accepted == 0,
     previous["replica_actual"] > 0, previous["sent"] > 0],
    naive_sent == 0,
    sat,
    [feedback_replica, previous["replica_chosen"], accepted, previous["sent"]],
)
check_counterexample(
    "LS7-2: old feedback raises the limit past current capacity",
    [*naive.constraints, feedback_epoch < epoch,
     previous["sent"] > previous["replica_actual"]],
    And(proposed > old_limit, naive_sent > previous["replica_actual"]),
    sat,
    [feedback_epoch, epoch, accepted, old_limit, increase,
     previous["replica_actual"], naive_sent],
)

first_attempts, separate_retries = Int("c7_first_attempts"), Int("c7_separate_retries")
separate_limit = Int("c7_separate_limit")
check_counterexample(
    "LS7-3: independent entrances exceed a shared limit",
    [first_attempts >= 0, separate_retries >= 0, separate_limit > 0,
     first_attempts <= separate_limit, separate_retries <= separate_limit],
    first_attempts + separate_retries > separate_limit,
    sat,
    [first_attempts, separate_retries, separate_limit],
)

fresh_and_scoped = And(feedback_epoch == epoch,
                       feedback_replica == previous["replica_chosen"])
current_limit = If(fresh_and_scoped, proposed, old_limit)
controlled_sent = If(previous["sent"] < current_limit,
                     previous["sent"], current_limit)
session = naive.extend(
    "chapter 7: reject stale or wrong-scope feedback",
    [],
    {"throttle_limit": current_limit, "sent": controlled_sent,
     "limiter_admitted": controlled_sent, "limiter_total_arrivals": controlled_sent},
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat},
)
check_counterexample(
    "stale or wrong-scope feedback changes the stored limit",
    [*session.constraints, Not(fresh_and_scoped)],
    current_limit != old_limit,
    unsat,
)
check_counterexample(
    "fresh zero observations produce a nonzero limit",
    [*session.constraints, fresh_and_scoped, accepted == 0],
    current_limit != 0,
    unsat,
)
check_counterexample(
    "fresh higher observations and positive increase fail to raise the limit",
    [*session.constraints, fresh_and_scoped, accepted > old_limit, increase > 0],
    current_limit <= old_limit,
    unsat,
)
check_counterexample(
    "shared throttle entrance sends more than its limit",
    session.constraints,
    controlled_sent > current_limit,
    unsat,
)
contract = session.contracts[-1]
check_counterexample(
    "SC7 violation when throttle feedback is current, scoped and conservative",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 別のReplicaの受付0件を全体に適用するとどうなるか | SAT。処理余力のある送信先があっても送信を止める割当てがあります。 |
| 過去の受付件数で上限を更新するとどうなるか | SAT。上限が増え、現在のReplicaの処理余力を超える割当てがあります。 |
| 初回試行とRetryに別々の上限を適用すると合計を超えるか | SAT。各入口が上限以内でも、その合計は上限を超え得ます。 |
| 古い期間または別Replicaの観測で上限が変わるか | UNSAT。更新を拒否して前の上限を維持するモデルです。 |
| A7とSC7は常に維持されるか | それぞれSAT。古い上限の維持は、現在の容量以内であることを保証しません。A7を満たす条件ではSC7の違反はUNSATです。 |
| 第1〜6章の契約はどうなるか | BFF枠、CB、Quota、Retry BudgetのGuaranteeは維持されます。Replicaの実余力、Probe、登録・Readyに関する前提違反は引き続き残ります。 |

観測の範囲と期間を照合しても、最後に採用した上限が現在の容量以内かは別途確かめる必要があります。複数のBFFが独立に上限を持つ場合、その合計を共有容量以内にするには予算の配分が必要です。応答の遅れに対する制御ループの収束や、Replica数が変化する複数期間の挙動は、この一回の判断には含めていません。

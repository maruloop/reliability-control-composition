---
title: "3-2 合成・分析・検証 — 観測範囲と遮断範囲を合わせる"
---

:::message
この節ではSTPAで、BFFのサービスA向けCB、Load Balancer（LB）、サービスAのReplicaごとのRate Limiterを合成します。Z3Pyで、局所的な受付拒否からサービスA全体が遮断される条件と、送信先を選ぶときの安全制約を確かめます。

分析と検証の手順は専門的な内容です。実務上の判断から読むこともできます。[3-3 設計判断へ進む](./03-load-balancing-decisions)
:::

## 1. 分析の目的を定める

サービスAを複数のReplicaに広げ、それぞれが自分の受付上限を持ちます。BFFの集約APIにはサービスAとサービスBの情報が必要です。この節ではサービスBとサービスCの応答に余裕があるとし、サービスAのReplica選択を追います。サービスAのReplicaは、処理に必要な共有資源を使うことがあり、その場合は共有Quotaも考えます。

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L3-1　ユーザーが提供可能な集約結果を得られない。 | H3-1　リクエストを処理できるReplicaと共有の余力がある間に、BFFからサービスAへの送信が止まる。 | SC3-1　受付可能なReplicaがある条件で、局所的な拒否だけを理由にサービスA全体への呼び出しを止めない。 |
| L3-2　サービスAが引き受けた処理に必要な資源を使えず、ユーザーが許容時間内に結果を得られない。 | H3-2　共有の受付余力がない間に、追加の要求が共有の受付や処理の資源を消費する。 | SC3-2　局所予算と共有Quotaの両方の範囲内で新しい呼び出しを開始する。 |

H3-2で考えるのは、受付前に接続や判定の処理が発生し、その処理もすでに引き受けた要求と資源を共有する構成です。ローカルの受付上限を守れていることから、共有資源の空きは判断できません。

## 2. 制御構造を描く

TODO BFFのサービスA向けCBとLB、サービスAの各ReplicaのRate Limiter、共有Quotaの観測範囲を図にする。

| 制御器 | 制御対象とアクション | フィードバック | プロセスモデル |
| --- | --- | --- | --- |
| BFFのLB | 候補表を更新し、新しい呼び出しの送信先を選ぶ。 | Replicaの識別子、候補更新、観測済みの健全性と受付余力、共有Quota。 | どのReplicaがどの条件で現在の要求を受け付けられるか。候補表に書いた状態と実際の状態には更新の時間差がある。 |
| BFFのサービスA向けCB | サービスAへの新しい通常呼び出しを許可・遮断する。 | そのサービスへの呼び出しの結果と、受付拒否の理由。 | CLOSED、OPEN、HALF_OPEN、およびサービスAの観測窓内の結果。 |
| サービスAの各Rate Limiter | 対応するReplicaでリクエストの受付を許可・拒否する。 | 自身の受付周期の使用済み予算。共有Quotaの強制は同じ範囲で観測できる場合に成立する。 | 自身に割り当てられた予算の残り。別のReplicaの予算は独立に変わる。 |

サービスAのReplica 1が返す拒否には、正常な受付拒否という意味と、Replica 1で生じたという範囲が必要です。前者をCBの失敗率分類に使い、後者をLBが次の送信先を選ぶときに使います。サービスBとサービスCへのCBはそれぞれ対応するサービスの結果で判断します。

## 3. 不適切な制御アクションを特定する

### CA3-1　LBがReplicaの候補表を更新する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA3-1　停止したReplicaに代わって処理できるReplicaが登録されたとき、LBが利用可能な候補を追加しない。［H3-1］ |
| 提供する | UCA3-2　Replica 1の局所拒否を受けて、LBが対象パラメータにサービスA全体を指定し、受付可能なReplica 2まで候補から外す。［H3-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA3-3　Replicaの受付が再開された後に古い除外通知を処理し、新しい復帰状態を上書きする。［H3-1］ |
| 早く止めすぎる・長く適用しすぎる | UCA3-4　Replicaが健全に戻りリクエストを処理できる間も、LBがそのReplicaの除外を継続する。［H3-1］ |

### CA3-2　LBが次の呼び出しの送信先を選ぶ

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA3-5　現在の要求を処理できる候補があり共有Quotaも使えるとき、LBが送信先を選ばない。［H3-1］ |
| 提供する | UCA3-6　共有Quotaがゼロのとき、LBが局所の残予算だけでReplicaを選び、追加の送信を許可する。［H3-2］ |
| 早すぎる・遅すぎる・順序が違う | UCA3-7　LBが余力を観測した後で、別のBFFが共有Quotaを使い切ったことを反映する前に送信を許可する。［H3-2］ |
| 早く止めすぎる・長く適用しすぎる | このアクションは一件の送信先を選ぶ離散的な判断です。候補表の保持期間はCA3-1で扱います。 |

### CA3-3　BFFのCBがサービスAへの通常呼び出しを遮断する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA3-8　共有先で処理に必要な資源が尽き、追加の呼び出しで受付済み処理の待ちが増えるとき、CBが遮断を提供しない。［H3-2］ |
| 提供する | UCA3-9　Replica 1の正常な拒否を、サービスA全体の処理失敗とみなし、受け付けられるReplica 2への呼び出しも止める。［H3-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA3-10　拒否の理由と対象を分類する前に失敗率を更新し、正常な拒否が閾値を超えた時点で遮断を始める。［H3-1］ |
| 早く止めすぎる・長く適用しすぎる | UCA3-11　送信先に処理の余力が戻り、該当するサービスA向けの復旧試行で確認できた後も、通常呼び出しの遮断を続ける。［H3-1］ |

既存のRate Limiterに対する安全制約は、第2章の受付上限と理由を引き継ぎます。この章で加えた論点は、局所的な拒否を返しても、そのReplicaの外にある容量は使える場合があることです。

## 4. Loss Scenarioを特定する

1. LS3-1　Replica 1のRate Limiterは自分の受付予算を守り、上限を超えた呼び出しに正常な `503` を返す。LBは余力のあるReplica 2を選べる。CBの入力で拒否理由の情報が失われると、CBは5xxの割合に従ってサービスA全体を遮断し、LBの選択先に通信が届かない。［UCA3-9、UCA3-10 → H3-1 → L3-1］
2. LS3-2　Replica 2の実際の受付は復旧したが、復帰より前の除外判定が候補表に残る。Replica 1が上限に達すると、LBには現在の要求を処理できる候補が一つも見えない。［UCA3-3、UCA3-4、UCA3-5 → H3-1 → L3-1］
3. LS3-3　Replica 2にローカル予算が残っている。共有Quotaは別のReplicaで消費されたが、その情報がLBに届く前に、LBがReplica 2に送る。受け付けられない要求の判定も共有資源を使う場合は、すでに受け付けた処理まで待たされる。［UCA3-6、UCA3-7 → H3-2 → L3-2］

## 5. 前章までの契約をLoad Balancerと合成する

第2章の判断では、BFFは正確な拒否理由を受け取り、正常な受付拒否をCBの失敗集計から外します。第3章ではサービスAのReplicaごとの残予算と共有QuotaをLBが観測して送信先を選びます。新たなAssumption A3は「LBが送信判断に使う共有Quotaが、送信時に実際に確保できる量を超えない」です。

| 契約 | Assumption | Guarantee・安全制約 |
| --- | --- | --- |
| 第1章のCB | A1：完了結果の分類が正しい。 | G1：観測に基づいて遮断する。SC1：OPENの適用中は通常送信しない。 |
| 第2章のRate Limiter | A2：選択先の予算が実際に使える処理能力を超えない。 | G2：送信数は選択先の予算以下。SC2：送信数は選択先の実際の余力以下。 |
| LBと共有Quota | A3：送信判断に用いるQuotaは送信時の実際の残量以下。 | G3：送信数は観測したQuota以下。SC3：送信数は実際のQuota以下。 |

前章の `session` からCBの判定と受付制御を引き継ぎ、2つのReplicaの予算と共有Quotaを送信判断につなぎます。各Replicaの実際の余力と観測した余力は別の変数です。LBが先にQuotaを観測し、別のBFFがその後にQuotaを消費する場合と、送信時にQuotaを原子的に確保する場合を比べます。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 3` で第1章から順に実行します。

```python
from z3 import And, If, Implies, Int, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
replica1_observed = Int("c3_replica1_observed_budget")
replica2_observed = Int("c3_replica2_observed_budget")
replica1_actual = Int("c3_replica1_actual_capacity")
replica2_actual = Int("c3_replica2_actual_capacity")
shared_quota = Int("c3_shared_quota")
chosen = If(replica1_observed > 0, 1, If(replica2_observed > 0, 2, 0))
chosen_observed = If(chosen == 1, replica1_observed,
                     If(chosen == 2, replica2_observed, 0))
chosen_actual = If(chosen == 1, replica1_actual,
                   If(chosen == 2, replica2_actual, 0))
limited = If(previous["offered"] < chosen_observed,
             previous["offered"], chosen_observed)
limited = If(limited < shared_quota, limited, shared_quota)
pool_available = previous["pool_capacity"] - previous["pool_occupied"]
limited = If(limited < pool_available, limited, pool_available)
sent = If(previous["cb_applied_open"], 0, limited)

lb = session.extend(
    "chapter 3: select a replica and apply shared quota",
    [replica1_observed >= 0, replica2_observed >= 0,
     replica1_actual >= 0, replica2_actual >= 0, shared_quota >= 0],
    {
        "replica_chosen": chosen,
        "replica1_observed_budget": replica1_observed,
        "replica2_observed_budget": replica2_observed,
        "replica1_actual_capacity": replica1_actual,
        "replica2_actual_capacity": replica2_actual,
        "replica_observed": chosen_observed,
        "replica_actual": chosen_actual,
        "quota_observed": shared_quota,
        "quota_actual": shared_quota,
        "limiter_budget": chosen_observed,
        "limiter_capacity": chosen_actual,
        "limiter_admitted": sent,
        "limiter_total_arrivals": sent,
        "sent": sent,
    },
).add_contract(
    ControllerContract(
        "A3: quota observation",
        lambda s: s["quota_observed"] <= s["quota_actual"],
        lambda s: And(s["sent"] <= s["quota_observed"],
                      s["sent"] <= s["replica_observed"],
                      s["limiter_admitted"] == s["sent"],
                      s["limiter_total_arrivals"] == s["sent"]),
        lambda s: s["sent"] <= s["quota_actual"],
    )
)
lb.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat,
     "A3: quota observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": unsat,
     "A3: quota observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat,
     "A3: quota observation": unsat},
)
check_counterexample(
    "LS3-2: stale candidate hides a usable replica",
    [*lb.constraints, replica1_observed == 0, replica2_observed == 0,
     replica2_actual > 0, shared_quota > 0, previous["offered"] > 0],
    And(chosen == 0, sent == 0),
    sat,
    [replica1_observed, replica2_observed, replica2_actual, shared_quota],
)

other_consumption = Int("c3_other_bff_consumption")
remaining_quota = shared_quota - other_consumption
stale = lb.extend(
    "chapter 3: another BFF spends quota after observation",
    [other_consumption >= 0, other_consumption <= shared_quota],
    {"quota_actual": remaining_quota},
)
stale.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat,
     "A3: quota observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": unsat,
     "A3: quota observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat,
     "A3: quota observation": sat},
)
check_counterexample(
    "LS3-3: stale shared quota permits overcommitment",
    stale.constraints,
    stale.state["sent"] > stale.state["quota_actual"],
    sat,
    [shared_quota, other_consumption, replica1_observed,
     replica2_observed, previous["offered"]],
)

reserved = If(limited < remaining_quota, limited, remaining_quota)
reserved_sent = If(previous["cb_applied_open"], 0, reserved)
session = stale.extend(
    "chapter 3: reserve the current shared quota atomically",
    [],
    {
        "quota_observed": remaining_quota,
        "quota_actual": remaining_quota,
        "limiter_admitted": reserved_sent,
        "limiter_total_arrivals": reserved_sent,
        "sent": reserved_sent,
    },
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat,
     "A3: quota observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": unsat,
     "A3: quota observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat,
     "A3: quota observation": unsat},
)
check_counterexample(
    "quota exhaustion prevents dispatch",
    [*session.constraints, remaining_quota == 0],
    session.state["sent"] > 0,
    unsat,
)
check_counterexample(
    "eligible replica with capacity and a closed CB receives no calls",
    [*session.constraints, ~previous["cb_applied_open"],
     chosen_observed > 0, chosen_actual > 0, remaining_quota > 0,
     previous["offered"] > 0, pool_available > 0],
    session.state["sent"] == 0,
    unsat,
)

old_status_samples = previous["actual_samples"] + previous["limiter_refusals"]
old_status_failures = previous["actual_failures"] + previous["limiter_refusals"]
old_status_trip = And(old_status_samples >= previous["min_samples"],
                      old_status_failures >= previous["failure_threshold"])
sent_without_reason = If(old_status_trip, 0, reserved)
check_counterexample(
    "LS3-1: lost refusal reason blocks a usable replica",
    [*session.constraints, previous["actual_failures"] == 0,
     previous["limiter_refusals"] > 0, replica1_observed == 0,
     replica2_observed > 0, replica2_actual > 0, remaining_quota > 0,
     previous["offered"] > 0, pool_available > 0],
    And(old_status_trip, chosen == 2, sent_without_reason == 0),
    sat,
    [previous["limiter_refusals"], replica2_observed, replica2_actual,
     remaining_quota, previous["failure_threshold"]],
)
```

| 問い | 結果と条件 |
| --- | --- |
| 第1章と第2章の契約は維持されるか | 正しい拒否理由を使う場合、A1・G1・SC1の違反はUNSAT。A2とSC2の違反はSATで、Replicaの観測が実余力より大きいリスクが残ります。 |
| 古い候補情報が使えるReplicaを隠せるか | SAT。観測上は候補がない一方で、サービスAのReplica 2には実余力があります。 |
| 他のBFFがQuotaを消費した後も古い値で送れるか | A3違反とSC3違反がSAT。それぞれ前提違反と過剰送信を別の問い合わせで確認します。 |
| 最新Quotaを送信時に原子的に確保できるか | A3・SC3の違反はUNSAT。取得した枠を同時に別のBFFへ割り当てない実装が前提です。 |
| 正常な拒否の理由が失われるとどうなるか | SAT。サービスAのReplica 2に余力があっても、古いステータス分類ならCBがサービスA全体を遮断する割当てがあります。 |

このモデルは一度の送信判断を扱います。LB候補の更新遅延をどう検知するか、Replicaの実余力をどう確保するか、複数の送信が同時に競合するときの実装はモデル外です。Quotaの検査は、各BFFが独立に値を読み、その後に消費するだけでは成立しません。

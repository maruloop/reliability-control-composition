---
title: "4-2 合成・分析・検証 — 通信先の健全性を判断する"
---

:::message
STPAを使い、Service Discovery、Health Checking、Outlier Detectionの判断がLBの候補に届く経路を調べます。Z3Pyによる前提と安全制約の検証は専門的な内容です。

設計上の結論だけを読む場合は、第3節に進めます。[4-3 設計判断へ進む](./04-health-checking-decisions)
:::

## 1. 分析の目的と安全制約

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L4-1　ユーザーが集約APIの応答を許容時間内に得られない。 | H4-1　受付できないサービスAのReplicaが送信先に残る。 | SC4-1　リクエストを処理する能力の観測に基づいて候補を更新する。 |
| L4-2　処理可能な集約機能をユーザーが使えない。 | H4-2　実際には処理できるサービスAのReplicaが、候補表から外れ続ける。 | SC4-2　観測が無効になった時点と再評価の条件を定める。 |

## 2. 制御構造

Service Discoveryは候補の存在と参加状態を伝えます。Health Checkingは能動的なProbeの結果を返します。Outlier Detectionは実通信で観測した失敗を用いて、一定期間の除外を選びます。LBのプロセスモデルには観測済みの判定と除外の期限があり、Replicaの現在の処理能力はそれぞれの観測が届くまで変わり得ます。

## 3. 不適切な候補の維持

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Service Discovery | 登録済み・削除済みの候補 | 登録イベントと時刻 | 候補への参加可否 |
| Health Checker | Probe成功とReadiness | Probe結果・応答時刻 | 能動Probeの判定 |
| Outlier Detector | 連続失敗数・除外期限 | 実要求のp99・5xx・503理由 | Replica単位の除外 |
| BFF CB | サービスAの全体状態 | 完了結果と分類済み理由 | サービスA全体の送信 |

| ガイドワード | LBが候補として維持するアクション |
| --- | --- |
| 提供しない | 実際に処理できるReplicaが、有効な観測を得た後も候補へ戻らない。［H4-2］ |
| 提供する | Probeで接続できた事実だけを使い、実際のリクエストを処理できないReplicaを維持する。［H4-1］ |
| 早すぎる・遅すぎる・順序が違う | Discoveryによる削除より前の観測で候補を作り、削除後もその表を使う。［H4-1］ |
| 早く止めすぎる・長く適用しすぎる | 認証に失敗したProbeを根拠に全候補の利用を止めるか、古い失敗を使って除外を続ける。［H4-2］ |

## 4. Loss Scenario

1. LS4-1　Probeが通る経路では200が返るものの、実リクエストは接続プールで滞留します。実通信の失敗が除外判定に達するまで、LBはそのReplicaへ送ります。［H4-1 → L4-1］
2. LS4-2　Probeの資格情報だけが無効です。サービスAは通常のリクエストを処理できますが、すべてのProbeが401になり、LBが健全な候補まで外します。［H4-2 → L4-2］
3. LS4-3　接続プールが回復した後も、前の失敗で設定した除外期間が残っています。更新を受け取るまで候補が減ったままになります。［H4-2 → L4-2］

## 5. 健全性の観測をLBに合成する

第3章のLBは候補の観測済み予算と共有Quotaから送信を判断しました。ここにDiscovery、Readiness、Probeと除外期限を加えます。LBが候補に残すReplicaについて、Probeが実リクエストを処理できる状態を正しく反映することをAssumption A4とします。候補選択は登録済み・Ready・Probe成功・除外期限切れを条件とし、実際に処理不能なReplicaへ送信しないことをSafety Constraint SC4とします。

Probeと実際の状態は別の変数です。したがって、Probeが成功しても実リクエストが失敗する場合や、Probeの資格情報の問題で健全なReplicaを外す場合を表現できます。下のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 4` で、第1〜3章の合成モデルから順に実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
registered1, registered2 = Bool("c4_registered1"), Bool("c4_registered2")
ready1, ready2 = Bool("c4_ready1"), Bool("c4_ready2")
probe1, probe2 = Bool("c4_probe1"), Bool("c4_probe2")
serves1, serves2 = Bool("c4_serves1"), Bool("c4_serves2")
now = Int("c4_now")
excluded1, excluded2 = Int("c4_excluded_until1"), Int("c4_excluded_until2")
eligible1 = And(registered1, ready1, probe1, excluded1 <= now)
eligible2 = And(registered2, ready2, probe2, excluded2 <= now)
chosen = If(And(eligible1, previous["replica1_observed_budget"] > 0), 1,
            If(And(eligible2, previous["replica2_observed_budget"] > 0), 2, 0))
observed = If(chosen == 1, previous["replica1_observed_budget"],
              If(chosen == 2, previous["replica2_observed_budget"], 0))
actual = If(chosen == 1, previous["replica1_actual_capacity"],
            If(chosen == 2, previous["replica2_actual_capacity"], 0))
selected_eligible = Or(And(chosen == 1, eligible1), And(chosen == 2, eligible2))
selected_serves = Or(And(chosen == 1, serves1), And(chosen == 2, serves2))
allowed = If(previous["offered"] < observed, previous["offered"], observed)
allowed = If(allowed < previous["quota_actual"], allowed, previous["quota_actual"])
pool_free = previous["pool_capacity"] - previous["pool_occupied"]
allowed = If(allowed < pool_free, allowed, pool_free)
sent = If(previous["cb_applied_open"], 0, allowed)

session = session.extend(
    "chapter 4: discovery and health evidence",
    [now >= 0, excluded1 >= 0, excluded2 >= 0],
    {
        "health_registered1": registered1, "health_registered2": registered2,
        "health_ready1": ready1, "health_ready2": ready2,
        "health_probe1": probe1, "health_probe2": probe2,
        "health_serves1": serves1, "health_serves2": serves2,
        "health_excluded1": excluded1, "health_excluded2": excluded2,
        "health_now": now, "health_eligible1": eligible1, "health_eligible2": eligible2,
        "health_selected_eligible": selected_eligible,
        "health_selected_serves": selected_serves,
        "replica_chosen": chosen, "replica_observed": observed,
        "replica_actual": actual, "limiter_budget": observed,
        "limiter_capacity": actual, "limiter_admitted": sent,
        "limiter_total_arrivals": sent, "sent": sent,
    },
).add_contract(
    ControllerContract(
        "A4: health evidence",
        lambda s: And(
            Implies(And(s["health_registered1"], s["health_ready1"],
                        s["health_excluded1"] <= s["health_now"]),
                    s["health_probe1"] == s["health_serves1"]),
            Implies(And(s["health_registered2"], s["health_ready2"],
                        s["health_excluded2"] <= s["health_now"]),
                    s["health_probe2"] == s["health_serves2"]),
        ),
        lambda s: Implies(s["sent"] > 0, s["health_selected_eligible"]),
        lambda s: Implies(s["sent"] > 0, s["health_selected_serves"]),
    )
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat},
)
check_counterexample(
    "LS4-1: probe succeeds while replica cannot serve",
    [*session.constraints, registered1, ready1, probe1, ~serves1,
     excluded1 <= now, previous["replica1_observed_budget"] > 0,
     previous["offered"] > 0, previous["quota_actual"] > 0,
     pool_free > 0, ~previous["cb_applied_open"]],
    And(chosen == 1, sent > 0),
    sat,
    [registered1, ready1, probe1, serves1, previous["offered"]],
)
check_counterexample(
    "LS4-2: failed probe hides a healthy replica",
    [*session.constraints, registered2, ready2, ~probe2, serves2,
     excluded2 <= now, ~eligible1,
     previous["replica2_observed_budget"] > 0],
    And(chosen == 0, sent == 0),
    sat,
    [registered2, ready2, probe2, serves2],
)
check_counterexample(
    "LS4-3: unexpired exclusion hides recovery",
    [*session.constraints, registered2, ready2, probe2, serves2,
     excluded2 > now, ~eligible1,
     previous["replica2_observed_budget"] > 0],
    And(chosen == 0, sent == 0),
    sat,
    [now, excluded2],
)
check_counterexample(
    "healthy registered replica remains excluded after exclusion expires",
    [*session.constraints, registered1, ready1, probe1, excluded1 <= now],
    Not(eligible1),
    unsat,
)
check_counterexample(
    "a removed replica is never selected",
    [*session.constraints, ~registered1],
    chosen == 1,
    unsat,
)
contract = session.contracts[-1]
check_counterexample(
    "SC4 violation with accurate health evidence",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 古い、または実リクエストと異なるProbeで送信できない候補を選ぶか | SAT。実際に送信し、対象が処理できない条件を加えています。 |
| Probe失敗や未終了の除外期間で復旧した候補を隠すか | それぞれSAT。もう一方にも有効な候補がない場合です。 |
| Discoveryの登録がないReplicaを候補に選ぶか | UNSAT。登録状態が最新で選択前に適用されるモデルです。 |
| A4が成立する場合にSC4を破るか | UNSAT。登録・Ready・期限・Probeの判定に使う値が正確に適用される範囲です。 |
| 先行章の契約 | A0・A1・A3と各Guaranteeの違反はUNSAT。A2とSC2には、観測したReplica余力が実余力を超える反例が残ります。 |

Probe設定の誤りや観測の鮮度は制御器の外に置いています。第5章では、Panic Modeが異常と判定された候補を戻すことで、この章の候補選択のGuaranteeやSC4に何が起こるかを検査します。

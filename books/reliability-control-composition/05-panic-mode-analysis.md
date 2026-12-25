---
title: "5-2 合成・分析・検証 — 候補が減ったときに可用性を守る"
---

:::message
STPAを使い、LBのPanic Modeが健全性判定による除外を緩めたときと、BFFのCBが遮断を維持したときを分析します。Z3Pyで行う前提と安全制約の検証は専門的な内容です。

設計上の結論から読む場合は、第3節に進めます。[5-3 設計判断へ進む](./05-panic-mode-decisions)
:::

## 1. 分析の目的と安全制約

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L5-1　提供できる集約機能をユーザーが使えない。 | H5-1　一斉に異常判定され、実際には処理できるReplicaへ送れない。 | SC5-1　一斉除外の根拠と、候補を再評価できる条件を決める。 |
| L5-2　ユーザーが許容時間内に応答を得られない。 | H5-2　実際に接続不能なReplicaへの試行で、BFFの共有枠が占有される。 | SC5-2　通常の除外を緩める範囲と、追加試行に使える枠を制限する。 |

## 2. 制御構造

LBは、有効な候補の数と健全と判定したReplicaの割合を観測し、通常の除外を緩めるか決めます。Panic Modeの候補に含められるのは、その時点でDiscoveryやReadinessが参加を認めたReplicaです。BFFが新しい送信を許可するかは、BFFのCBの状態にも依存します。

## 3. 不適切な除外の緩和

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Health Checker | 健全候補数とProbe理由 | Probe結果・Readiness | 通常除外 |
| Panic Mode | 登録候補、健全割合、発動状態 | 候補数・実要求失敗 | 除外規則の緩和 |
| LB | 復帰候補と送信量 | Replica選択結果 | 次の宛先 |
| BFF CB | OPEN/CLOSEDと試行枠 | 完了結果・理由付き503 | サービスA全体の送信 |

| ガイドワード | Panic Modeで候補の範囲を広げるアクション |
| --- | --- |
| 提供しない | Probe設定ミスにより健全なReplicaが多数除外されたときに、健全性判定を再評価しない。［H5-1］ |
| 提供する | 実際に接続不能なReplicaが多いときに広く候補に戻し、追加試行を増やす。［H5-2］ |
| 早すぎる・遅すぎる・順序が違う | 新しいReplicaの参加条件が揃う前に、健全性による除外と一緒にReadinessまで解除する。［H5-2］ |
| 早く止めすぎる・長く適用しすぎる | 一度のProbe成功で緩和を止めて候補を減らすか、実障害が判明した後も緩和を続ける。［H5-1、H5-2］ |

## 4. Loss Scenario

1. LS5-1　評価対象3台中2台がProbe設定ミスで除外されます。実際には3台が動いていても、通常のLBは残る1台に送信を集中させます。［H5-1 → L5-1］
2. LS5-2　同じ1/3の観測が本物の障害からも得られます。候補を戻せば、接続できないReplicaにも試行が届き、待機枠を使います。［H5-2 → L5-2］
3. LS5-3　LBがPanic Modeに入るより先にBFFのCBがOPENになります。候補を復帰させてもBFFからの送信が許可されない間は、サービスAへ要求が届きません。［H5-1 → L5-1］

## 5. Panic Modeを前章の候補選択に合成する

第4章では、登録・Ready・Probe・除外期限を満たす候補だけを選ぶGuarantee G4を置きました。Panic Modeは、登録済みかつReadyのReplicaのうち健全と判定された数が、指定した数を下回る場合、Probeと除外期限の条件を緩めます。ここでは割合の閾値を、判断時点で必要な健全候補数に換算した整数 `minimum_healthy` として扱います。

Panic ModeのAssumption A5は「Discoveryの登録状態とReadinessの観測が実際の状態と一致すること」です。Guarantee G5は、観測上、登録済みかつReadyの候補だけを選ぶことです。Safety Constraint SC5は、実際にも登録されReadyである候補にだけ送信することです。緩和による追加送信には、この一回の判断で使える予算を設けます。

第4章までの `session` からProbe、登録、予算、CB、QuotaとBFFの共有枠を引き継ぎ、同じ送信判断にPanic Modeを追加します。第4章の前提が成立していても、G4を維持できるかを確認します。次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 5` で第1章から順に実行できます。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
real_registered1 = Bool("c5_real_registered1")
real_registered2 = Bool("c5_real_registered2")
real_ready1 = Bool("c5_real_ready1")
real_ready2 = Bool("c5_real_ready2")
minimum_healthy = Int("c5_minimum_healthy")
panic_budget = Int("c5_panic_budget")
available1 = And(previous["health_registered1"], previous["health_ready1"])
available2 = And(previous["health_registered2"], previous["health_ready2"])
registered_count = If(available1, 1, 0) + If(available2, 1, 0)
healthy_count = (If(previous["health_eligible1"], 1, 0)
                 + If(previous["health_eligible2"], 1, 0))
panic = And(registered_count > 0, healthy_count < minimum_healthy)
candidate1 = And(available1, Or(previous["health_eligible1"], panic))
candidate2 = And(available2, Or(previous["health_eligible2"], panic))
chosen = If(And(candidate1, previous["replica1_observed_budget"] > 0), 1,
            If(And(candidate2, previous["replica2_observed_budget"] > 0), 2, 0))
observed = If(chosen == 1, previous["replica1_observed_budget"],
              If(chosen == 2, previous["replica2_observed_budget"], 0))
actual = If(chosen == 1, previous["replica1_actual_capacity"],
            If(chosen == 2, previous["replica2_actual_capacity"], 0))
selected_eligible = Or(And(chosen == 1, previous["health_eligible1"]),
                       And(chosen == 2, previous["health_eligible2"]))
selected_serves = Or(And(chosen == 1, previous["health_serves1"]),
                     And(chosen == 2, previous["health_serves2"]))
selected_available = Or(And(chosen == 1, available1), And(chosen == 2, available2))
selected_real_available = Or(And(chosen == 1, real_registered1, real_ready1),
                             And(chosen == 2, real_registered2, real_ready2))
allowed = If(previous["offered"] < observed, previous["offered"], observed)
allowed = If(allowed < previous["quota_actual"], allowed, previous["quota_actual"])
pool_free = previous["pool_capacity"] - previous["pool_occupied"]
allowed = If(allowed < pool_free, allowed, pool_free)
allowed = If(And(panic, panic_budget < allowed), panic_budget, allowed)
sent = If(previous["cb_applied_open"], 0, allowed)

session = session.extend(
    "chapter 5: panic mode relaxes health exclusion",
    [minimum_healthy > 0, minimum_healthy <= 2, panic_budget >= 0,
     Implies(registered_count > 0, minimum_healthy <= registered_count)],
    {
        "panic": panic, "panic_budget": panic_budget,
        "panic_real_registered1": real_registered1, "panic_real_registered2": real_registered2,
        "panic_real_ready1": real_ready1, "panic_real_ready2": real_ready2,
        "panic_selected_available": selected_available,
        "panic_selected_real_available": selected_real_available,
        "health_selected_eligible": selected_eligible,
        "health_selected_serves": selected_serves,
        "replica_chosen": chosen, "replica_observed": observed,
        "replica_actual": actual, "limiter_budget": observed,
        "limiter_capacity": actual, "limiter_admitted": sent,
        "limiter_total_arrivals": sent, "sent": sent,
    },
).add_contract(
    ControllerContract(
        "A5: registration and readiness feedback",
        lambda s: And(
            s["health_registered1"] == s["panic_real_registered1"],
            s["health_registered2"] == s["panic_real_registered2"],
            s["health_ready1"] == s["panic_real_ready1"],
            s["health_ready2"] == s["panic_real_ready2"],
        ),
        lambda s: Implies(s["sent"] > 0, s["panic_selected_available"]),
        lambda s: Implies(s["sent"] > 0, s["panic_selected_real_available"]),
    )
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat},
)
common = [*session.constraints, available1, ~previous["health_eligible1"],
          previous["replica1_observed_budget"] > 0, previous["offered"] > 0,
          previous["quota_actual"] > 0, pool_free > 0, panic_budget > 0,
          ~previous["cb_applied_open"]]
check_counterexample(
    "LS5-1: panic restores a usable excluded replica",
    [*common, previous["health_serves1"]],
    And(panic, chosen == 1, sent > 0),
    sat,
    [minimum_healthy, registered_count, healthy_count, panic_budget],
)
check_counterexample(
    "LS5-2: the same panic condition sends to a failed replica",
    [*common, ~previous["health_serves1"]],
    And(panic, chosen == 1, sent > 0),
    sat,
    [minimum_healthy, registered_count, healthy_count, panic_budget],
)
check_counterexample(
    "LS5-3: an applied OPEN circuit permits no normal send",
    [*session.constraints, previous["cb_applied_open"]],
    sent > 0,
    unsat,
)
check_counterexample(
    "panic selects a candidate that is not observed as registered and ready",
    session.constraints,
    And(sent > 0, ~selected_available),
    unsat,
)
check_counterexample(
    "panic sends more than its per-decision budget",
    session.constraints,
    And(panic, sent > panic_budget),
    unsat,
)
registration_contract = session.contracts[-1]
check_counterexample(
    "SC5 violation when registration and readiness feedback is accurate",
    [*session.constraints, registration_contract.assumption(session.state)],
    Not(registration_contract.safety_constraint(session.state)),
    unsat,
)
```

| 問い | 結果と範囲 |
| --- | --- |
| 実際に使える除外候補をPanic Modeで戻せるか | SAT。該当Replicaが登録済みかつReadyで、送信予算とBFFの空き枠がある場合です。 |
| 同じ条件で実際に処理できない候補にも送れるか | SAT。Probeの失敗が設定ミスか実障害かは候補数だけから区別できません。 |
| 第4章のA4が成り立つ場合、G4の違反はあるか | SAT。正確に異常と観測された候補もPanic Modeでは選べるため、G4を引き継げません。SC4の違反もSATです。 |
| 未登録・未Readyの候補を観測上選べるか | UNSAT。ただし登録とReadyの観測自体が古い場合、実状態に対するSC5の違反はSATです。A5が成立する場合のSC5違反はUNSATです。 |
| CBがOPENのとき、候補を戻しても送信するか | UNSAT。適用済みのOPENは引き続き送信を遮断します。 |
| Panic Modeの一回の判断で追加送信の上限を超えるか | UNSAT。複数BFF・複数回の合計を守るには、別の共有予算が必要です。 |

候補数の下限を満たすことは、サービスAが処理できることの証明ではありません。ここで扱うのは2つの候補と一回の送信判断です。実障害からの復旧時間、障害率、複数回の追加試行はモデル外です。

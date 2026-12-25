---
title: "14-2 合成・分析・検証 — 代替値の鮮度と意味を制約する"
---

:::message
STPAでFallback Controller、Partial Response、CBを合成し、代替値の期限と理由を分析します。Z3Pyで障害の観測と代替値の元の取得時刻を検証します。分析・検証の手順は専門的な内容です。結論は[14-3 設計判断](./14-fallback-decisions)へ進んでください。
:::

## 1. 損失・ハザード・安全制約

| ID | 損失／ハザード | 安全制約 |
| --- | --- | --- |
| L14-1 | ユーザーが古い代替情報を最新情報と誤認する。 | SC14-1 代替値の取得時刻と上限を必ず表示する。 |
| L14-2 | 下流障害で必須情報まで誤って代替値になる。 | SC14-2 サービスAとサービスBの欠損はFallback成功にしない。 |
| H14-1 | 許容年齢を超えた値を返す。［L14-1］ |  |
| H14-2 | 障害理由を隠し、通常成功として計測する。［L14-1,L14-2］ |  |

制御対象は代替値の選択、観測は障害理由・保存時刻・現在時刻・必須性です。プロセスモデルはFallbackの年齢を `now - storedAt` として保持します。

## 2. 制御構造

制御対象はサービスCの任意情報の代替値、プロセスモデルは保存時刻・年齢・失敗理由・必須性、フィードバックはサービスCの完了結果とCB状態です。

## 3. 不適切な制御アクションを特定する

### CA14-1　サービスCの代替値を返す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 上限内のFallbackがあるのにサービスCの一時障害で機能を止める | H14-2／LS14-1 |
| 提供する | 最大年齢を超えた値を最新として返す | H14-1／LS14-1、LS14-5 |
| 早すぎる・遅すぎる・順序違い | サービスCの完了前、または復旧確認後もFallbackを選ぶ | H14-1／LS14-2 |
| 早く止めすぎる・長く適用しすぎる | Fallbackを通常Cacheへ書き戻す | H14-1／LS14-6 |

### CA14-2　代替理由と取得時刻を表示する

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 代替値を最新値と誤認する | H14-1／LS14-4 |
| 提供する | サービスAとサービスBの必須欠損をサービスCのFallbackと表示する | H14-2／LS14-7 |
| 早すぎる・遅すぎる・順序違い | CBの未送信を実エラーと確定する | H14-2／LS14-5 |
| 早く止めすぎる・長く適用しすぎる | 復旧後もfallback=trueを保持する | H14-1／LS14-6 |

## 3. Loss Scenario

LS14-1では保存時刻を更新する処理が、Fallback採用時にも `storedAt=now` と書き換え、無期限に古い値を許す。LS14-2ではCBのOPENを「サービスCが永久故障」と解釈し、復旧後も通常呼び出しを行わない。LS14-3ではサービスCの正常な過負荷拒否を障害と区別せずFallbackを採用し、必要な需要を隠す。LS14-4ではFallbackのHTTP 200だけを成功率に計上し、Autoscalerと運用者が障害を認識できない。

LS14-5ではCB OPENを恒久障害と解釈しFallbackを更新し続け、LS14-6ではFallbackを通常Cacheへ書き戻します。LS14-7ではサービスAとサービスBの必須欠損をFallbackで埋めます。各LSは対応するUCA→H14-1/H14-2→L14-1/L14-2で追跡します。

## 4. 部分応答にFallbackを合成する

第13章の応答に、サービスCの保存済み代替値を追加します。制御器はサービスCの結果と理由、保存値の存在、元データの取得時刻、現在時刻、許容年齢を観測します。サービスAとサービスBの必須結果や、返却予約が不足する応答をFallbackで成功に変えません。ここでは実行後の失敗をFallbackの採用理由とし、CBによる未送信や正常なAdmission拒否だけでは採用しません。

A14は、元データの取得時刻とサービスCの結果が正しく観測されることです。G14は観測した実行後失敗と許容年齢を確認し、代替値、理由、取得時刻と許容年齢を明示することです。SC14は実際にサービスCの実行後失敗があり、実際の元取得時刻から計算した年齢が上限以内の場合に限ってFallbackを返すことです。時刻の単位は同じとし、時計の巻き戻りは扱いません。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 14` で第1章から累積して実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
now = Int("c14_now")
origin = Int("c14_actual_origin_fetched_at")
observed_origin = Int("c14_observed_origin_fetched_at")
max_age = Int("c14_max_age")
available = Bool("c14_fallback_available")

naive_selected = And(previous["response_success"], available,
                     Not(previous["response_observed_c"]))
naive = session.extend(
    "chapter 14: reset fallback age and hide its cause",
    [now >= 0, origin >= 0, origin <= now,
     observed_origin >= 0, observed_origin <= now, max_age >= 0],
    {"fallback_available": available, "fallback_now": now,
     "fallback_actual_origin": origin, "fallback_observed_origin": now,
     "fallback_max_age": max_age, "fallback_selected": naive_selected,
     "fallback_labeled": False, "fallback_reported_origin": now,
     "fallback_reported_max_age": -1},
).add_contract(
    ControllerContract(
        "A14: fallback metadata and failure observation",
        lambda s: And(s["fallback_observed_origin"] == s["fallback_actual_origin"],
                      s["response_observed_c"] == s["response_actual_c"]),
        lambda s: Implies(
            s["fallback_selected"],
            And(s["response_success"], s["fallback_available"],
                s["response_c_failure_counted"],
                s["fallback_now"] - s["fallback_observed_origin"] <= s["fallback_max_age"],
                s["fallback_labeled"], s["response_reason"] == 3,
                s["fallback_reported_max_age"] == s["fallback_max_age"],
                s["fallback_reported_origin"] == s["fallback_observed_origin"])),
        lambda s: Implies(
            s["fallback_selected"],
            And(s["response_c_actual_failure"],
                s["fallback_now"] - s["fallback_actual_origin"] <= s["fallback_max_age"],
                s["fallback_labeled"], s["response_reason"] == 3,
                s["fallback_reported_max_age"] == s["fallback_max_age"],
                s["fallback_reported_origin"] == s["fallback_actual_origin"])),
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
     "A14: fallback metadata and failure observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat},
)
check_counterexample(
    "LS14-1: resetting the stored time admits expired data",
    naive.constraints,
    And(naive_selected, now - origin > max_age),
    sat,
    [now, origin, max_age, naive_selected],
)
check_counterexample(
    "LS14-3: admission refusal alone is treated as fallback failure",
    [*naive.constraints, previous["response_c_normal_refusal"]],
    naive_selected,
    sat,
)

selected = And(previous["response_success"], available,
               previous["response_c_failure_counted"],
               now - observed_origin <= max_age)
session = naive.extend(
    "chapter 14: failure-triggered and origin-aged fallback",
    [],
    {"fallback_observed_origin": observed_origin,
     "fallback_selected": selected, "fallback_labeled": selected,
     "fallback_reported_origin": If(selected, observed_origin, -1),
     "fallback_reported_max_age": If(selected, max_age, -1)},
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "fallback safety violation under accurate origin and failure observations",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "inaccurate origin permits an expired fallback",
    session.constraints,
    And(selected, now - origin > max_age),
    sat,
    [now, origin, observed_origin, max_age],
)
check_counterexample(
    "incorrect failure feedback triggers fallback for a healthy result",
    [*session.constraints, observed_origin == origin],
    And(selected, previous["response_actual_c"]),
    sat,
)
check_counterexample(
    "CB open or a normal refusal alone triggers fallback",
    [*session.constraints,
     Or(previous["response_c_cb_open"], previous["response_c_normal_refusal"])],
    selected,
    unsat,
)
check_counterexample(
    "accurate observed failure and fresh data can select fallback",
    [*session.constraints, contract.assumption(session.state)],
    selected,
    sat,
    [now, origin, observed_origin, max_age],
)
```

| 問い | 結果と条件 |
| --- | --- |
| 採用時に取得時刻を現在に更新するとどうなるか | SAT。実際の元取得時刻からの年齢が上限を超えても、代替値を選べます。 |
| 理由を区別せず欠損だけで選ぶとどうなるか | SAT。正常なAdmission拒否でもFallbackが選ばれます。 |
| 元取得時刻と障害の観測を使えば常に安全か | SC14違反はSAT。時刻や結果の観測が誤れば古い値や正常時のFallbackを選べます。A14の下ではSC14違反はUNSATです。 |
| CB OPENや正常なAdmission拒否だけでFallbackを選ぶか | UNSAT。いずれもサービスCの実行後失敗として数えません。 |
| 前提の下でFallbackを選べる場合はあるか | SAT。実行後失敗があり、保存値の元取得時刻が許容年齢以内の例です。 |
| サービスAとサービスBの必須性は維持されるか | 第13章のG13違反はUNSATです。実際の必須情報の存在には、第13章の観測条件A13が別途必要です。 |

Fallbackは第13章の `degraded` 応答に付ける代替値で、通常の完全応答として数えません。時刻の真正性、障害理由の分類、時計の同期、実データの取得や表示、Cacheへの保存は検証していません。例えば上限300秒は変数に代入できる一例です。

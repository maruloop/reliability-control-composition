---
title: "13-2 合成・分析・検証 — 部分応答の意味を制御する"
---

:::message
この節ではSTPAでPartial Response Controllerと、前章までのDeadline・CBを合成します。Z3Pyで必須情報の欠損と任意情報の省略を検証します。分析・検証の手順は専門的な内容です。設計判断から読む場合は[13-3 設計判断](./13-partial-response-decisions)へ進んでください。
:::

## 1. 損失、ハザード、安全制約

| ID | 内容 |
| --- | --- |
| L13-1 | ユーザーが必須のサービスAまたはサービスBの情報を欠いたまま、完全な応答だと判断する。 |
| L13-2 | 任意のサービスCの遅延で、サービスAとサービスBだけで提供できる機能まで止まる。 |
| H13-1 | 必須情報が欠けた応答を完全応答として返す。［L13-1］ |
| H13-2 | 任意情報の失敗を理由に必須情報の提供を遅らせる。［L13-2］ |
| SC13-1 | 必須情報の欠損は部分応答として返さず、明示的なエラーにする。 |
| SC13-2 | 任意情報の欠損は理由を表示しても、必須情報の期限を延長しない。 |

## 2. 制御構造

Partial Response Controllerは、サービスA、サービスBとサービスCの結果、各結果の必須性、残り時間を観測する。制御対象は応答の完全性と返却時点である。プロセスモデルは「必須結果がそろったか」「サービスCは未完了か」「欠損理由はtimeoutか拒否か」を保持する。CBのOPENは未送信を意味し、サービスCの障害そのものとは数えない。

制御対象は集約応答の完全性、プロセスモデルは必須結果・任意結果・欠損理由、フィードバックは各サービスの完了結果とDeadlineです。

## 3. 不適切な制御アクションを特定する

### CA13-1　必須性と結果に応じて応答を選ぶ

| ガイドワード | 危険になる文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | サービスAとサービスBが成功し、サービスCだけが期限不足なのに部分応答を返さず、機能を停止する | H13-2／LS13-2 |
| 提供する | サービスAまたはサービスBが欠けたまま完全応答を返す | H13-1／LS13-1 |
| 早すぎる・遅すぎる・順序違い | サービスCを待ち続け返却予約を超える、またはサービスCのtimeout確定前に欠損とする | H13-2／LS13-2 |
| 早く止めすぎる・長く適用しすぎる | 復旧後もdegradedを返し続ける | H13-1／LS13-6 |

### CA13-2　欠損理由と必須性を表示する

| ガイドワード | 危険になる文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 欠損サービスが表示されず完全応答と誤認する | H13-1／LS13-3 |
| 提供する | サービスCの欠損をサービスAの欠損として表示する | H13-1／LS13-4 |
| 早すぎる・遅すぎる・順序違い | CB OPENによる未送信を実障害と確定する | H13-2／LS13-5 |
| 早く止めすぎる・長く適用しすぎる | 復旧後も古い理由コードを返す | H13-1／LS13-6 |

## 4. Loss Scenario

LS13-1ではサービスCの200 ms遅延を、BFFが必須依存先の失敗と同じ分類にする。CBが開き、サービスCへの再試行が止まるが、Partial Response Controllerは欠損理由を持たないため完全応答を返してしまう。LS13-2では、サービスCの応答を待つ実装が返却予約20 msを消費し、サービスBの結果がそろっていても期限を超える。LS13-3では、サービスCの空データを「成功」と記録し、下流キャッシュが空の完全応答を保存する。LS13-4では、任意フィールドの欠損をクライアントが再試行し続け、Rate LimiterとCBに新たな負荷を加える。

## 5. 送信判断から部分応答までを合成する

LS13-5ではCB OPENによる未送信をサービスCの実障害と同じ理由にし、LS13-6では任意のサービスCの欠損を完全な結果としてCacheへ保存します。

第12章までの送信案がある場合に限り、サービスAの結果が到着し得るものとします。サービスBの結果は独立した入力です。サービスCには別のCBを置き、先行する観測件数と失敗件数から遮断を決めます。その遮断、返却予約と残り時間から送信・待機を決めます。第1章からのCBはサービスA向けであり、サービスCのCBとは別です。サービスCが間に合わなければ、Deadlineまで待ち続けずに欠損として扱います。

A13は各結果の観測が実際の到着状態と一致することです。G13は観測上、サービスAとサービスBがそろった場合だけ成功とし、サービスCが欠けた成功に理由を付けることです。SC13は実際の必須情報がない成功や、実際にはサービスCが欠けている完全応答を返さないことです。観測を誤れば、ControllerがG13に従ってもSC13を破り得ます。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 13` で先行章を含めて実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
a_succeeds, b_succeeds = Bool("c13_a_succeeds"), Bool("c13_b_succeeds")
c_succeeds = Bool("c13_c_succeeds")
c_cb_samples, c_cb_failures = Int("c13_c_cb_samples"), Int("c13_c_cb_failures")
c_cb_minimum, c_cb_threshold = Int("c13_c_cb_minimum"), Int("c13_c_cb_threshold")
c_cb_open = And(c_cb_samples >= c_cb_minimum, c_cb_failures >= c_cb_threshold)
c_refusal_signal = Bool("c13_c_normal_refusal")
c_latency = Int("c13_c_latency")
observed_a, observed_b, observed_c = Bool("c13_observed_a"), Bool("c13_observed_b"), Bool("c13_observed_c")
remaining = previous["deadline_actual_remaining"]
reserve = previous["deadline_reserve"]
available = If(remaining > reserve, remaining - reserve, 0)
c_attempted = And(Not(c_cb_open), available > 0)
c_wait = If(c_attempted, If(c_latency < available, c_latency, available), 0)
actual_a = And(previous["sent"] > 0, a_succeeds)
actual_b = b_succeeds
c_normal_refusal = And(c_attempted, c_latency <= available, c_refusal_signal)
actual_c = And(c_attempted, c_latency <= available, Not(c_normal_refusal), c_succeeds)
c_failure_counted = And(c_attempted, c_latency <= available,
                        Not(c_normal_refusal), Not(observed_c))
reason = If(observed_c, 0, If(c_cb_open, 1,
            If(Or(Not(c_attempted), c_latency > available), 2,
               If(c_normal_refusal, 4, 3))))

naive_success = Or(observed_a, observed_b)
naive = session.extend(
    "chapter 13: success from one required result",
    [c_latency >= 0, c_cb_samples >= 0, c_cb_failures >= 0,
     c_cb_failures <= c_cb_samples, c_cb_minimum > 0, c_cb_threshold > 0],
    {"response_actual_a": actual_a, "response_actual_b": actual_b,
     "response_actual_c": actual_c, "response_observed_a": observed_a,
     "response_observed_b": observed_b, "response_observed_c": observed_c,
     "response_c_cb_open": c_cb_open, "response_c_attempted": c_attempted,
     "response_c_failure_counted": c_failure_counted,
     "response_c_actual_failure": And(c_attempted, c_latency <= available,
                                       Not(c_normal_refusal), Not(c_succeeds)),
     "response_c_normal_refusal": c_normal_refusal, "response_c_wait": c_wait,
     "response_budget_fits": remaining >= reserve,
     "response_success": naive_success, "response_error": Not(naive_success),
     "response_complete": naive_success,
     "response_degraded": False, "response_reason": 0},
).add_contract(
    ControllerContract(
        "A13: response result observation",
        lambda s: And(s["response_observed_a"] == s["response_actual_a"],
                      s["response_observed_b"] == s["response_actual_b"],
                      s["response_observed_c"] == s["response_actual_c"]),
        lambda s: And(
            Implies(Or(Not(s["response_observed_a"]), Not(s["response_observed_b"])),
                    s["response_error"]),
            Not(And(s["response_success"], s["response_error"])),
            Implies(s["response_success"], s["response_budget_fits"]),
            Implies(s["response_success"],
                    And(s["response_observed_a"], s["response_observed_b"])),
            Implies(s["response_complete"],
                    And(s["response_success"], s["response_observed_c"])),
            Implies(And(s["response_success"], Not(s["response_observed_c"])),
                    And(s["response_degraded"], s["response_reason"] != 0))),
        lambda s: And(
            Implies(s["response_success"], s["response_budget_fits"]),
            Implies(Or(Not(s["response_actual_a"]), Not(s["response_actual_b"])),
                    s["response_error"]),
            Implies(s["response_success"],
                    And(s["response_actual_a"], s["response_actual_b"])),
            Implies(s["response_complete"], s["response_actual_c"]),
            Implies(And(s["response_success"], Not(s["response_actual_c"])),
                    And(s["response_degraded"], s["response_reason"] != 0))),
    )
)
naive.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat},
)
contract = naive.contracts[-1]
check_counterexample(
    "LS13-1: success with missing required data under accurate observation",
    [*naive.constraints, contract.assumption(naive.state)],
    And(naive_success, Or(Not(actual_a), Not(actual_b))),
    sat,
    [observed_a, observed_b, actual_a, actual_b, naive_success],
)

success = And(observed_a, observed_b, remaining >= reserve)
complete = And(success, observed_c)
degraded = And(success, Not(observed_c))
session = naive.extend(
    "chapter 13: required results and partial response",
    [],
    {"response_success": success, "response_error": Not(success),
     "response_complete": complete,
     "response_degraded": degraded, "response_reason": If(degraded, reason, 0)},
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "response safety violation with inaccurate observations",
    session.constraints,
    Not(contract.safety_constraint(session.state)),
    sat,
    [observed_a, observed_b, actual_a, actual_b, success],
)
check_counterexample(
    "response safety violation under accurate observations",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "optional C may be omitted with both required results present",
    [*session.constraints, contract.assumption(session.state), c_cb_open],
    And(success, degraded, actual_a, actual_b, Not(actual_c),
        session.state["response_reason"] == 1),
    sat,
    [actual_a, actual_b, actual_c, c_cb_open, success, degraded],
)
check_counterexample(
    "C circuit opens with zero observed failures",
    [*session.constraints, c_cb_failures == 0],
    c_cb_open,
    unsat,
)
check_counterexample(
    "open C circuit sends a request or counts an unsent failure",
    [*session.constraints, c_cb_open],
    Or(c_attempted, c_failure_counted),
    unsat,
)
check_counterexample(
    "normal C admission refusal is counted as an execution failure",
    [*session.constraints, c_normal_refusal],
    c_failure_counted,
    unsat,
)
check_counterexample(
    "successful response lacks its return reservation",
    [*session.constraints, remaining < reserve],
    success,
    unsat,
)
check_counterexample(
    "optional wait consumes the return reservation",
    [*session.constraints, remaining >= reserve],
    c_wait + reserve > remaining,
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 必須結果の片方だけで成功を返す制御は安全か | SAT。結果の観測が正確でも、もう片方が欠けた成功を返せます。 |
| 二つの必須結果を確認すれば常に安全か | 不正確な観測ではSC13違反がSATです。A13の下では違反はUNSATです。 |
| サービスCだけ欠けても成功できるか | SAT。サービスAとサービスBがそろい、サービスCがCBで遮断される例では、欠損理由付きの部分応答になります。 |
| サービスCのCB OPENを送信済みの失敗として数えるか | UNSAT。サービスCへの未送信と実行後の失敗を区別します。正常なAdmission拒否を実行後の失敗に数える場合もUNSATです。 |
| 任意のサービスCの待機が返却予約を消費するか | 成功応答に必要な返却予約が足りない場合の成功と、任意情報の待機による予約の消費はいずれもUNSATです。期限の計時や返却処理そのものは別の前提です。 |
| 先行契約はどうなるか | 送信判断を変更しないため、第12章までのGuaranteeと未解決の前提を再検査して引き継ぎます。 |

このモデルの理由コードは、遮断、時間不足、正常なAdmission拒否、実行後失敗を区別する抽象値です。拒否理由が正しく分類されることを前提とします。結果の真正性やBFFとサービス間の通信、Cacheへの保存、クライアントの表示・Retryは検証していません。サービスBの送信経路は独立した成功入力として簡略化しています。

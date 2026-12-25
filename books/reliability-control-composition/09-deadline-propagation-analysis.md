---
title: "9-2 合成・分析・検証 — 未送信を障害観測にしない"
---

:::message
STPAでDeadline Propagation、Deadline-aware Execution、CBのprobeを合成します。Z3Pyで残り時間不足なら送信しない、かつ未送信を依存先failureに数えない条件を確認します。検証の手順は専門的な内容です。設計判断は[9-3 設計判断](./09-deadline-propagation-decisions)へ進んでください。
:::

## Loss、Hazard、安全制約

L9-1は必須情報を期限内に返せないこと、L9-2は短い期限のTimeoutを依存先障害と誤認してCBを開くことです。H9-1は残り時間を超えるRPCを開始する状態、H9-2は未送信をfailureに数える状態、H9-3は十分な期限と実行条件があるのに必須RPCや復旧Probeの機会が失われる状態です。SC9-1は下流期限を上流期限と返却予約以内にする、SC9-2は未送信を未観測として記録する、SC9-3はprobe slotを十分な期限の試行に限定する、SC9-4は条件が揃う必須RPCと復旧Probeに実行機会を設ける、です。

## UCA（4つのガイドワード）

| 制御器 | 制御対象 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|---|
| BFF Deadline Controller | BFFから下流への期限伝播 | 受信期限・経過時間・返却予約 | 時計と下流推定時間 | 下流Deadline値 |
| Deadline-aware Executor | BFFからサービスAとサービスBとサービスCへのRPC送信 | 必須性・残時間・未送信理由 | 送信完了・未送信 | RPC開始または省略 |
| CB Probe Selector | サービスAへのProbe試行 | 試行期限とProbe状態 | 十分な期限の完了結果 | HALF_OPEN試行 |
| Service A Admission | サービスAでのリクエスト受付 | 残時間・処理予算 | 受付・Timeout理由 | 実行前拒否 |

| 制御アクション | 提供しない | 提供する | 早すぎる・遅すぎる・順序が違う | 早く止めすぎる・長く適用しすぎる |
|---|---|---|---|---|
| 下流へDeadlineを渡す | サービスAとサービスBが期限後まで処理しH9-1になります。 | 過去時刻や延長した期限を渡し、必須RPCを誤って拒否します。［H9-1］ | 経過時間を引く前に伝播します。［H9-1］ | 期限を延長し続け、失効後も処理します。［H9-1］ |
| RPCを開始する | 期限と予算が十分でも必須情報の取得を開始しません。［H9-3］ | 残時間不足のサービスCを送信し、返却予約を奪います。［H9-1］ | 予約を確保する前に開始します。［H9-1］ | Deadline失効後にRetryを続けます。［H9-1］ |
| CB probeへ試行を割り当てる | 十分な期限と空きProbe枠があっても復旧観測の機会を失います。［H9-3］ | 短期限要求をprobeへ入れ、健全なサービスAをOPENと判定します。［H9-2］ | Deadline確認より先にprobe枠を消費します。［H9-2］ | 失効したprobeを長く観測窓へ残します。［H9-2］ |

## Loss Scenario

LS9-1ではBFF内部遅延で残り50 msなのに、サービスCへ200 msのRPCを開始し、必須のサービスBの返却予約を奪う。LS9-2では残り時間不足でサービスCを未送信にしたのに、CBが未送信をfailureとしてprobe失敗に数える。LS9-3では短いDeadlineのユーザー要求をHALF_OPEN probeへ割り当て、健全なサービスAを復旧失敗と判定する。LS9-4ではDeadline Controllerが残り時間を実際より短く観測し、十分な期限と予算がある必須RPCを開始しない。［H9-3 → L9-1］

SC9-4の進行保証には、需要や実行時間などの追加条件が必要です。以下のモデルはその進行保証を検証しません。

## Deadlineを送信とCBの観測に合成する

第8章ではTimeout後の待機終了とサービスAの実処理終了を分けました。この章では、上流から受け取った期限とBFFでの経過時間から、下流へ送信できる残り時間を求めます。返却用の時間も残し、足りない場合は通常送信と同じ操作のRetryを始めません。

Assumption A9は、判断に使う残り時間が現在の値と一致し、推定した処理時間が実際に必要な時間以上であることです。G9は観測上の残り時間が推定処理時間と返却予約を満たす場合だけ送信すること、SC9は実際にも処理時間と返却予約が収まる場合だけ送信することです。時計と見積もりの正確さは別の条件です。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 9` で、第1〜8章のCB、送信量、RetryとCancellationを引き継いで実行します。時間は非負の整数で、単位は揃っているとします。

```python
from z3 import And, Bool, If, Implies, Int, Not, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
upstream_deadline = Int("c9_upstream_deadline")
observed_remaining = Int("c9_observed_remaining")
estimated_cost = Int("c9_estimated_cost")
actual_cost = Int("c9_actual_cost")
reserve = Int("c9_return_reserve")
elapsed = previous["timeout_elapsed"]
actual_remaining = If(upstream_deadline > elapsed, upstream_deadline - elapsed, 0)
old_fits = observed_remaining >= estimated_cost + reserve
old_sent = If(old_fits, previous["sent"], 0)

stale = session.extend(
    "chapter 9: deadline checked using an older remaining time",
    [upstream_deadline > 0, observed_remaining >= actual_remaining,
     observed_remaining <= upstream_deadline, estimated_cost > 0,
     actual_cost >= 0, reserve >= 0],
    {
        "deadline_observed_remaining": observed_remaining,
        "deadline_actual_remaining": actual_remaining,
        "deadline_estimated_cost": estimated_cost,
        "deadline_actual_cost": actual_cost,
        "deadline_reserve": reserve,
        "sent": old_sent, "limiter_admitted": old_sent,
        "limiter_total_arrivals": old_sent,
        "retry_permitted": If(old_fits, previous["retry_permitted"], 0),
        "cancellation_retry_started": And(old_fits, previous["cancellation_retry_started"]),
    },
).add_contract(
    ControllerContract(
        "A9: deadline observation and estimate",
        lambda s: And(s["deadline_observed_remaining"] == s["deadline_actual_remaining"],
                      s["deadline_estimated_cost"] >= s["deadline_actual_cost"]),
        lambda s: Implies(s["sent"] > 0,
                          s["deadline_observed_remaining"] >=
                          s["deadline_estimated_cost"] + s["deadline_reserve"]),
        lambda s: Implies(s["sent"] > 0,
                          s["deadline_actual_remaining"] >=
                          s["deadline_actual_cost"] + s["deadline_reserve"]),
    )
)
stale.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat},
)
check_counterexample(
    "LS9-1: stale remaining time permits late execution",
    [*stale.constraints, previous["sent"] > 0, actual_cost == estimated_cost],
    And(old_fits, actual_remaining < actual_cost + reserve, old_sent > 0),
    sat,
    [upstream_deadline, elapsed, observed_remaining, actual_remaining,
     estimated_cost, reserve],
)

naive_unsent_failure = If(Not(old_fits), 1, 0)
check_counterexample(
    "LS9-2: an unsent request is counted as a dependency failure",
    [*stale.constraints, Not(old_fits)],
    naive_unsent_failure > 0,
    sat,
    [observed_remaining, estimated_cost, reserve],
)
probe_requested = Bool("c9_probe_requested")
probe_failed = Bool("c9_probe_failed")
naive_probe_sent = probe_requested
naive_probe_timeout = And(naive_probe_sent, actual_remaining < estimated_cost + reserve)
naive_probe_failure_counted = naive_probe_timeout
check_counterexample(
    "LS9-3: a short deadline is assigned to a healthy probe",
    [*stale.constraints, previous["health_selected_serves"]],
    naive_probe_failure_counted,
    sat,
    [actual_remaining, estimated_cost, reserve],
)

current_fits = actual_remaining >= estimated_cost + reserve
sent = If(current_fits, previous["sent"], 0)
probe_sent = And(probe_requested, current_fits,
                 previous["cb_probe_pending"] < previous["cb_probe_limit"])
probe_failure_counted = And(probe_sent, probe_failed)
session = stale.extend(
    "chapter 9: current deadline and unsent classification",
    [],
    {
        "deadline_observed_remaining": actual_remaining,
        "deadline_probe_sent": probe_sent,
        "deadline_probe_failure_counted": probe_failure_counted,
        "cb_probe_pending": previous["cb_probe_pending"] + If(probe_sent, 1, 0),
        "sent": sent, "limiter_admitted": sent, "limiter_total_arrivals": sent,
        "retry_permitted": If(current_fits, previous["retry_permitted"], 0),
        "cancellation_retry_started": And(current_fits, previous["cancellation_retry_started"]),
    },
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat},
)
check_counterexample(
    "insufficient current deadline still permits a send",
    [*session.constraints, Not(current_fits)],
    sent > 0,
    unsat,
)
check_counterexample(
    "an unsent probe contributes a failure",
    [*session.constraints, Not(probe_sent)],
    probe_failure_counted,
    unsat,
)
contract = session.contracts[-1]
check_counterexample(
    "SC9 violation under accurate time and conservative cost estimate",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 古い残り時間で、現在の時間に収まらない送信を許すか | SAT。推定時間が実際の時間と一致していても、経過時間により成立します。 |
| 未送信を失敗に数えたり、短期限の要求をProbeに割り当てたりできるか | SAT。いずれも適切な分類・割当条件を加える前の反例です。 |
| 現在の残り時間が不足するときに送信するか | UNSAT。通常送信とRetryの両方に条件を適用します。 |
| 未送信のProbeを失敗に数えるか | UNSAT。Probeを送ったことが失敗計上の条件で、第1章からの共有Probe枠も送信前に確認します。 |
| 現在の時間を使えばSC9は常に成立するか | SATの反例が残ります。推定時間が実際より短ければ、送信後に期限を超え得ます。A9を満たすとSC9違反はUNSATです。 |

このモデルは一回の送信判断です。時計の同期、実行時間の予測精度、通信遅延とCancellationの到達は保証していません。未送信の分類をCBへ正確に伝えることも、実際の実装で確かめる条件です。

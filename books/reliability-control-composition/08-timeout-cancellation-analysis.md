---
title: "8-2 合成・分析・検証 — Cancellationの到達と重複Retry"
---

:::message
STPAでBFFのTimeout、Cancellation request、サービスAのapplicationとconfirmation、Retryを合成します。Z3Pyで待機終了と実処理終了が別状態なら、直後のRetryが重なる条件を確認します。分析・検証の手順は専門的な内容です。設計判断は[8-3 設計判断](./08-timeout-cancellation-decisions)へ進んでください。
:::

## Loss、Hazard、安全制約

L8-1はサービスAとサービスBの情報を期限内に得られないこと、L8-2は遅い処理がサービスAの容量を枯渇させることです。H8-1はBFFがTimeout後に処理終了と誤認する状態、H8-2はRetryと旧処理が重なる状態、H8-3は安全に再試行できる条件が揃っても試行の機会がない状態です。SC8-1は待機終了と実処理終了を別イベントにする、SC8-2はCancellation confirmation前のRetry数を制限する、SC8-3はAdmission拒否を実行失敗に分類しない、SC8-4は確認・期限・予算などの条件が揃えば安全な再試行の機会を設ける、です。

## 制御構造とUCA

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| BFF Timeout | 待機中・期限・返却状態 | 経過時間と応答 | BFFの待機終了 |
| Cancellation Controller | Request ID・送信済み・確認済み | Cancellation確認 | 同一要求の中止要求 |
| Service A worker | 実行中・終了済み | 完了通知・Admission | サーバー処理終了 |
| Retry Controller | 元要求・残Budget・確認状態 | Timeout、完了、503理由 | 追加送信 |

| 制御アクション | 提供しない | 提供する | 早すぎる・遅すぎる・順序が違う | 早く止めすぎる・長く適用しすぎる |
|---|---|---|---|---|
| BFFがTimeoutする | 共有枠を待機が占有し、サービスB必須の要求も遅れます。［H8-2］ | 必須情報を得る前に失敗として返し、L8-1になります。［H8-1］ | 返却期限後まで待つ、または予算前に閉じます。［H8-1］ | 短い一時遅延で全要求を打ち切り続けます。［H8-1］ |
| BFFがCancellationを送る | サービスAの実処理が残り、H8-2になります。［H8-2］ | 別Request IDへ送ると正常処理を停止します。［H8-1］ | workerへ届く前にRetryを開始します。［H8-2］ | confirmation後も取消状態を保持します。［H8-1］ |
| Retryを開始する | 確認済みで期限と予算にも余裕があるのに再試行せず、回復の機会を失います。［H8-3］ | confirmation前に開始すると旧処理と重なります。［H8-2］ | 元DeadlineまたはBackoff前に再送します。［H8-2］ | Budget消費後も再送を続けます。［H8-2］ |

## Loss Scenario

LS8-1ではBFFが100 msでTimeoutし、Cancellation requestがサービスAのworkerへ届かない。BFFはスロットを解放してRetryを送り、旧処理と新処理が同じKeyを更新する。LS8-2ではrequestは届くがapplicationがキャンセルフラグを確認せず、confirmationが返らない。LS8-3ではTimeoutを5xxとしてCBへ渡し、健全なサービスAを遮断する。LS8-4ではRetryが先行処理のconfirmationを待たず、サービスAのin-flight上限を超える。LS8-5では同じ試行のconfirmationが届いた後もRetry ControllerのProcess Modelが未確認のまま更新されず、期限と予算に余裕があっても再試行の機会を失う。［H8-3 → L8-1］

SC8-4の進行保証には空き枠や処理時間の条件が必要で、以下のモデルでは検証しません。

## Cancellationの確認をRetryと合成する

BFFのTimeoutは経過時間から決まり、Cancellation requestを送る契機になります。サービスAで処理が終了するかは、Cancellationの配送とworkerが中止を確認するかに左右されます。BFFが受け取ったconfirmationが同じ試行を指し、サービスAの実処理が終了したことを示す、という前提をA8とします。

Guarantee G8は、Timeout後の同じ要求のRetryを、同じ試行のconfirmationを受けるまで許可しないことです。Safety Constraint SC8は、同じ操作の元の処理とRetryを重ねないことです。confirmationが同じ試行を指していても内容が誤っていれば、G8だけからSC8は導けません。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 8` で、第1章からの送信案を引き継いで実行します。初回試行をRetryより先に送る一回の送信判断を表します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
elapsed, timeout = Int("c8_elapsed"), Int("c8_timeout")
completed = Bool("c8_completed")
cancel_delivered = Bool("c8_cancel_delivered")
worker_checks = Bool("c8_worker_checks")
confirmation_delivered = Bool("c8_confirmation_delivered")
false_confirmation = Bool("c8_false_confirmation")
wrong_confirmation = Bool("c8_wrong_confirmation")
timed_out = elapsed >= timeout
cancel_received = And(timed_out, cancel_delivered)
running = And(Not(completed), Not(And(cancel_received, worker_checks)))
confirmed = Or(And(Not(running), confirmation_delivered),
               false_confirmation, wrong_confirmation)
same_attempt = Not(wrong_confirmation)
base_offered = previous["offered"] - previous["retry_permitted"]
retry_sent_before_guard = previous["sent"] > base_offered
model = session.extend(
    "chapter 8: timeout and cancellation feedback",
    [elapsed >= 0, timeout > 0],
    {"timeout_elapsed": elapsed, "timeout_limit": timeout,
     "timeout_expired": timed_out, "cancellation_running": running,
     "cancellation_confirmed": confirmed, "cancellation_same_attempt": same_attempt},
)
check_counterexample(
    "LS8-1: timeout and lost cancellation overlap a retry",
    [*model.constraints, timed_out, ~cancel_delivered, ~completed],
    And(running, retry_sent_before_guard),
    sat,
    [elapsed, timeout, cancel_delivered, completed, previous["retry_permitted"]],
)
check_counterexample(
    "LS8-2: worker does not apply delivered cancellation",
    [*model.constraints, timed_out, cancel_delivered, ~worker_checks, ~completed],
    And(running, retry_sent_before_guard),
    sat,
    [cancel_delivered, worker_checks, previous["retry_permitted"]],
)
service_inflight = Int("c8_service_inflight")
service_limit = Int("c8_service_limit")
check_counterexample(
    "LS8-4: retry exceeds an unrechecked in-flight limit",
    [*model.constraints, running, service_limit > 0,
     service_inflight == service_limit],
    And(retry_sent_before_guard, service_inflight + 1 > service_limit),
    sat,
    [service_inflight, service_limit, previous["retry_permitted"]],
)

timeout_samples = previous["actual_samples"] + 1
timeout_failures = previous["actual_failures"] + 1
timeout_trip = And(timeout_samples >= previous["min_samples"],
                   timeout_failures >= previous["failure_threshold"])
check_counterexample(
    "LS8-3: counting a local timeout as failure opens the CB",
    [*model.constraints, timed_out, running, previous["actual_failures"] == 0,
     ~previous["cb_open"]],
    timeout_trip,
    sat,
    [elapsed, timeout, previous["actual_samples"], previous["failure_threshold"]],
)

retry_allowed = And(timed_out, confirmed, same_attempt)
permitted = If(retry_allowed, previous["retry_permitted"], 0)
sent_without_retry = If(previous["sent"] < base_offered,
                        previous["sent"], base_offered)
sent = If(retry_allowed, previous["sent"], sent_without_retry)
retry_started = sent > base_offered
session = model.extend(
    "chapter 8: wait for same-attempt confirmation",
    [],
    {"offered": base_offered + permitted, "sent": sent,
     "limiter_admitted": sent, "limiter_total_arrivals": sent,
     "retry_permitted": permitted, "retry_base_offered": base_offered,
     "cancellation_retry_started": retry_started},
).add_contract(
    ControllerContract(
        "A8: cancellation confirmation",
        lambda s: Implies(s["cancellation_confirmed"],
                          And(s["cancellation_same_attempt"],
                              Not(s["cancellation_running"]))),
        lambda s: Implies(s["cancellation_retry_started"],
                          And(s["timeout_expired"], s["cancellation_confirmed"],
                              s["cancellation_same_attempt"])),
        lambda s: Not(And(s["cancellation_retry_started"], s["cancellation_running"])),
    )
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat},
)
check_counterexample(
    "retry starts without same-attempt confirmation",
    session.constraints,
    And(retry_started, Or(~confirmed, ~same_attempt)),
    unsat,
)
contract = session.contracts[-1]
check_counterexample(
    "overlap with a truthful same-attempt confirmation",
    [*session.constraints, contract.assumption(session.state)],
    And(running, retry_started),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| Timeout後にCancellationが届かずRetryすると重なるか | SAT。元のサービスAの処理が継続し、送信案に追加試行が含まれる場合です。 |
| Cancellationが届いてもworkerが確認しなければ重なるか | SAT。受信と処理終了を別の状態として表しています。 |
| 旧処理がin-flight上限を占有中にRetryを始めるとどうなるか | SAT。受付側が実in-flightを再確認せず追加処理を始めれば、上限を超える割当てがあります。 |
| 実行中のTimeoutを失敗に数えるとCBがOPENになり得るか | SAT。現在の観測に実行失敗がなくても、追加した失敗が判定閾値に達する割当てです。 |
| 同一試行のconfirmationを待つ制御はG8を守るか | G8違反はUNSAT。confirmationの内容自体が偽なら、元の処理との重複はSATです。 |
| A8を満たすconfirmationの下で重複するか | UNSAT。対象の照合と終了の意味が正しい場合です。 |
| 先行章への影響 | A0・A1・A3・A6・A7のGuaranteeは維持されます。Replicaの余力、健全性、登録状態などの未解決の前提は残ります。 |

このモデルは一つの元試行と一回のRetry判断を表します。Cancellationの配送保証、サービスAのworkerが中止に応じるまでの時間、confirmationの真正性や分散ロックは検証していません。confirmationが届かないとRetryは進まないため、回復を保証するには別の進行条件が必要です。

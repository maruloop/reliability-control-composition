---
title: "6-2 合成・分析・検証 — 失敗を再試行するときの上限を決める"
---

:::message
STPAを使い、RetryがBFFの送信、サービスAの受付、CBの遮断にどう影響するかを分析します。Z3Pyで行う前提条件と安全制約の検証は専門的な内容です。

設計上の結論から読む場合は、第3節に進めます。[6-3 設計判断へ進む](./06-retry-decisions)
:::

## 1. 分析の目的と安全制約

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L6-1　再試行が処理能力を使い、ユーザーが結果を期限内に得られない。 | H6-1　元の要求と追加試行の合計が、BFFまたはサービスAの受付余力を超えている。 | SC6-1　入口で追加試行の予算と、送信する時刻を制御する。 |
| L6-2　一回の操作で、ユーザーが意図した以上の更新が確定する。 | H6-2　最初の処理が成功している状態で、同じ非冪等な更新を再実行する。 | SC6-2　冪等な操作か、サービスAが同じ操作として重複排除できる試行だけを再送する。 |
| L6-3　回復可能な失敗でも、ユーザーが結果を得られない。 | H6-3　再試行が安全に可能で期限と予算にも余裕があるのに、試行の機会が与えられない。 | SC6-3　安全な再試行の条件が揃う場合は、残りの期限内に試行する機会を設ける。 |

## 2. 制御構造

Retryの制御器は、完了結果、残り時間、元の要求と追加試行の数を観測し、次の試行を送るか決めます。クライアントとBFFが異なる層でこの判断をすると、片方が知っている予算だけではサービスAへの合計を決められません。BFFのCBがOPENの間に届いた再試行はBFFで拒否されます。その拒否も、上流から見れば次の再試行を決める材料になります。

## 3. 不適切な再試行

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Client Retry | 元要求ID・残試行数・Deadline | BFF応答とRetry-After | BFFへの送信 |
| BFF Retry | 下流試行数・共有Budget・冪等性 | サービスAの完了結果 | サービスAへの追加送信 |
| Service A Admission | 受付予算・in-flight | 受付結果・処理完了 | 実行前の受付拒否 |
| BFF CB | OPEN/CLOSEDと分類結果 | 5xx、Timeout、理由付き503 | 通常送信の遮断 |

| ガイドワード | 次の試行を許可するアクション |
| --- | --- |
| 提供しない | 一時的な失敗から回復し、期限と予算に余裕がある要求へ再試行を許可しない。［H6-3］ |
| 提供する | 同じ更新が確定済みの可能性があるのに、重複排除できない再試行を許可する。［H6-2］ |
| 早すぎる・遅すぎる・順序が違う | 複数の要求に同じ再送時刻を割り当て、同時に受付へ流入させる。［H6-1］ |
| 早く止めすぎる・長く適用しすぎる | 安全な再試行を早く打ち切って回復の機会を失うか、残予算や元の期限を超えて再送を続ける。［H6-3、H6-1］ |

## 4. Loss Scenario

1. LS6-1　クライアントは最初の試行とRetry一回でBFFを最大2回呼びます。BFFが毎回最大3試行できると、サービスAへは最大6試行になります。［H6-1 → L6-1］
2. LS6-2　同時に失敗した2件が同じ100 msのBackoffを使うと、2件とも同じ時刻に再送されます。受付余力を超えた再送が同じ時点に重なると、再び拒否が返ります。［H6-1 → L6-1］
3. LS6-3　更新が確定した後に応答が失われます。サービスAが同じ操作を識別できずに再送を受け付けると、ユーザーの操作が二重に確定します。［H6-2 → L6-2］
4. LS6-4　Retry Controllerが古い予算を参照し、補充後も残予算がないと判断します。実際には期限と予算に余裕があり、安全に再試行できる条件も揃っているのに、試行の機会が失われます。［H6-3 → L6-3］

SC6-3の進行保証には、空き枠の確保や処理時間などの追加条件が必要です。以下のモデルはその進行保証を検証しません。

## 5. Retryが受付側の前提を破るか

第2章のRate Limiterには、受付に到達する負荷が入口の処理能力以内であるというAssumption A2があります。サービスAの受付後の処理を制限できても、受付前に必要な接続や拒否処理の費用はなくなりません。Retryが到達数を増やすと、この前提が破られる可能性があります。

第1〜5章の `session` にRetry Controllerを接続し、Retryを送るときは同じCB、候補、Replica予算、共有Quota、BFF共有枠を通します。合成前の送信数が入口の処理能力以内という条件で、Retryを追加した後の前提違反と実際の過負荷をそれぞれ調べます。

新たな契約A6は「再送対象が冪等であるか、同じ操作を識別し、サービスAが重複を排除できること」です。G6は追加試行をRetry Budget以内に抑えること、SC6は再実行条件を満たさない操作を再送しないことです。予算にはサービスAの受付入口の残余枠も反映します。採用するRetryの対象は各試行の理由が実行後の障害である場合に限り、理由の分類が正しいことを前提にします。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 6` で、第1章から順に実行します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import (
    ControllerContract, check_counterexample, check_guarantee,
    check_invariant_base, check_invariant_step,
)

previous = session.state
client_attempts, bff_attempts = Int("c6_client_attempts"), Int("c6_bff_attempts")
client_limit, bff_limit = Int("c6_client_limit"), Int("c6_bff_limit")
global_limit = Int("c6_global_limit")
check_counterexample(
    "LS6-1: independent local limits exceed the global limit",
    [client_attempts > 0, bff_attempts > 0, client_limit > 0,
     bff_limit > 0, global_limit > 0,
     client_attempts <= client_limit, bff_attempts <= bff_limit],
    client_attempts * bff_attempts > global_limit,
    sat,
    [client_attempts, bff_attempts, client_limit, bff_limit, global_limit],
)

failed_at, backoff = Int("c6_failed_at"), Int("c6_backoff")
offset1, offset2 = Int("c6_offset1"), Int("c6_offset2")
time1, time2 = failed_at + backoff + offset1, failed_at + backoff + offset2
clock_conditions = [failed_at >= 0, backoff >= 0, offset1 >= 0, offset2 >= 0]
check_counterexample(
    "LS6-2: identical backoff and offset synchronize retries",
    [*clock_conditions, offset1 == offset2],
    time1 == time2,
    sat,
    [failed_at, backoff, offset1, offset2],
)
check_guarantee(
    "different offsets separate these two retry times",
    clock_conditions,
    offset1 != offset2,
    time1 != time2,
)

requested = Int("c6_retry_requested")
retry_budget = Int("c6_retry_budget")
retryable = Or(previous["actual_failures"] > 0,
               previous["limiter_refusals"] > 0, previous["cb_open"])
idempotent = Bool("c6_idempotent")
same_key = Bool("c6_same_key")
deduplicates = Bool("c6_deduplicates")
first_completed = Bool("c6_first_completed")
retry_reason_failure = Bool("c6_retry_reason_is_execution_failure")
safe_replay = Or(idempotent, And(same_key, deduplicates))
unsafe_retry = If(retryable, requested, 0)


def dispatch(offered):
    amount = If(offered < previous["replica_observed"], offered, previous["replica_observed"])
    amount = If(amount < previous["quota_actual"], amount, previous["quota_actual"])
    pool_free = previous["pool_capacity"] - previous["pool_occupied"]
    amount = If(amount < pool_free, amount, pool_free)
    amount = If(And(previous["panic"], previous["panic_budget"] < amount),
                previous["panic_budget"], amount)
    return If(previous["cb_applied_open"], 0, amount)


unsafe_offered = previous["offered"] + unsafe_retry
unsafe_sent = dispatch(unsafe_offered)
frontdoor = previous["limiter_frontdoor_capacity"]
unsafe = session.extend(
    "chapter 6: independent retries",
    [requested >= 0, retry_budget >= 0, frontdoor >= previous["sent"],
     requested <= previous["actual_samples"] + previous["limiter_refusals"]],
    {"offered": unsafe_offered, "sent": unsafe_sent,
     "limiter_admitted": unsafe_sent, "limiter_total_arrivals": unsafe_sent},
)
unsafe.check_contracts(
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
check_counterexample(
    "H6-1: retries exceed previously sufficient admission frontdoor capacity",
    [*unsafe.constraints, previous["limiter_budget"] <= previous["limiter_capacity"]],
    And(unsafe_retry > 0, unsafe_sent > frontdoor),
    sat,
    [previous["sent"], requested, unsafe_sent, frontdoor],
)
check_counterexample(
    "H6-2: completed non-idempotent operation can be replayed",
    [*unsafe.constraints, retryable, requested > 0, first_completed, ~safe_replay],
    unsafe_sent > previous["sent"],
    sat,
    [requested, unsafe_sent, previous["sent"], idempotent, same_key, deduplicates],
)

headroom = frontdoor - previous["sent"]
within_budget = If(requested < retry_budget, requested, retry_budget)
within_headroom = If(within_budget < headroom, within_budget, headroom)
permitted_retry = If(And(retry_reason_failure, previous["actual_failures"] > 0,
                         safe_replay), within_headroom, 0)
guarded_offered = previous["offered"] + permitted_retry
guarded_sent = dispatch(guarded_offered)
session = unsafe.extend(
    "chapter 6: shared retry budget and replay guard",
    [],
    {
        "offered": guarded_offered, "sent": guarded_sent,
        "limiter_admitted": guarded_sent, "limiter_total_arrivals": guarded_sent,
        "retry_requested": requested, "retry_budget": retry_budget,
        "retry_permitted": permitted_retry, "retry_safe_replay": safe_replay,
        "retry_reason_failure": retry_reason_failure,
    },
).add_contract(
    ControllerContract(
        "A6: retry replay safety",
        lambda s: s["retry_safe_replay"],
        lambda s: s["retry_permitted"] + s.get("hedge_permitted", 0) <= s["retry_budget"],
        lambda s: Implies(s["retry_permitted"] + s.get("hedge_permitted", 0) > 0,
                          s["retry_safe_replay"]),
    )
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat},
)
check_counterexample(
    "Retry Budget with reserved headroom overloads the admission frontdoor",
    session.constraints,
    guarded_sent > frontdoor,
    unsat,
)
check_counterexample(
    "retry without idempotency or deduplication is permitted",
    session.constraints,
    And(~safe_replay, permitted_retry > 0),
    unsat,
)

burst, rate, span = Int("c6_burst"), Int("c6_refill_rate"), Int("c6_span")
start_tokens, spent = Int("c6_start_tokens"), Int("c6_tokens_spent")
check_guarantee(
    "token accounting bounds retries over the interval",
    [burst >= 0, rate >= 0, span >= 0, start_tokens >= 0, spent >= 0],
    And(start_tokens <= burst, spent <= start_tokens + rate * span),
    spent <= burst + rate * span,
)

tokens = Int("c6_bucket_tokens")
cumulative_spent = Int("c6_bucket_cumulative_spent")
cumulative_refill = Int("c6_bucket_cumulative_refill")
refill_step, spend_step = Int("c6_bucket_refill_step"), Int("c6_bucket_spend_step")
available_tokens = If(tokens + refill_step < burst, tokens + refill_step, burst)
next_tokens = available_tokens - spend_step
next_spent = cumulative_spent + spend_step
next_refill = cumulative_refill + refill_step
bucket_invariant = And(tokens >= 0, tokens <= burst, cumulative_spent >= 0,
                       cumulative_refill >= 0, start_tokens >= 0, start_tokens <= burst,
                       cumulative_spent + tokens <= start_tokens + cumulative_refill)
next_bucket_invariant = And(next_tokens >= 0, next_tokens <= burst, next_spent >= 0,
                            next_refill >= 0, start_tokens >= 0, start_tokens <= burst,
                            next_spent + next_tokens <= start_tokens + next_refill)
check_invariant_base(
    "token bucket accounting invariant base",
    [burst >= 0, start_tokens >= 0, start_tokens <= burst,
     tokens == start_tokens, cumulative_spent == 0, cumulative_refill == 0],
    bucket_invariant,
)
check_invariant_step(
    "token bucket accounting invariant refill and spend step",
    [burst >= 0, refill_step >= 0, spend_step >= 0, spend_step <= available_tokens],
    bucket_invariant,
    next_bucket_invariant,
)
check_guarantee(
    "token bucket invariant and refill bound limit interval retries",
    [burst >= 0, rate >= 0, span >= 0, tokens >= 0,
     cumulative_spent >= 0, cumulative_refill >= 0, start_tokens >= 0],
    And(start_tokens <= burst, cumulative_spent + tokens <= start_tokens + cumulative_refill,
        cumulative_refill <= rate * span),
    cumulative_spent <= burst + rate * span,
)
```

| 問い | 結果と条件 |
| --- | --- |
| 各層の試行上限を守っても全体の上限を超えるか | SAT。1回のクライアント試行ごとにBFFが複数回試行できるモデルです。 |
| Retryによって第2章の受付入口の前提と安全制約を破れるか | SAT。追加前の送信は入口容量以内で、Replicaの予算も実余力以内という条件を加えています。 |
| 確定済みの非冪等操作を重複排除なしで再送できるか | SAT。追加試行が実際の送信数を増やす場合です。 |
| 予算と入口の残余枠を共有すれば入口を超えるか | UNSAT。追加前の送信を含めた同一の送信経路で上限を適用する場合です。 |
| 冪等性も重複排除もない操作に再送を許可するか | UNSAT。実際の重複排除が契約どおり動作することはモデル外の前提です。 |
| Token Bucketの期間中のRetry数 | Tokenの補充と消費の基底・帰納ステップはUNSATです。期間中の補充が `rate * span` 以下なら、消費が `burst + rate * span` を超える場合もUNSATです。 |

異なるJitter値は、この2件の再送時刻を分離します。多数のユーザーの再送数に決定的な上限を与えるものではありません。Tokenの計上を複数のBFFが共有する場合は、Tokenの取得と補充の原子性、上流でBudgetを回避するRetryがないことが必要です。Token Bucketの抽象遷移は検査していますが、複数のBFFでTokenを原子的に共有する実装や、すべてのRetryがこのBucketを通ることは検証していません。

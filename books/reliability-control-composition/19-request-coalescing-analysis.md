---
title: "19-2 合成・分析・検証 — 共有待機と失敗の波及"
---

:::message
STPAでRequest Coalescing、Cache、Deadline、CBを合成します。Z3PyでKeyと認可の一致、共有処理のCancellation、待機者ごとのDeadlineを検証します。分析・検証の手順は専門的な内容です。結論は[19-3 設計判断](./19-request-coalescing-decisions)へ進んでください。
:::

## 損失・ハザード・安全制約

L19-1は同じKeyの重複取得でサービスCを過負荷にすること、L19-2は一つの失敗が全待機要求を不必要に失敗させることです。H19-1はKeyごとのin-flight上限超過、H19-2は共有結果の期限・認可の誤りです。SC19-1は同一Keyのin-flightを一つにする、SC19-2は待機要求自身のDeadlineを守る、SC19-3は結果の認可境界を確認する、です。

## 2. 制御構造

制御対象はKeyごとのin-flight取得と待機者、プロセスモデルはKey・認可スコープ・origin Deadline・個別Deadline・結果型、フィードバックはCacheとorigin結果です。

## 3. 不適切な制御アクションを特定する

### CA19-1　同一Key・scopeの要求をin-flightへ参加させる

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 同一KeyのmissをそれぞれサービスCへ送り重複取得する | H19-1／LS19-5 |
| 提供する | 認可scopeの異なる要求を同じin-flightへ混ぜる | H19-2／LS19-4 |
| 早すぎる・遅すぎる・順序違い | 誤ったKeyへ参加させる | H19-2／LS19-4 |
| 早く止めすぎる・長く適用しすぎる | 完了済みin-flightを待ち続ける | H19-2／LS19-3 |

### CA19-2　origin結果を待機者へ配布する

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 待機要求がDeadline前に結果を受け取れない | H19-2／LS19-6 |
| 提供する | 5xxやFallbackを通常成功として返す | H19-2／LS19-7 |
| 早すぎる・遅すぎる・順序違い | 個別Deadlineを無視して配布する | H19-2／LS19-6 |
| 早く止めすぎる・長く適用しすぎる | 古い結果を次のin-flightへ再配布する | H19-2／LS19-7 |

## 4. Loss Scenarioを特定する

LS19-1ではBFFのReplicaごとにcoalescerがあり、10 Replicaが同じKeyを一つずつ取得する。LS19-2では最初の要求の短いDeadlineを全待機要求に適用し、十分な期限を持つ要求も失敗する。LS19-3では失敗結果を通常Cacheへ保存し、CBの観測とユーザー応答を混同する。LS19-4ではKeyにユーザーを含めず、同じデータに見えるが認可が異なる要求へ結果を配布する。

LS19-5はReplicaごとのorigin取得、LS19-6は先頭要求の短期限共有、LS19-7は5xxの通常Cache保存です。H19-1/H19-2からL19-1/L19-2へ追跡します。

## 5. Cache missと共有待機を合成する

第18章までの正のCacheとNegative Cacheを通過し、サービスCへの取得が必要な場合にCoalescing Controllerを適用します。先行するサービスCへの送信が実行中で、ユーザー・機能、認可スコープ、世代が一致する場合にだけ、後続の待機者をその処理へ参加させます。hitの要求には新しい取得を始めません。

A19は進行中の取得、Keyの一致、待機者の状態が正しく観測され、同一Keyへの参加と新規登録が原子的であることです。G19は観測上同じKeyとスコープの待機者だけを参加させ、待機者が残る間は共有処理を取り消さず、各待機者のDeadline内にだけ結果を渡すことです。SC19は実際にも認可境界が一致し、同じ共有範囲内で取得が重複せず、実際に待つ人がいる処理を取り消さないことです。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 19` で第1章から累積して実行します。二つの待機者と一つの共有Keyについて、一回の参加・Cancellation判断と、その後の完了時刻を表します。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
now, deadline1, deadline2, completed_at = Int("c19_now"), Int("c19_deadline1"), Int("c19_deadline2"), Int("c19_completed_at")
first_present, second_present = Bool("c19_first_present"), Bool("c19_second_present")
first_cancelled, second_cancelled = Bool("c19_first_cancelled"), Bool("c19_second_cancelled")
origin_inflight = Bool("c19_origin_inflight")
origin_finished, origin_success = Bool("c19_origin_finished"), Bool("c19_origin_success")
observed_active = Bool("c19_observed_active")
observed_first, observed_second = Bool("c19_observed_first"), Bool("c19_observed_second")
actual_key, actual_scope, actual_version = Bool("c19_actual_key_same"), Bool("c19_actual_scope_same"), Bool("c19_actual_version_same")
observed_key, observed_scope, observed_version = Bool("c19_observed_key_same"), Bool("c19_observed_scope_same"), Bool("c19_observed_version_same")
actual_active = And(previous["response_c_attempted"], origin_inflight)
actual_first = And(first_present, Not(first_cancelled), now < deadline1)
actual_second = And(second_present, Not(second_cancelled), now < deadline2)
actual_same = And(actual_key, actual_scope, actual_version)
observed_same = And(observed_key, observed_scope, observed_version)
needs_origin = And(Not(previous["cache_hit"]), Not(previous["layer_hit"]),
                   Not(previous["negative_hit"]))


def connect(join, start, cancel_origin, failure_cached):
    delivered1 = And(observed_active, observed_first, origin_finished, origin_success,
                     Not(cancel_origin), completed_at <= deadline1)
    delivered2 = And(join, origin_finished, origin_success,
                     Not(cancel_origin), completed_at <= deadline2)
    return {"coalesce_actual_active": actual_active, "coalesce_observed_active": observed_active,
            "coalesce_actual_first": actual_first, "coalesce_actual_second": actual_second,
            "coalesce_observed_first": observed_first, "coalesce_observed_second": observed_second,
            "coalesce_actual_key": actual_key, "coalesce_actual_scope": actual_scope,
            "coalesce_actual_version": actual_version,
            "coalesce_observed_key": observed_key, "coalesce_observed_scope": observed_scope,
            "coalesce_observed_version": observed_version,
            "coalesce_needs_origin": needs_origin, "coalesce_join": join,
            "coalesce_second_start": start, "coalesce_cancel_origin": cancel_origin,
            "coalesce_failure_cached": failure_cached,
            "coalesce_deadline1": deadline1, "coalesce_deadline2": deadline2,
            "coalesce_completed_at": completed_at,
            "coalesce_delivered1": delivered1, "coalesce_delivered2": delivered2}


naive_join = And(needs_origin, observed_active, observed_second, observed_key)
naive_start = And(needs_origin, observed_second, Not(naive_join))
naive_cancel = And(observed_active, Not(observed_first))
naive_cached = And(observed_active, origin_finished, Not(origin_success))
naive = session.extend(
    "chapter 19: key-only sharing and first-waiter cancellation",
    [now >= 0, deadline1 >= 0, deadline2 >= 0, completed_at >= now],
    connect(naive_join, naive_start, naive_cancel, naive_cached),
).add_contract(
    ControllerContract(
        "A19: coalescing registry and waiter observation",
        lambda s: And(s["coalesce_observed_active"] == s["coalesce_actual_active"],
                      s["coalesce_observed_first"] == s["coalesce_actual_first"],
                      s["coalesce_observed_second"] == s["coalesce_actual_second"],
                      s["coalesce_observed_key"] == s["coalesce_actual_key"],
                      s["coalesce_observed_scope"] == s["coalesce_actual_scope"],
                      s["coalesce_observed_version"] == s["coalesce_actual_version"]),
        lambda s: And(
            Implies(s["coalesce_join"],
                    And(s["coalesce_needs_origin"], s["coalesce_observed_active"],
                        s["coalesce_observed_second"], s["coalesce_observed_key"],
                        s["coalesce_observed_scope"], s["coalesce_observed_version"])),
            Implies(And(s["coalesce_needs_origin"], s["coalesce_observed_active"],
                        s["coalesce_observed_second"], s["coalesce_observed_key"],
                        s["coalesce_observed_scope"], s["coalesce_observed_version"]),
                    Not(s["coalesce_second_start"])),
            Implies(s["coalesce_cancel_origin"],
                    And(Not(s["coalesce_observed_first"]), Not(s["coalesce_observed_second"]))),
            Implies(s["coalesce_delivered1"], s["coalesce_completed_at"] <= s["coalesce_deadline1"]),
            Implies(s["coalesce_delivered2"], s["coalesce_completed_at"] <= s["coalesce_deadline2"]),
            Not(s["coalesce_failure_cached"])),
        lambda s: And(
            Implies(s["coalesce_join"],
                    And(s["coalesce_actual_active"], s["coalesce_actual_second"],
                        s["coalesce_actual_key"], s["coalesce_actual_scope"], s["coalesce_actual_version"])),
            Not(And(s["coalesce_actual_active"], s["coalesce_actual_second"],
                    s["coalesce_actual_key"], s["coalesce_actual_scope"],
                    s["coalesce_actual_version"], s["coalesce_second_start"])),
            Implies(s["coalesce_cancel_origin"],
                    And(Not(s["coalesce_actual_first"]), Not(s["coalesce_actual_second"]))),
            Implies(s["coalesce_delivered1"],
                    And(s["coalesce_actual_first"], s["coalesce_completed_at"] <= s["coalesce_deadline1"])),
            Implies(s["coalesce_delivered2"],
                    And(s["coalesce_actual_second"], s["coalesce_actual_key"],
                        s["coalesce_actual_scope"], s["coalesce_actual_version"],
                        s["coalesce_completed_at"] <= s["coalesce_deadline2"])),
            Not(s["coalesce_failure_cached"])),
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
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat,
     "A18: negative result and invalidation observation": unsat,
     "A19: coalescing registry and waiter observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat},
)
contract = naive.contracts[-1]
check_counterexample(
    "LS19-4: key-only joining crosses authorization scope",
    [*naive.constraints, contract.assumption(naive.state)],
    And(naive_join, Not(actual_scope)),
    sat,
)
check_counterexample(
    "first waiter cancels while another still needs the origin",
    [*naive.constraints, contract.assumption(naive.state), actual_second],
    naive_cancel,
    sat,
)
local1, local2 = Int("c19_replica1_starts"), Int("c19_replica2_starts")
check_counterexample(
    "LS19-1: independent replicas each start one origin request",
    [local1 >= 0, local1 <= 1, local2 >= 0, local2 <= 1],
    local1 + local2 > 1,
    sat,
    [local1, local2],
)

join = And(needs_origin, observed_active, observed_second, observed_same)
start = And(needs_origin, observed_second, Not(join))
cancel_origin = And(observed_active, Not(observed_first), Not(observed_second))
session = naive.extend(
    "chapter 19: scoped shared registry and independent waiters",
    [],
    connect(join, start, cancel_origin, False),
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": sat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat,
     "A18: negative result and invalidation observation": unsat,
     "A19: coalescing registry and waiter observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat,
     "A18: negative result and invalidation observation": sat,
     "A19: coalescing registry and waiter observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "coalescing safety violation under accurate registry and waiter feedback",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "a waiting second request loses its origin after first cancellation",
    [*session.constraints, contract.assumption(session.state), actual_second],
    cancel_origin,
    unsat,
)
check_counterexample(
    "second waiter receives after its own deadline",
    session.constraints,
    And(session.state["coalesce_delivered2"], completed_at > deadline2),
    unsat,
)
check_counterexample(
    "second waiter succeeds after the first waiter's earlier deadline",
    [*session.constraints, contract.assumption(session.state), actual_first,
     deadline1 < completed_at, completed_at <= deadline2],
    session.state["coalesce_delivered2"],
    sat,
    [deadline1, deadline2, completed_at],
)
check_counterexample(
    "negative hit starts or joins an origin request",
    [*session.constraints, previous["negative_hit"]],
    Or(join, start),
    unsat,
)
```

| 問い | 結果と条件 |
| --- | --- |
| Keyだけを比較すると認可の異なる待機者が参加するか | SAT。Keyとスコープの観測が正確でも、スコープを比較しなければ起こり得ます。 |
| 先頭の待機者が終了すれば共有処理を取り消してよいか | SATの反例があります。別の待機者が必要としている場合です。正しい待機者観測の下で、採用した制御が取り消すケースはUNSATです。 |
| 各Replicaが独立に一つずつ開始すると全体で一つになるか | SATの反例があります。二つのReplicaが各一件を開始できます。 |
| 単一の原子的な共有範囲で前提A19が成立すれば安全か | SC19違反はUNSAT。観測が不正確な場合は違反がSATです。 |
| 一人目の期限が切れた後、二人目は自身の期限内に受け取れるか | SAT。二人目の期限後の配布はUNSATです。 |
| Negative Cache hitでも共有取得を始めるか | UNSAT。hitは新しいorigin取得や参加を必要としません。 |

このモデルの登録は一つの共有範囲で原子的に行われると仮定します。Replica間のLease、同時に空きを観測した複数の登録、配送遅延、実装されたCancellationの終了確認、待機者全員の進行性は検証していません。各Replicaで独立した登録を使う場合、全体で一件という保証は得られません。

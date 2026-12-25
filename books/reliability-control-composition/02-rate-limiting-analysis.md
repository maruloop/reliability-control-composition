---
title: "2-2 合成・分析・検証 — 局所仕様を守る二つの制御が衝突する"
---

:::message
この節では、STAMPに基づく分析手法であるSTPAを使い、サービスAのRate LimiterとBFFのCircuit Breakerを組み合わせるときに必要な制御と安全制約を整理します。Z3Pyによる形式検証で、モデル上の振る舞いを確かめます。

分析と検証は専門的な内容です。実務に必要な制御や安全制約だけを把握したい方は、この節を飛ばして第3節へ進んでください。

[2-3 設計判断へ進む](./02-rate-limiting-decisions)
:::

## 1. 分析の目的を定める

対象は、BFFがサービスA向けの送信を制御し、サービスAが自分の受付を制御する構成です。サービスAの受付余力と、サービスAの情報を必要とするリクエストを集約APIが処理できるかを追います。サービスAが応答できれば集約結果を返せるよう、ほかの依存先とBFFには余裕があるとします。

### 損失

| ID | ユーザーにとっての損失 |
| --- | --- |
| L2-1 | サービスAの情報を使う集約機能を、提供できる状況で利用できない。 |
| L2-2 | サービスAが一度受け付けた要求について、ユーザーが許容時間内に応答を得られない。 |

### ハザードとシステムの安全制約

| ID | ハザード | 安全制約 |
| --- | --- | --- |
| H2-1 | サービスAの情報を必要とするリクエストがあり、サービスAとBFFにその要求を処理する余力があるのに、送信または受付が抑えられている。［L2-1］ | SC2-1　健全なサービスAに処理できる要求があるとき、制御による不要な送信・受付の抑止を防ぐ。 |
| H2-2 | サービスAの受付済み要求がその時点の実処理能力を超え、応答に必要な処理枠が足りなくなっている。［L2-2］ | SC2-2　サービスAに流入させる要求を調整し、受付済みの要求に必要な処理能力を確保する。 |

## 2. 制御構造を描く

TODO サービスAのRate LimiterとBFFのCBを、制御アクションと受付拒否のフィードバックでつないだ制御構造を図にする。

| 項目 | サービスAのRate Limiter | BFFのCircuit Breaker |
| --- | --- | --- |
| 制御対象 | サービスAへの各要求を受け付ける処理。 | サービスAに向けた通常呼び出しの開始。 |
| 制御アクション | 受付が予算を超える要求を拒否する。 | 対象範囲を指定して、サービスAへの通常の呼び出しを遮断する。 |
| フィードバック | 対象とする受付周期や範囲における、受け付けた件数。 | 呼び出しが完了した際のHTTPステータス。初期CBは5xxをすべて失敗として数える。 |
| プロセスモデル | 対象の受付周期と、残っていると認識している受付予算。 | 状態、観測窓の件数と失敗率、遮断・復旧試行の状況。 |

サービスAの受付予算は、サービスA全体が一周期に受け付けられる要求数の上限です。Rate Limiterがその周期の予算を使い切って要求を拒否すると、サービスAは一時的に追加の要求を処理できないことを `503` で伝えます。この応答は、サービスAの制御アクションの結果としてBFFのCBに届きます。[RFC 9110 §15.6.4](https://www.rfc-editor.org/rfc/rfc9110#section-15.6.4)

CBの遮断アクションには、どの要求群を止めるかというパラメータがあります。この節で分析するのはサービスA向けのCBなので、遮断範囲はサービスA全体です。サービスBとサービスCには、それぞれ対応するCBがあります。初期CBがフィードバックとして得るのは、完了結果とそのHTTPステータスです。サービスAの受付予算がいつ補充されるか、応答がどんな理由で返ったかは、追加の観測を設計する論点になります。

## 3. 不適切な制御アクションを特定する

4つのガイドワードを各制御アクションに当てます。UCAの文脈には、実際の受付余力や需要を記します。その状態を制御器が誤って認識する理由は、Loss Scenarioで掘り下げます。[STPA Handbook、pp. 36–41](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=36)

### CA2-1　サービスAのRate Limiterが、この要求を拒否する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA2-1　サービスAの処理余力がなく、対象の受付予算も尽きているとき、Rate Limiterが追加の要求に拒否を出さない。［H2-2］ |
| 提供する | UCA2-2　サービスAに受付余力があり、対象の受付予算も残っていて、許可される要求が来たとき、Rate Limiterがその要求を拒否する。［H2-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA2-3　サービスAに追加の処理枠がなく、次の要求を断る必要があるとき、Rate Limiterがその要求を受け付ける判断が確定した後にしか拒否を出さない。［H2-2］ |
| 早く止めすぎる・長く適用しすぎる | 該当なし。このアクションは1件の要求への拒否判断。必要な時点に判断が届くかは、直前のガイドワードで扱う。 |

### CA2-2　BFFのCBが、指定した範囲でサービスAへの通常呼び出しを遮断する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA2-4　サービスAの実処理能力が受付予算を下回り、BFFから追加の呼び出しを送ると受付済みの処理が維持できなくなるとき、CBが遮断を提供しない。［H2-2］ |
| 提供する（不要な文脈） | UCA2-5　サービスAが健全で、その時点の需要をすべて受け付けられるとき、CBがOPENになり、サービスAへの通常呼び出しを一律に遮断する。［H2-1］ |
| 提供する（誤ったパラメータ） | UCA2-9　サービスAに一部の要求を処理できる受付余力があり、残りの要求は受付上限により拒否すべきとき、CBが受付可能な要求も含めて、遮断対象にサービスA全体を指定する。［H2-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA2-6　サービスAの受付余力が戻り、サービスAの情報を必要とするリクエストがある時点で、CBが過負荷だった期間に対して必要だった遮断を遅れて始める。［H2-1］ |
| 早く止めすぎる・長く適用しすぎる | UCA2-7　サービスAが通常流量を受け付けるには容量が足りない間に、CBが遮断を解除する。［H2-2］ UCA2-8　サービスAに受付余力が戻り需要もあるのに、CBが遮断を続ける。［H2-1］ |

Rate Limiterには、受付予算と実容量が不足する文脈で要求を受け付ける前に拒否し、対象の予算と余力がそろう要求を通すという制約が必要です［UCA2-1〜UCA2-3］。CBには、サービスAへの追加送信が受付済みの処理を損なう文脈で必要な遮断を間に合わせ、受付余力が回復している文脈で不要な遮断を続けないという制約が必要です［UCA2-4〜UCA2-8］。遮断対象には、受付を制限すべき範囲を超える要求を含めないという制約も必要です［UCA2-9］。両者にとって必要な観測の意味と時点、遮断に使える範囲が、この後の設計の論点になります。

## 4. Loss Scenarioを特定する

### UCAが発生する経路

1. LS2-1　正常な受付拒否を根拠に、CBが遮断範囲を広げすぎる。

   一つの受付周期に250件が来る。サービスAは上限どおり100件を受け付けて正常に処理し、残りの150件には `503` を返す。次の周期が始まり、サービスAの受付予算が100件に戻る。次の周期にも250件の需要があるため、そのうち100件は処理できる。初期CBは直前の周期の結果を評価し、150件の `503` をすべて障害による失敗とみなす。失敗率は60%となる。50%の閾値を超えたためサービスA全体が障害状態にあると判断し、OPENになって通常呼び出しを一律に遮断する。受付と遮断はそれぞれの仕様どおりに動くが、サービスAが処理できる100件も止まる。［UCA2-9 → H2-1 → L2-1］
2. LS2-2　正常な受付拒否をきっかけに、CBが遮断を続けすぎる。

   LS2-1と同じ応答を、CBが予算の補充前に評価してOPENになる。次の周期にサービスAの受付予算が戻っても、その変化をCBは観測できない。CBは設定された期間が過ぎるまで遮断を続け、サービスAが新たに受け付けられる要求も止める。［UCA2-8 → H2-1 → L2-1］
3. LS2-3　CBが遅れて届いた観測で不要な遮断を始める。

   サービスAが返した `503` が集計器で滞留する。その結果がCBに届く時点では受付余力が戻り、需要も下がってサービスAが現在の要求をすべて処理できる。CBは過去の集計値からサービスAが現在も要求を処理できないと見積もり、遮断を始める。［UCA2-5 → H2-1 → L2-1］ 過負荷だった時点で遮断が必要だった場合には、必要な時点を過ぎた遮断でもある。［UCA2-6 → H2-1 → L2-1］
4. LS2-4　Rate Limiterの予算と実際の処理能力がずれる。

   外乱でサービスAの処理枠が減り、設定済みの受付予算のままでは過剰な要求が通る。失敗の完了結果も遅れているため、CBは遮断せず、受付済みの要求の滞留が増える。CBが少数の復旧試行の成功だけを根拠に遮断を解除した場合にも、通常流量が残り容量を超え得る。［UCA2-4、UCA2-7 → H2-2 → L2-2］
5. LS2-5　Rate Limiterが別の時点の受付予算で判断する。

   同じ周期の受付結果の反映が遅れると、予算が残っていると認識して拒否を出さない。逆に、新しい周期に入っても古い周期の使い切った予算を参照すると、受付可能な要求に拒否を出す。［UCA2-1 → H2-2 → L2-2、UCA2-2 → H2-1 → L2-1］
6. LS2-6　受付を確定した後に拒否を計算する。

   Rate Limiterが非同期の集計結果を待っている間に受付処理が進み、上限超過を検知して拒否を出すときには、すでに追加の要求を実行する枠を使っている。［UCA2-3 → H2-2 → L2-2］

### 制御アクションが意図どおりに実行されない経路

7. LS2-7　拒否の指示が受付処理に間に合わない。

   サービスAのRate Limiterは受付判断の前に、要求を拒否する適切な指示を出す。指示が受付を実行する処理に伝わるまでの遅延で、受付側は古い許可状態を使って処理を始め、容量を使い切る。［CA2-1 → H2-2 → L2-2］

## 前章のCBが置いた前提を調べる

第1章のCBは、対象期間の正常な完了と実行失敗を区別した観測が届くことをAssumption A1に置きました。サービスAがRate Limiterを加えると、受付時の正常な拒否も `503` になり、初期CBがそのまま失敗に数える場合があります。この章では、サービスAの受付判断、応答の分類、BFFの遮断判断をつないでA1を再検査します。

| 制御器 | 前提 | 保証と安全制約 |
| --- | --- | --- |
| BFFのCB | A1：対象期間の観測件数と実行失敗件数が実際の完了結果に一致する。 | G1：その結果の閾値判定に従って遮断する。SC1：OPENの適用中は通常送信を始めない。 |
| サービスAのRate Limiter | A2：受付予算は実処理能力以内で、受付処理に到達する総数は入口の処理能力以内である。 | G2：受付件数は予算を超えない。SC2：受付件数は実処理能力以内で、入口の処理能力も超えない。 |

G2はローカルの予算に対する保証です。実処理能力の低下や、観測と受付の間に他の処理が枠を使う場合に、A2が成立するとは限りません。予算の確認と消費を原子的に行うことも別の条件です。

次の実行例では、一度の受付の後、予算補充とCBの観測を入れ替えた二通りも別の短い遷移として確かめます。どちらも受付と判定は同じ局所規則で決まり、実行失敗はありません。

以下は第1章から引き継いだ `session` に、サービスAの受付制御を追加します。第1章の成功・実行失敗件数と同じ記号を、サービスAが受け付けた処理の結果につなぎます。まず正常な拒否を失敗に数えるモデルを作り、A1の違反とH2-1を別々に検査します。その後、拒否理由を正確に受け取り、判定前に正常な拒否を除外する構成へ変更し、全契約を再検査します。

`mise exec -- uv run --project verification python verification/run_chapters.py --chapter 2` は、第1章からこのコードまでを順に実行します。

```python
from z3 import And, Bool, BoolSort, Function, If, Int, IntSort, Or, sat, unsat

from verification.z3_model import (
    ControllerContract, check_counterexample, check_guarantee, expect_result,
)

previous = session.state
budget = Int("c2_budget")
physical_capacity = Int("c2_physical_capacity")
frontdoor_capacity = Int("c2_frontdoor_capacity")
incoming = Int("c2_incoming")
admitted = If(incoming < budget, incoming, budget)
refusals = incoming - admitted
status_samples = previous["actual_samples"] + refusals
status_failures = previous["actual_failures"] + refusals
status_trip = And(
    status_samples >= previous["min_samples"],
    status_failures >= previous["failure_threshold"],
)
pool_available = previous["pool_capacity"] - previous["pool_occupied"]
pool_limited = If(previous["offered"] < pool_available,
                  previous["offered"], pool_available)
status_sent = If(status_trip, 0, pool_limited)

status_only = session.extend(
    "chapter 2: status-only refusal feedback",
    [budget > 0, physical_capacity >= 0, incoming >= 0, frontdoor_capacity >= incoming,
     previous["actual_samples"] == admitted],
    {
        "limiter_budget": budget,
        "limiter_capacity": physical_capacity,
        "limiter_incoming": incoming,
        "limiter_total_arrivals": incoming,
        "limiter_frontdoor_capacity": frontdoor_capacity,
        "limiter_admitted": admitted,
        "limiter_refusals": refusals,
        "observed_samples": status_samples,
        "observed_failures": status_failures,
        "cb_open": status_trip,
        "cb_applied_open": status_trip,
        "sent": status_sent,
    },
).add_contract(
    ControllerContract(
        "A2: admission budget",
        lambda s: And(s["limiter_budget"] <= s["limiter_capacity"],
                      s["limiter_total_arrivals"] <= s["limiter_frontdoor_capacity"]),
        lambda s: s["limiter_admitted"] <= s["limiter_budget"],
        lambda s: And(s["limiter_admitted"] <= s["limiter_capacity"],
                      s["limiter_total_arrivals"] <= s["limiter_frontdoor_capacity"]),
    )
)
status_only.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": sat, "A2: admission budget": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat},
)
check_counterexample(
    "H2-1: normal refusals block a processable request",
    [*status_only.constraints, previous["actual_failures"] == 0,
     physical_capacity >= budget, previous["offered"] > 0, pool_available > 0,
     previous["offered"] <= budget],
    And(refusals > 0, status_trip, status_sent == 0),
    sat,
    [budget, physical_capacity, incoming, refusals, previous["offered"],
     previous["min_samples"], previous["failure_threshold"]],
)
cycle_budget = Int("c2_cycle_budget")
cycle_offered = Int("c2_cycle_offered")
cycle_next_demand = Int("c2_cycle_next_demand")
cycle_minimum = Int("c2_cycle_minimum")
cycle_threshold = Int("c2_cycle_threshold")
cycle_admitted = If(cycle_offered < cycle_budget, cycle_offered, cycle_budget)
cycle_refusals = cycle_offered - cycle_admitted
cycle_conditions = [cycle_budget > 0, cycle_offered > cycle_budget,
                    cycle_next_demand > 0, cycle_next_demand <= cycle_budget,
                    cycle_minimum > 0, cycle_threshold > 0]


def refill_cycle(state):
    _, breaker_open = state
    return cycle_budget, breaker_open


def observe_cycle(state, classified_failures):
    remaining, breaker_open = state
    trip = And(cycle_offered >= cycle_minimum, classified_failures >= cycle_threshold)
    return remaining, Or(breaker_open, trip)


after_admission = (cycle_budget - cycle_admitted, False)
refill_then_observe = observe_cycle(refill_cycle(after_admission), cycle_refusals)
observe_then_refill = refill_cycle(observe_cycle(after_admission, cycle_refusals))
reason_aware = observe_cycle(refill_cycle(after_admission), 0)
refill_before_observe = And(refill_then_observe[1], refill_then_observe[0] > 0,
                            cycle_next_demand <= refill_then_observe[0])
observe_before_refill = And(observe_then_refill[1], observe_then_refill[0] > 0,
                            cycle_next_demand <= observe_then_refill[0])
check_counterexample(
    "LS2-1: refill before status observation still leaves a processable request blocked",
    cycle_conditions,
    refill_before_observe,
    sat,
    [cycle_budget, cycle_offered, cycle_refusals, cycle_next_demand],
)
check_counterexample(
    "LS2-2: refill after status observation still leaves a processable request blocked",
    cycle_conditions,
    observe_before_refill,
    sat,
    [cycle_budget, cycle_offered, cycle_refusals, cycle_next_demand],
)
check_counterexample(
    "example: 150 of 250 normal refusals exceed a 50-percent threshold",
    [*cycle_conditions, cycle_budget == 100, cycle_offered == 250,
     cycle_next_demand == 100, cycle_minimum == 1, cycle_threshold == 126],
    And(cycle_refusals == 150, 2 * cycle_refusals > cycle_offered,
        refill_before_observe),
    sat,
    [cycle_budget, cycle_offered, cycle_refusals, cycle_next_demand],
)
check_counterexample(
    "truthful refusal classification blocks a healthy replenished cycle",
    cycle_conditions,
    And(reason_aware[1], reason_aware[0] > 0),
    unsat,
)

check_counterexample(
    "LS2-4: a locally valid budget exceeds reduced capacity",
    status_only.constraints,
    admitted > physical_capacity,
    sat,
    [budget, incoming, physical_capacity],
)

processing = Int("c2_processing")
current_capacity = Int("c2_current_capacity")
actual_budget = Int("c2_actual_budget")
cached_budget = Int("c2_cached_budget")
requested_refusal = cached_budget == 0
applied_refusal = Bool("c2_applied_refusal")
next_processing = If(applied_refusal, processing, processing + 1)
admission_state = [current_capacity > 0, processing >= 0,
                   processing <= current_capacity, actual_budget >= 0,
                   cached_budget >= 0]
check_counterexample(
    "LS2-5: stale positive budget admits beyond capacity",
    [*admission_state, processing == current_capacity,
     actual_budget == 0, cached_budget > 0,
     applied_refusal == requested_refusal],
    next_processing > current_capacity,
    sat,
    [processing, current_capacity, actual_budget, cached_budget],
)
check_counterexample(
    "LS2-5: stale zero budget rejects despite available capacity",
    [*admission_state, processing < current_capacity,
     actual_budget > 0, cached_budget == 0,
     applied_refusal == requested_refusal],
    applied_refusal,
    sat,
    [processing, current_capacity, actual_budget, cached_budget],
)
check_counterexample(
    "LS2-6: a request arrives before refusal is decided",
    [*admission_state, processing == current_capacity,
     actual_budget == 0, ~applied_refusal],
    next_processing > current_capacity,
    sat,
    [processing, current_capacity, actual_budget],
)
check_counterexample(
    "LS2-7: refusal is decided but not applied",
    [*admission_state, processing == current_capacity,
     actual_budget == 0, cached_budget == 0, ~applied_refusal],
    And(requested_refusal, next_processing > current_capacity),
    sat,
    [processing, current_capacity, cached_budget],
)
atomic_processing = If(actual_budget > 0, processing + 1, processing)
atomic_budget = If(actual_budget > 0, actual_budget - 1, actual_budget)
check_guarantee(
    "atomic admission preserves processing plus remaining budget",
    admission_state,
    processing + actual_budget <= current_capacity,
    atomic_processing + atomic_budget <= current_capacity,
)

choose = Function("c2_status_only_decision", IntSort(), IntSort(), BoolSort())
successes_refusal = Int("c2_successes_refusal")
successes_failure = Int("c2_successes_failure")
errors_refusal = Int("c2_errors_refusal")
errors_failure = Int("c2_errors_failure")
expect_result(
    "identical status counts cannot demand different deterministic decisions",
    [successes_refusal >= 0, errors_refusal > 0,
     successes_refusal == successes_failure, errors_refusal == errors_failure,
     ~choose(successes_refusal, errors_refusal),
     choose(successes_failure, errors_failure)],
    unsat,
)

reason_samples = previous["actual_samples"]
reason_failures = previous["actual_failures"]
reason_trip = And(
    reason_samples >= previous["min_samples"],
    reason_failures >= previous["failure_threshold"],
)
session = status_only.extend(
    "chapter 2: correctly classified refusal feedback",
    [],
    {
        "observed_samples": reason_samples,
        "observed_failures": reason_failures,
        "cb_open": reason_trip,
        "cb_applied_open": reason_trip,
        "sent": If(reason_trip, 0, pool_limited),
    },
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat, "A2: admission budget": sat},
)
check_counterexample(
    "H2-1 after accurate classification",
    [*session.constraints, previous["actual_failures"] == 0,
     physical_capacity >= budget, previous["offered"] > 0,
     previous["offered"] <= budget],
    And(refusals > 0, session.state["cb_open"]),
    unsat,
)
check_counterexample(
    "real failures meeting both thresholds do not trip the CB",
    [*session.constraints,
     previous["actual_samples"] >= previous["min_samples"],
     previous["actual_failures"] >= previous["failure_threshold"]],
    ~session.state["cb_open"],
    unsat,
)
```

| 問い | 結果 | 解釈 |
| --- | --- | --- |
| ステータスだけを分類したときA1を破れるか | SAT | サービスAの正常な拒否がCBの観測を変えます。 |
| そのときH2-1も起きるか | SAT | 受付余力と需要があるのに、正常な拒否を数えたCBがOPENになる割当てがあります。 |
| 同じ成功・5xx件数だけから、障害と正常な拒否に違う判断を要求できるか | UNSAT | 決定的な同一の判定関数に、同じ入力で相反する出力を要求することはできません。 |
| 正確な拒否理由を使う構成でA1は破れるか | UNSAT | このモデルでは理由が正しく判定前に届き、対応する正常な拒否だけを除外しています。 |
| 正確な拒否理由を使ったとき、正常な拒否だけでH2-1が生じるか | UNSAT | 実行失敗がないという条件を含みます。受付後の実際の失敗は引き続き数えます。 |
| A2とSC2は維持されるか | どちらもSAT | 設定予算が実処理能力を上回る場合に、それぞれの違反があり得ます。G2はA2の下でUNSATです。 |
| LS2-4〜LS2-7の不足・遅延は起こり得るか | それぞれSAT | 予算と実容量のずれ、古い予算、拒否の判断前・適用前に到着した要求を個別に扱います。 |
| 予算を原子的に消費する受付で上限を守れるか | UNSAT | 受付前に「処理中の数＋残予算」が実容量以下で、容量が受付中に変わらない条件です。 |

前提の違反とハザードは異なります。A1の違反が見つかっても、それだけではCBが実際に遮断したとは言えません。H2-1の問い合わせには、処理能力、需要、閾値とCBの判断を別に加えています。逆に、理由の分類を直しただけではA2やSC2を保証できません。

このモデルは、ある受付周期の件数と次の周期の一回のCB判定を表します。観測の遅延、複数の受付処理の割り込み、理由コードの配送や改ざんの防止はモデル外です。理由の正確性と対象期間の対応は、実装と運用で確認する前提として残ります。

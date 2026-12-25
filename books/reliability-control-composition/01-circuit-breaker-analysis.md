---
title: "1-2 合成・分析・検証 — フィードバックが届く前の枯渇"
---

:::message
この節ではSTPAでCircuit Breakerに求められる制御と安全制約を整理し、Z3Pyで完了結果が届く前の共有枠枯渇、復旧試行、予約枠の条件を調べます。

Z3Pyによる状態遷移と前提条件の検証は専門的な内容です。実務に必要な制御や安全制約を追いたい方は、この節を飛ばして第3節へ進んでください。

[1-3 設計判断へ進む](./01-circuit-breaker-decisions)
:::

## 1. 分析の目的を定める

BFFの集約APIにはサービスAとサービスBの情報が必要です。BFFにはサービスA、サービスB、サービスCに一つずつCBがあり、集約APIへのリクエストは同じスレッドプールを使います。この節では、サービスBとサービスCが健全な状態で、サービスAの応答待ちがBFFの枠を占有したときに、後続のクライアントにどう波及するかを扱います。

### 損失

| ID | ユーザーにとっての損失 |
| --- | --- |
| L1-1 | クライアントが、集約APIの結果を許容時間内に受け取れない。 |
| L1-2 | ユーザーが、サービスAの情報を必要とする機能を、必要な情報がそろう状況で利用できない。 |

### ハザードとシステムの安全制約

| ID   | ハザード                                                                                           | 安全制約                                                        |
| ---- | ---------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| H1-1 | 後続のリクエストが待機しており、サービスAへの呼び出しがBFFの共有枠をすべて占有している。［L1-1］                                           | SC1-1　後続のリクエストが待機する間、サービスAへの呼び出しでBFFの共有枠が埋まる状態を防ぐ。          |
| H1-2 | サービスAが通常の要求を処理でき、BFFとサービスBにもサービスAの情報を必要とするリクエストに応答する余裕があるとき、BFFがサービスAへの通常呼び出しを一律に遮断している。［L1-2］ | SC1-2　サービスAの情報を必要とするリクエストを処理できるとき、サービスAへの通常呼び出しの不要な一律遮断を防ぐ。 |

たとえばH1-1がユーザーの許容時間まで続くと、L1-1につながります。ハザードの記述には、その時点でシステムがどんな状態にあるかを置きます。

## 2. 制御構造を描く

TODO BFFのCBがサービスAへの呼び出しを制御する関係、完了結果のフィードバック、共有スレッドプールへの影響を図にする。

| 構成要素 | この章での役割 |
| --- | --- |
| 制御器 | BFF内のCircuit Breaker（CB）。完了した呼び出しの結果をもとに、サービスAへの次の呼び出しを制御する。 |
| 制御対象 | BFFからサービスAへの呼び出しの開始。通常の呼び出しと復旧試行がある。 |
| フィードバック | 完了した呼び出しのHTTPステータスや結果。初期のCBはサービスAが返した5xxをすべて失敗として数える。 |
| プロセスモデル | CBの内部にあるCLOSED・OPEN・HALF_OPENの状態、観測済みの結果、復旧試行の状況。 |
| 共有資源 | サービスAの応答を待つ処理と、後続のリクエストの処理には同じスレッドプールを使う。実際の空き枠と、CBが観測済みの結果は別の情報である。 |

この節では、通常の呼び出しを遮断するという制御アクションと、復旧試行を1件許可するという制御アクションを調べます。前者はOPENの間継続し、提供されていない間は通常呼び出しを通せます。後者は1件の開始可否を決める離散的なアクションです。

## 3. 不適切な制御アクション（UCA）を特定する

STPA Handbookの4つのガイドワードを、各制御アクションに当てます。各UCAには、制御器、ガイドワード、対象アクション、危険になる文脈、対応するハザードを記します。文脈には、CBの見立てを生んだ理由に先立って、実際のシステムの状態を書きます。継続時間のガイドワードは、継続するアクションに適用します。[STPA Handbook、pp. 36–41](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=36)

「提供する」には、提供自体が危険になる文脈のほか、パラメータが不適切、制御の量や方向が不適切、すでに提供したアクションを繰り返す、適用する速さが不適切といった観点があります。制御アクションが指定できる値に応じて検討します。たとえば第2章では、遮断する対象範囲をパラメータとして扱います。[STPA Handbook、pp. 38–39](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=38)

### CA1-1　CBがサービスAへの通常の呼び出しを遮断する

| ガイドワード           | UCAと対応するハザード                                                                                               |
| ---------------- | ---------------------------------------------------------------------------------------------------------- |
| 提供しない            | UCA1-1　サービスAの応答待ちで共有枠の残りが少なく、後続のリクエストが到着し得るとき、CBが通常呼び出しの遮断を提供しない。［H1-1］                                    |
| 提供する             | UCA1-2　サービスAは正常に通常の要求を処理でき、集約APIのほかの依存先とBFFにも余裕があるとき、CBがOPENになり、サービスAへの通常呼び出しを一律に遮断する。［H1-2］               |
| 早すぎる・遅すぎる・順序が違う  | UCA1-3　サービスAの応答を待つ呼び出しが共有枠を使い切った後に、CBが遮断を開始する。［H1-1］                                                       |
| 早く止めすぎる・長く適用しすぎる | UCA1-4　サービスAの応答がまだ滞留し、送信を再開すると共有枠が尽きるとき、CBが遮断を早く解除する。［H1-1］ UCA1-5　通常の要求を受け付けてよい条件がそろった後も、CBが遮断を続ける。［H1-2］ |

### CA1-2　CBがサービスAへの復旧試行を1件許可する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA1-6　サービスAが復旧し、サービスAへの呼び出しを必要とするリクエストが届き、安全に試行する枠もあるときに、CBが復旧試行を許可しない。この構成で解除判断には試行の結果が必要なため、通常呼び出しの遮断が続き得る。［H1-2］ |
| 提供する | UCA1-7　サービスAへの呼び出しが引き続き滞留しているときに、CBが後続のリクエストを処理する最後の枠を使う復旧試行を許可する。［H1-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA1-8　先の試行がまだサービスAを待っており、次の試行が共有枠を使い切るとき、CBが先の試行の完了を待たずに次の試行を許可する。［H1-1］ |
| 早く止めすぎる・長く適用しすぎる | 該当なし。このアクションの単位は1件の開始許可。試行による枠の占有と次の試行開始の順序は、上のUCAで扱う。 |

これらから、たとえば、CBは共有枠を使い切る前に遮断を有効にする［UCA1-1、UCA1-3］、復旧条件がそろうまで遮断を維持し、そろったら解除する［UCA1-2、UCA1-4、UCA1-5］、復旧試行のための枠と同時試行数を管理する［UCA1-6〜UCA1-8］という制御器の制約を導けます。その制約を満たすだけの観測があるかは、次の段階で確かめます。

## 4. Loss Scenarioを特定する

Handbookに従い、UCAが選ばれる理由と、適切に選ばれたアクションが実行されなかったり効かなかったりする理由を調べます。同じハザードでも、原因によって必要な対策が変わります。[STPA Handbook、pp. 43–50](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=43)

### UCAが発生する経路

1. LS1-1　完了した結果が届く前に枠が埋まる。 実際にはサービスAの処理が滞留している。BFFのCBへのフィードバックは完了した呼び出しに限られるため、CBはCLOSEDのまま通常呼び出しを通す。最初の5xxが返るまでに共有枠が埋まり、後続のリクエストがBFFで待たされる。［UCA1-1、UCA1-3 → H1-1 → L1-1］
2. LS1-2　以前の失敗を、復旧後の状態の判断に使う。 サービスAは新しい要求を処理できる状態に戻ったが、障害中に発行した呼び出しの5xxやタイムアウトが遅れて届く。CBはその失敗をサービスAが現在も異常だという証拠として扱い、OPENになって通常呼び出しを遮断する。［UCA1-2 → H1-2 → L1-2］
3. LS1-3　少数の試行成功を、通常流量を処理できる証拠と扱う。 サービスAは復旧試行の負荷なら処理できる。CBがその成功から通常流量も処理できると見積もって遮断を解除し、再びサービスAの応答待ちで枠が埋まる。［UCA1-4 → H1-1 → L1-1］
4. LS1-4　復旧試行の開始条件に、呼び出しの成功を要求する。CBが「サービスAへの新しい呼び出しが成功したら復旧試行を始める」という方針を取ったとする。OPENで新規呼び出しを遮断し、遮断前の呼び出しがすべて終わると、新しい結果を得るには先に復旧試行を送る必要がある。サービスAが復旧し、試行枠があり、サービスAへの呼び出しを必要とするリクエストが届いても、CBは成功を待ち続け、集約APIに必要なサービスAへの呼び出しは遮断されたままになる。［UCA1-6、UCA1-5 → H1-2 → L1-2］
5. LS1-5　完了前の試行を、空いている試行枠として扱う。 CBが試行枠の使用数を完了済みの結果だけから見積もると、実行中の試行を把握できない場合がある。次の試行を許可し、後続のリクエストに必要な残りの枠まで占有する。［UCA1-7、UCA1-8 → H1-1 → L1-1］

### 制御アクションが意図どおりに実行されない経路

6. LS1-6　遮断の判断が共有される前に送信が始まる。 CBは枠が尽きる前に遮断を指示する。ディスパッチャが新しい制御状態を適用するまで遅延があり、その間に古い許可状態でサービスAへの送信が始まる。残りの共有枠が埋まり、後続のリクエストが待たされる。［CA1-1 → H1-1 → L1-1］

## 5. 前提と安全制約をZ3で確かめる

CBの制御アルゴリズムは、観測した失敗件数が閾値に達すると通常送信を遮断します。ここでは失敗率の計算を失敗件数の閾値に抽象化し、必要な観測件数も変数にします。CBが観測する件数と、サービスAの処理が実際に失敗した件数は、別の情報として扱います。

| 契約 | 内容 |
| --- | --- |
| Assumption A1 | 判定に使う観測件数と失敗件数は、対象の期間・サービスAの実際の完了結果に対応する。 |
| Guarantee G1 | A1が成立する場合、CBは実際の結果に対応する閾値判定に従って遮断を決める。 |
| Safety Constraint SC1 | 遮断が送信処理に適用された間、新たな通常送信を始めない。 |
| 共有枠の契約 A0・G0・SC0 | 使用中の枠数が容量以内であれば、送信開始数を空き枠以下に抑え、送信開始後の占有数も容量以内にする。 |

A1は結果が正しく届くことについての前提で、結果がいつ届くかは保証しません。最初の完了より先に共有枠が埋まる場合、CBが局所仕様を守っていてもH1-1が起こるかを、別の問い合わせで確認します。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 1` で実行できます。SATは条件を満たす割当てがあること、UNSATは指定したモデルと条件の範囲で割当てがないことを意味します。CBの状態と契約は `session` に登録し、後の章で同じ契約を現在の合成状態に対して再検査します。

```python
from z3 import And, Bool, Concat, Const, Empty, Function, If, Implies, Int, IntSort, Not, SeqSort, Unit, sat, unsat

from verification.z3_model import (
    ControllerContract,
    check_counterexample,
    check_guarantee,
    check_invariant_base,
    check_invariant_step,
)

workers = Int("c1_workers")
arrivals = Int("c1_arrivals")
completed = Int("c1_completed")
started = If(arrivals < workers, arrivals, workers)
waiting = arrivals - started
initial_window = [workers > 0, arrivals > workers, completed == 0]

check_counterexample(
    "LS1-1: pool exhausted before feedback",
    initial_window,
    And(started - completed == workers, waiting > 0),
    sat,
    [workers, arrivals, completed],
)

freed = Int("c1_freed")
after_trip_occupied = started - freed
without_cb_occupied = after_trip_occupied + freed
with_cb_occupied = after_trip_occupied
after_feedback = [workers > 0, arrivals - workers >= freed, freed > 0, freed <= workers]
check_counterexample(
    "LS1-1: without CB the freed slots fill again",
    after_feedback,
    without_cb_occupied == workers,
    sat,
    [workers, freed],
)
check_guarantee(
    "OPEN prevents new normal calls but keeps existing calls",
    after_feedback,
    freed > 0,
    And(with_cb_occupied == workers - freed, with_cb_occupied < workers),
)

capacity = Int("c1_service_capacity")
old_samples = Int("c1_old_samples")
old_failures = Int("c1_old_failures")
minimum = Int("c1_old_minimum")
threshold = Int("c1_old_threshold")
old_trip = And(old_samples >= minimum, old_failures >= threshold)
check_counterexample(
    "LS1-2: old failures block a recovered service",
    [workers > 0, capacity >= workers, old_samples > 0,
     old_failures > 0, old_failures <= old_samples,
     minimum > 0, threshold > 0, arrivals > 0],
    old_trip,
    sat,
    [workers, capacity, old_samples, old_failures, minimum, threshold],
)

probe = Int("c1_successful_probe")
normal_demand = Int("c1_normal_demand")
normal_started = If(normal_demand < workers, normal_demand, workers)
probe_success = And(probe > 0, probe <= capacity)
check_counterexample(
    "LS1-3: one successful probe precedes saturation",
    [workers > 0, capacity > 0, capacity < workers,
     normal_demand > workers],
    And(probe_success, normal_started == workers, normal_demand > normal_started),
    sat,
    [workers, capacity, probe, normal_demand],
)

wait_elapsed = Bool("c1_wait_elapsed")
prior_success = Bool("c1_prior_probe_success")
can_start_probe = And(wait_elapsed, prior_success)
check_counterexample(
    "LS1-4: requiring prior success prevents the first probe",
    [workers > 0, capacity >= workers, wait_elapsed, Not(prior_success)],
    Not(can_start_probe),
    sat,
    [workers, capacity, wait_elapsed, prior_success],
)

probe_budget = Int("c1_probe_budget")
probe_demand_1 = Int("c1_probe_demand_1")
probe_demand_2 = Int("c1_probe_demand_2")
first_probe = If(probe_demand_1 < probe_budget, probe_demand_1, probe_budget)
first_probe = If(first_probe < workers, first_probe, workers)
second_probe = If(probe_demand_2 < probe_budget, probe_demand_2, probe_budget)
second_probe = If(second_probe < workers - first_probe, second_probe, workers - first_probe)
check_counterexample(
    "LS1-5: uncounted in-flight probes fill the pool",
    [workers > 0, probe_budget > 0, probe_demand_1 > 0, probe_demand_2 > 0],
    And(first_probe + second_probe == workers, first_probe + second_probe > probe_budget),
    sat,
    [workers, probe_budget, probe_demand_1, probe_demand_2],
)

occupied_before_apply = Int("c1_occupied_before_apply")
demand_before_apply = Int("c1_demand_before_apply")
available_before_apply = workers - occupied_before_apply
sent_before_apply = If(demand_before_apply < available_before_apply,
                       demand_before_apply, available_before_apply)
check_counterexample(
    "LS1-6: send occurs between OPEN decision and application",
    [workers > 0, occupied_before_apply >= 0, occupied_before_apply < workers,
     demand_before_apply > available_before_apply,
     old_samples > 0, old_failures > 0, old_failures <= old_samples,
     minimum > 0, threshold > 0],
    And(old_trip, occupied_before_apply + sent_before_apply == workers),
    sat,
    [workers, occupied_before_apply, demand_before_apply,
     old_samples, old_failures, minimum, threshold],
)

occupied = Int("c1_occupied")
demand = Int("c1_demand")
reserved = Int("c1_reserved")
available = If(workers - reserved > occupied, workers - reserved - occupied, 0)
admitted = If(demand < available, demand, available)
reserve_conditions = [workers > 0, occupied >= 0, occupied < workers, demand >= 0, reserved > 0]
check_guarantee(
    "a positive atomic reservation preserves a free slot",
    reserve_conditions,
    reserved > 0,
    occupied + admitted < workers,
)

initial_occupancy = Int("c1_initial_occupancy")
next_occupancy = Int("c1_next_occupancy")
check_invariant_base(
    "reserved-slot invariant base",
    [workers > 0, initial_occupancy == 0],
    initial_occupancy < workers,
)
check_invariant_step(
    "reserved-slot invariant step",
    [workers > 0, occupied >= 0, demand >= 0, reserved > 0,
     next_occupancy == occupied + admitted],
    occupied < workers,
    next_occupancy < workers,
)

event_sequence = SeqSort(IntSort())
fold_tail = Const("c1_fold_tail", event_sequence)
fold_suffix = Const("c1_fold_suffix", event_sequence)
fold_state, fold_event = Int("c1_fold_state"), Int("c1_fold_event")
fold_run = Function("c1_fold_run", event_sequence, IntSort(), IntSort())
fold_step = Function("c1_fold_step", IntSort(), IntSort(), IntSort())
empty_events = Empty(event_sequence)
next_fold_state = fold_step(fold_state, fold_event)
check_invariant_base(
    "transition-sequence concatenation base",
    [fold_run(empty_events, fold_state) == fold_state],
    fold_run(Concat(empty_events, fold_suffix), fold_state) ==
        fold_run(fold_suffix, fold_run(empty_events, fold_state)),
)
check_invariant_step(
    "transition-sequence concatenation inductive step",
    [fold_run(Concat(Unit(fold_event), fold_tail, fold_suffix), fold_state) ==
         fold_run(Concat(fold_tail, fold_suffix), next_fold_state),
     fold_run(Concat(Unit(fold_event), fold_tail), fold_state) ==
         fold_run(fold_tail, next_fold_state)],
    fold_run(Concat(fold_tail, fold_suffix), next_fold_state) ==
        fold_run(fold_suffix, fold_run(fold_tail, next_fold_state)),
    fold_run(Concat(Unit(fold_event), fold_tail, fold_suffix), fold_state) ==
        fold_run(fold_suffix, fold_run(Concat(Unit(fold_event), fold_tail), fold_state)),
)

cb_probe_limit = Int("c1_cb_probe_limit")
cb_probe_inflight = Int("c1_cb_probe_inflight")
cb_probe_requested = Bool("c1_cb_probe_requested")
cb_probe_started = If(And(wait_elapsed, cb_probe_requested, cb_probe_inflight < cb_probe_limit), 1, 0)
cb_probe_pending = cb_probe_inflight + cb_probe_started
probe_conditions = [cb_probe_limit > 0, cb_probe_inflight >= 0,
                    cb_probe_inflight <= cb_probe_limit]
check_counterexample(
    "atomic probe admission exceeds its shared in-flight limit",
    probe_conditions,
    cb_probe_pending > cb_probe_limit,
    unsat,
)
check_counterexample(
    "first probe is blocked for lack of an earlier success",
    [*probe_conditions, wait_elapsed, cb_probe_requested,
     cb_probe_inflight == 0, Not(prior_success)],
    cb_probe_started == 0,
    unsat,
)

service_a_failure = Bool("c1_service_a_failure")
service_b_failure = Bool("c1_service_b_failure")
service_a_before = Bool("c1_service_a_before")
service_b_before = Bool("c1_service_b_before")
service_a_after = If(service_a_failure, True, service_a_before)
service_b_after = If(service_b_failure, True, service_b_before)
check_counterexample(
    "service A opens while service B keeps its own state",
    [service_a_failure, Not(service_a_before), Not(service_b_failure)],
    And(service_a_after, service_b_after == service_b_before),
    sat,
)
check_counterexample(
    "service A feedback changes an independent service B breaker",
    [Not(service_b_failure)],
    service_b_after != service_b_before,
    unsat,
)

successes = Int("c1_successes")
failures = Int("c1_failures")
min_samples = Int("c1_min_samples")
failure_threshold = Int("c1_failure_threshold")
offered = Int("c1_offered")
observed_samples = successes + failures
observed_failures = failures
trip = And(observed_samples >= min_samples, observed_failures >= failure_threshold)
pool_available = workers - occupied
pool_limited = If(offered < pool_available, offered, pool_available)
sent = If(trip, 0, pool_limited)

session = session.extend(
    "chapter 1: completed-result CB",
    [successes >= 0, failures >= 0, min_samples > 0,
     failure_threshold > 0, offered >= 0, workers > 0,
     occupied >= 0, occupied <= workers, *probe_conditions],
    {
        "actual_samples": successes + failures,
        "actual_failures": failures,
        "observed_samples": observed_samples,
        "observed_failures": observed_failures,
        "min_samples": min_samples,
        "failure_threshold": failure_threshold,
        "cb_open": trip,
        "cb_applied_open": trip,
        "cb_probe_limit": cb_probe_limit,
        "cb_probe_pending": cb_probe_pending,
        "pool_capacity": workers,
        "pool_occupied": occupied,
        "offered": offered,
        "sent": sent,
    },
).add_contract(
    ControllerContract(
        "A0: BFF pool capacity",
        lambda s: And(s["pool_occupied"] >= 0, s["pool_occupied"] <= s["pool_capacity"]),
        lambda s: s["sent"] <= s["pool_capacity"] - s["pool_occupied"],
        lambda s: s["pool_occupied"] + s["sent"] <= s["pool_capacity"],
    )
).add_contract(
    ControllerContract(
        "A1: CB feedback",
        lambda s: And(s["observed_samples"] == s["actual_samples"],
                      s["observed_failures"] == s["actual_failures"]),
        lambda s: And(s["cb_open"] == And(
            s["actual_samples"] >= s["min_samples"],
            s["actual_failures"] >= s["failure_threshold"]),
            s["cb_probe_pending"] <= s["cb_probe_limit"]),
        lambda s: And(Implies(s["cb_applied_open"], s["sent"] == 0),
                      s["cb_probe_pending"] <= s["cb_probe_limit"]),
    )
)
check_counterexample(
    "CB trips despite zero failures",
    [*session.constraints, failures == 0],
    trip,
    unsat,
)
session.check_contracts(
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat},
)
```

| 問い | 結果と範囲 |
| --- | --- |
| 最初の完了前に共有枠が埋まるか | SAT。空の枠への送信と後続要求の到着を一回の判断で表した反例です。 |
| LS1-2〜LS1-6の条件下で危険な状態になり得るか | それぞれSAT。古い完了結果、部分復旧、試行の開始条件・数、遮断の決定と適用の間を、それぞれ別の簡略モデルで表しています。 |
| 完了後、遮断なしで空き枠が再び埋まるか | SAT。新たな需要が空き枠以上ある条件です。 |
| 遷移列を途中で分けて実行しても結果は一致するか | 状態更新を左から順に適用する定義の下で、空列の基底と任意の先頭イベントの帰納ステップはいずれもUNSATです。 |
| サービスAのCBが開くとサービスBも変わるか | サービスB自身の障害Feedbackがなければ、サービスAの状態変更だけでサービスBのCBは変わりません。 |
| 最初のProbeと共有Probe枠はどうなるか | 待機時間後、先行成功がなくても空き枠があれば開始でき、原子的な受付後の未完了Probe数が上限を超えるケースはUNSATです。 |
| OPENを適用すると通常送信を止められるか | UNSAT。遮断を送信処理へ即時に適用し、既存の処理は維持するモデルです。 |
| 正の予約枠は維持できるか | 初期状態と一回の遷移の帰納ステップがともにUNSAT。占有数の確認と枠の取得が原子的で、占有数の減少を含む他の遷移もこの条件を保つことが必要です。 |
| A1とG1、SC1 | それぞれの違反はUNSAT。第1章では観測値を実際の完了結果と同一として定義しています。 |

LS1-2〜LS1-6はそれぞれの条件と前後の判断を切り出した反例候補で、すべてのイベントを含む長い実行列の到達可能性は検査していません。ユーザーのタイムアウトについても、待ちの長さを表す別の時間モデルが必要です。第2章では、サービスAが正常な受付拒否を返したときにA1が維持されるかを調べます。

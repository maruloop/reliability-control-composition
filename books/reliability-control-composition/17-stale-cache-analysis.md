---
title: "17-2 合成・分析・検証 — staleを障害時の限定手段にする"
---

:::message
STPAでStale Cache、CB、Fallbackを合成します。Z3Pyで失敗理由、元の取得時刻、通常TTL超過後の許容期間を検証します。分析・検証の手順は専門的な内容です。結論は[17-3 設計判断](./17-stale-cache-decisions)へ進んでください。
:::

## 損失・ハザード・安全制約

L17-1は古い情報でユーザーの判断を誤らせること、L17-2は一時障害で機能を全停止することです。H17-1は正常時にもstaleを返すこと、H17-2は上限超過のstaleを返すことです。SC17-1は下流エラーを観測した場合だけstaleを許す、SC17-2は年齢上限を守る、SC17-3はstale表示と観測を行う、です。

## 2. 制御構造

制御対象はC任意値の採用、プロセスモデルはorigin時刻・stale age・エラー分類・復旧確認、フィードバックはC結果とCB状態です。

## 3. 不適切な制御アクションを特定する

### CA17-1　実障害時にstale値を返す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 上限内のstaleがあるのに任意情報を停止する | H17-2／LS17-1 |
| 提供する | 正常時、または年齢上限超過で返す | H17-1／LS17-2 |
| 早すぎる・遅すぎる・順序違い | 未送信やCB OPENを実障害と確定する | H17-1／LS17-5 |
| 早く止めすぎる・長く適用しすぎる | 復旧後もstaleを返し続ける | H17-1／LS17-7 |

### CA17-2　復旧後に通常Cacheへ戻す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 復旧したサービスCの値へ戻れない | H17-1／LS17-7 |
| 提供する | stale値を通常値として書き戻す | H17-1／LS17-6 |
| 早すぎる・遅すぎる・順序違い | 成功確認前に通常更新する | H17-1／LS17-6 |
| 早く止めすぎる・長く適用しすぎる | 障害中に通常更新を続ける | H17-2／LS17-5 |

## 4. Loss Scenarioを特定する

LS17-1ではtimeoutを受けた後にstaleを返すが、CBのOPEN理由を正常応答として記録する。LS17-2では時刻メタデータが欠け、期限判定を省略してしまう。LS17-3ではサービスCが復旧したのに更新リクエストが少なく、staleが継続する。LS17-4ではstaleを通常Cacheに書き戻し、以後の障害がなくても古い値を返す。

LS17-5はCB未送信を実エラー扱い、LS17-6はstaleの通常Cache書戻し、LS17-7は復旧後も終了条件未成立の経路です。H17-1/H17-2からL17-1へ追跡します。

## 5. 障害時のStale利用を合成する

第16章までの通常Cacheと再検証を引き継ぎます。通常TTLを超えたサービスCの任意情報を使う場合、元取得時刻からの総年齢を計算し、通常TTLを超えてからの期間が許容期間以内かを判定します。通常Cacheのhitとしては扱わず、Staleの理由と取得時刻を付けた縮退応答にします。サービスAとサービスBの必須情報は代替しません。

採用理由は、サービスCの実行後失敗、または送信後に応答が時間内に届かなかったTimeoutです。CBによる未送信、正常なAdmission拒否、Cache missの受付制限は実行後の障害に数えません。A17は結果、元取得時刻、世代と無効化状態の観測が正しいことです。G17は観測上の障害と許容期間を確認し、Staleを表示して通常Cacheに書き戻さないこと、SC17は実際の障害と年齢・認可条件も満たすことです。

次のコードは `mise exec -- uv run --project verification python verification/run_chapters.py --chapter 17` で第1章から累積して実行します。時間は同じ時計で測る非負整数とします。

```python
from z3 import And, Bool, If, Implies, Int, Not, Or, sat, unsat

from verification.z3_model import ControllerContract, check_counterexample

previous = session.state
available = Bool("c17_stale_available")
stale_allowance = Int("c17_stale_allowance")
now = previous["cache_now"]
origin = previous["cache_actual_origin"]
observed_origin = previous["cache_observed_origin"]
ttl = previous["cache_ttl"]
observed_timeout = And(previous["response_c_attempted"], previous["response_reason"] == 2)
observed_failure = Or(previous["response_c_failure_counted"], observed_timeout)
actual_failure = Or(previous["response_c_actual_failure"], observed_timeout)
no_fresh_hit = And(Not(previous["cache_hit"]), Not(previous["layer_hit"]))


def connect(selected, labeled, written):
    return {"stale_available": available, "stale_allowance": stale_allowance,
            "stale_selected": selected, "stale_labeled": labeled,
            "stale_written_normal": written,
            "stale_reported_origin": If(selected, observed_origin, -1),
            "stale_reported_age": If(selected, now - observed_origin, -1),
            "stale_reason": If(selected, previous["response_reason"], 0),
            "stale_observed_failure": observed_failure,
            "stale_actual_failure": actual_failure,
            "fallback_selected": And(Not(selected), previous["fallback_selected"]),
            "fallback_labeled": And(Not(selected), previous["fallback_labeled"])}


naive_selected = And(previous["response_success"], available, no_fresh_hit)
naive = session.extend(
    "chapter 17: stale on any missing cache entry",
    [stale_allowance >= 0],
    connect(naive_selected, False, naive_selected),
).add_contract(
    ControllerContract(
        "A17: stale metadata and failure observation",
        lambda s: And(s["cache_actual_origin"] == s["cache_observed_origin"],
                      s["cache_actual_generation"] == s["cache_observed_generation"],
                      s["cache_actual_valid"] == s["cache_observed_valid"],
                      s["response_observed_c"] == s["response_actual_c"]),
        lambda s: Implies(
            s["stale_selected"],
            And(s["response_success"], Not(s["response_complete"]),
                s["stale_observed_failure"], s["cache_observed_valid"],
                s["cache_request_user"] == s["cache_entry_user"],
                s["cache_request_feature"] == s["cache_entry_feature"],
                s["cache_request_scope"] == s["cache_entry_scope"],
                s["cache_request_generation"] == s["cache_observed_generation"],
                s["cache_now"] - s["cache_observed_origin"] > s["cache_ttl"],
                s["cache_now"] - s["cache_observed_origin"] <=
                    s["cache_ttl"] + s["stale_allowance"],
                s["stale_labeled"], Not(s["stale_written_normal"]),
                s["stale_reported_origin"] == s["cache_observed_origin"],
                s["stale_reported_age"] == s["cache_now"] - s["cache_observed_origin"],
                s["stale_reason"] != 0)),
        lambda s: Implies(
            s["stale_selected"],
            And(s["stale_actual_failure"], s["cache_actual_valid"],
                s["cache_request_user"] == s["cache_entry_user"],
                s["cache_request_feature"] == s["cache_entry_feature"],
                s["cache_request_scope"] == s["cache_entry_scope"],
                s["cache_request_generation"] == s["cache_actual_generation"],
                s["cache_now"] - s["cache_actual_origin"] > s["cache_ttl"],
                s["cache_now"] - s["cache_actual_origin"] <=
                    s["cache_ttl"] + s["stale_allowance"],
                s["stale_labeled"], Not(s["stale_written_normal"]),
                s["stale_reported_origin"] == s["cache_actual_origin"])),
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
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat},
)
check_counterexample(
    "LS17-5: circuit-open unsent request triggers stale",
    [*naive.constraints, previous["response_c_cb_open"]],
    naive_selected,
    sat,
)
check_counterexample(
    "LS17-6: stale is written into the normal cache",
    naive.constraints,
    And(naive_selected, naive.state["stale_written_normal"]),
    sat,
)

selected = And(previous["response_success"], available, no_fresh_hit, observed_failure,
               previous["cache_request_user"] == previous["cache_entry_user"],
               previous["cache_request_feature"] == previous["cache_entry_feature"],
               previous["cache_request_scope"] == previous["cache_entry_scope"],
               previous["cache_request_generation"] == previous["cache_observed_generation"],
               previous["cache_observed_valid"],
               now - observed_origin > ttl,
               now - observed_origin <= ttl + stale_allowance)
session = naive.extend(
    "chapter 17: labeled stale only after observed failure",
    [],
    connect(selected, selected, False),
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
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": unsat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": unsat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": unsat,
     "A8: cancellation confirmation": unsat, "A9: deadline observation and estimate": unsat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": unsat,
     "A12: priority capacity observation": unsat, "A13: response result observation": unsat,
     "A14: fallback metadata and failure observation": unsat, "A15: cache metadata observation": unsat,
     "A16: layered origin observation": unsat, "A17: stale metadata and failure observation": unsat},
    {"A0: BFF pool capacity": unsat, "A1: CB feedback": unsat,
     "A2: admission budget": sat, "A3: quota observation": unsat,
     "A4: health evidence": sat, "A5: registration and readiness feedback": sat,
     "A6: retry replay safety": unsat, "A7: throttle feedback": sat,
     "A8: cancellation confirmation": sat, "A9: deadline observation and estimate": sat,
     "A10: permit accounting": unsat, "A11: hedge failure-domain observation": sat,
     "A12: priority capacity observation": sat, "A13: response result observation": sat,
     "A14: fallback metadata and failure observation": sat, "A15: cache metadata observation": sat,
     "A16: layered origin observation": sat, "A17: stale metadata and failure observation": sat},
)
contract = session.contracts[-1]
check_counterexample(
    "stale safety violation under accurate feedback and metadata",
    [*session.constraints, contract.assumption(session.state)],
    Not(contract.safety_constraint(session.state)),
    unsat,
)
check_counterexample(
    "circuit-open unsent request or normal refusal selects stale",
    [*session.constraints,
     Or(previous["response_c_cb_open"], previous["response_c_normal_refusal"])],
    selected,
    unsat,
)
check_counterexample(
    "stale is written to the normal cache",
    session.constraints,
    And(selected, session.state["stale_written_normal"]),
    unsat,
)
check_counterexample(
    "actual failure and bounded stale age can select stale",
    [*session.constraints, contract.assumption(session.state)],
    selected,
    sat,
    [now, origin, ttl, stale_allowance, previous["response_reason"]],
)
check_counterexample(
    "inaccurate origin permits stale beyond its allowance",
    session.constraints,
    And(selected, now - origin > ttl + stale_allowance),
    sat,
    [now, origin, observed_origin, ttl, stale_allowance],
)
```

| 問い | 結果と条件 |
| --- | --- |
| Cacheの値がないだけでStaleを選ぶとどうなるか | SAT。サービスCがCBにより未送信でも選べ、通常Cacheへ書き戻す実装も表せます。 |
| 障害と元時刻を確認すると常に安全か | SC17違反はSAT。元時刻や結果の観測が誤った場合です。A17の下では違反はUNSATです。 |
| CB未送信や正常なAdmission拒否だけでStaleを選ぶか | UNSAT。送信後のTimeoutと実行後失敗は別に扱います。 |
| Staleを通常Cacheへ書き戻すか | UNSAT。Staleとして表示し、通常値の更新とは分離します。 |
| 実障害時に許容期間内のStaleを使えるか | SAT。通常TTLを超えてからの期間が許容期間以内の例です。 |
| 第16章までの通常Cacheの契約はどうなるか | 通常hitの年齢条件と先行Guaranteeを再検査します。Staleは通常hitとは別の縮退経路です。 |

Staleの許容期間は、通常TTLを超えた後に追加で許す時間です。例えば通常TTLが60秒で許容期間が30秒なら、元取得から90秒までが上限です。時計・理由分類・認可と無効化の正確さは前提です。復旧を検知する再検証がいつ実行されるか、実装が実際に通常Cacheを書き換えないかは、この一回の判断では保証しません。

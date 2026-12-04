---
title: "6-2 合成・分析・検証 — 失敗を再試行するときの上限を決める"
---

:::message
STPAを使い、RetryがBFFの送信、サービスAの受付、CBの遮断にどう影響するかを分析します。

設計上の結論から読む場合は、第3節に進めます。[6-3 設計判断へ進む](./06-retry-decisions)
:::

## 1. 分析の目的と安全制約

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L6-1　再試行が処理能力を使い、ユーザーが結果を期限内に得られない。 | H6-1　元の要求と追加試行の合計が、BFFまたはサービスAの受付余力を超えている。 | SC6-1　入口で追加試行の予算と、送信する時刻を制御する。 |
| L6-2　一回の操作で、ユーザーが意図した以上の更新が確定する。 | H6-2　最初の処理が成功している状態で、同じ非冪等な更新を再実行する。 | SC6-2　冪等な操作か、サービスAが同じ操作として重複排除できる試行だけを再送する。 |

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
| 提供しない | 一時的な失敗から回復し、期限と予算に余裕がある要求へ再試行を許可しない。［L6-1につながる］ |
| 提供する | 同じ更新が確定済みの可能性があるのに、重複排除できない再試行を許可する。［H6-2］ |
| 早すぎる・遅すぎる・順序が違う | 複数の要求に同じ再送時刻を割り当て、同時に受付へ流入させる。［H6-1］ |
| 早く止めすぎる・長く適用しすぎる | 一回の許可は送信開始時に適用する。複数回の追加送信を許す期間は、残予算と元の期限で制限する。［H6-1］ |

## 4. Loss Scenario

1. LS6-1　クライアントは最初の試行とRetry一回でBFFを最大2回呼びます。BFFが毎回最大3試行できると、サービスAへは最大6試行になります。［H6-1 → L6-1］
2. LS6-2　同時に失敗した2件が同じ100 msのBackoffを使うと、2件とも同じ時刻に再送されます。受付余力を超えた再送が同じ時点に重なると、再び拒否が返ります。［H6-1 → L6-1］
3. LS6-3　更新が確定した後に応答が失われます。サービスAが同じ操作を識別できずに再送を受け付けると、ユーザーの操作が二重に確定します。［H6-2 → L6-2］

## 5. 試行数と再実行の前提をLeanで確かめる

```lean
namespace RetryBudget

def totalAttempts (clientAttempts bffAttempts : Nat) : Nat :=
  clientAttempts * bffAttempts

def allowedRetries (budget demanded : Nat) : Nat := min budget demanded

def retryTime (failedAt backoff offset : Nat) : Nat :=
  failedAt + backoff + offset

def mayReplay (idempotent sameKey deduplicates : Bool) : Bool :=
  idempotent || (sameKey && deduplicates)

theorem localRetryBoundsCanExceedGlobalBudget (clientLimit bffLimit clientDemand bffDemand globalLimit : Nat)
    (clientUsesLimit : clientLimit ≤ clientDemand) (bffUsesLimit : bffLimit ≤ bffDemand)
    (combinedExceeds : globalLimit < clientLimit * bffLimit) :
    let clientAttempts := min clientLimit clientDemand
    let bffAttempts := min bffLimit bffDemand
    clientAttempts ≤ clientLimit ∧ bffAttempts ≤ bffLimit ∧
      globalLimit < totalAttempts clientAttempts bffAttempts := by
  simp [totalAttempts, Nat.min_eq_left clientUsesLimit, Nat.min_eq_left bffUsesLimit, combinedExceeds]

theorem differentOffsetsSpreadAttempts (failedAt backoff first second : Nat) (different : first ≠ second) :
    retryTime failedAt backoff first ≠ retryTime failedAt backoff second := by
  simp [retryTime, different]

theorem replayNeedsDeduplication (sameKey : Bool) :
    mayReplay false sameKey false = false := by
  simp [mayReplay]

theorem withinBudget (budget demanded : Nat) : allowedRetries budget demanded ≤ budget :=
  Nat.min_le_left _ _

end RetryBudget
```

クライアントとBFFがそれぞれの試行数の上限を守っても、各クライアント試行がBFFの再試行を起動すれば、下流への総試行数は二つの上限の積になります。全体の予算と試行数を変数にして、局所上限を守ったまま全体の予算を超える条件を確かめました。同じ失敗時刻・Backoffに異なるJitterを加えれば、再送時刻は分かれます。重複排除の条件には、サービスAが同じ操作を見つけて記録済みの結果を返せることが含まれます。

## 前章までの制御を含めたLean検証

上流とBFFがそれぞれの試行上限を守っても、各試行がもう一方の試行を起動すると総数は積になります。前の試行から引き継いだ追加枠を同じ送信案に入れると、Retryと後続章のHedgingがともにその上限を使います。枠を配る側で、一度の試行を一度だけ消費として計上します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.independentRetryLayersMultiplyAttempts
#check Reliability.TrafficControl.planKeepsAttemptBudget
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

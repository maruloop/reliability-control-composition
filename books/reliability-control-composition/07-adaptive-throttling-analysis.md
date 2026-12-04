---
title: "7-2 合成・分析・検証 — 受付結果で次の送信量を選ぶ"
---

:::message
この節ではSTPAを使い、Adaptive ThrottlingとRate Limiter、Retryが送信量に与える影響を分析します。Leanで、観測の時点と予算を共有する条件を確かめます。

設計上の結論から読む場合は、第3節に進めます。[7-3 設計判断へ進む](./07-adaptive-throttling-decisions)
:::

## 1. 分析の目的を定める

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L7-1　処理可能な集約機能をユーザーが使えない。 | H7-1　受付可能なReplicaがあるとき、BFFがサービスAのすべての送信を抑えている。 | SC7-1　観測した拒否の範囲に合わせて流量を調整する。 |
| L7-2　受付済みの要求も遅れ、ユーザーが応答期限に達する。 | H7-2　新規試行とRetryを合わせた送信数が、対象範囲の上限を超えている。 | SC7-2　最初の送信と追加試行を合わせた予算の上限を守る。 |

## 2. 制御構造を描く

サービスAのRate Limiterは受付を決めます。BFFのAdaptive Throttlingは、受付・拒否の件数、観測期間、ReplicaまたはQuotaの範囲を受け取り、送信前に通す量を決めます。受付結果は過去の処理の観測なので、BFFが見積もる余力と現在の処理能力にはずれがあり得ます。Retryは追加試行を要求し、同じ送信入口で予算を使います。

## 3. 不適切な制御アクションを特定する

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Service A Rate Limiter | Replica別予算と共有Quota | 受付数・拒否理由 | サーバー側Admission |
| Adaptive Throttling | epoch、現在上限、増減幅 | 期間付き受付率・p99 | BFFの次回送信量 |
| Retry Controller | 元要求Budgetと試行数 | 一時失敗・理由付き503 | 追加試行 |
| BFF CB | サービスA全体の状態 | 分類済み完了結果 | 通常送信の遮断 |

| ガイドワード | 送信上限を更新・適用するアクション |
| --- | --- |
| 提供しない | 最初の呼び出しとRetryが合計で許容される量を超えるときに、上限を適用しない。［H7-2］ |
| 提供する | Replica 1だけの受付拒否を根拠に、余力のあるReplica 2にも送信停止を適用する。［H7-1］ |
| 早すぎる・遅すぎる・順序が違う | 現在の容量が減った後に以前の受付件数で上限を増やす。［H7-2］ |
| 早く止めすぎる・長く適用しすぎる | 新しい受付の観測が届いても、局所拒否を理由とした全体の制限を維持する。［H7-1］ |

## 4. Loss Scenarioを特定する

1. LS7-1　受付0件のReplica 1の結果をサービスA全体に適用すると、80件を受け付けたReplica 2への送信まで止まります。［H7-1 → L7-1］
2. LS7-2　以前の期間に100件を受け付けた結果が遅れて届きます。その間に使える予算が40件に減っていれば、以前の結果を使った増加は過剰になります。［H7-2 → L7-2］
3. LS7-3　新規要求70件を上限80件の入口に通した後、Retry 20件を別の入口で送ると、合計90件になります。［H7-2 → L7-2］

## 5. 予算を共有する条件をLeanで確かめる

```lean
namespace AdaptiveThrottling

def estimate (accepted multiplier divisor : Nat) : Nat := accepted * multiplier / divisor

def update (previous epoch feedbackEpoch accepted increase multiplier divisor : Nat) : Nat :=
  if feedbackEpoch = epoch then min (previous + increase) (estimate accepted multiplier divisor)
  else previous

def dispatched (limit firstAttempts retries : Nat) : Nat :=
  min limit (firstAttempts + retries)

theorem zeroObservationsGiveZeroEstimate (multiplier divisor : Nat) :
    estimate 0 multiplier divisor = 0 := by
  simp [estimate]

theorem staleFeedbackLeavesLimitUnchanged (previous epoch feedbackEpoch accepted increase multiplier divisor : Nat)
    (stale : feedbackEpoch ≠ epoch) :
    update previous epoch feedbackEpoch accepted increase multiplier divisor = previous := by
  simp [update, stale]

theorem freshFeedbackPermitsIncrease (previous epoch accepted increase multiplier divisor : Nat)
    (positiveIncrease : 0 < increase) (headroom : previous < estimate accepted multiplier divisor) :
    previous < update previous epoch epoch accepted increase multiplier divisor := by
  simp [update, Nat.lt_min, positiveIncrease, headroom]

theorem sharedLimit (limit firstAttempts retries : Nat) :
    dispatched limit firstAttempts retries ≤ limit :=
  Nat.min_le_left _ _

end AdaptiveThrottling
```

上の確認では、対象の範囲と期間を判定前に識別できることを仮定します。確認した性質は、古い期間からの更新を抑えることと、一つの入口を通る送信の上限です。応答の遅れに対してループがどう収束するかは、観測周期、需要変化、送信量の増減幅をモデルに加えて調べます。

## 前章までの制御を含めたLean検証

異なる受付周期の観測を受け取ったとき、最後に採用した上限を維持します。CBやLBに渡す送信案は、初回試行と追加試行を含めてこの上限で絞られます。前の上限が現在も適用できるかに応じて、再観測や保守的な上限が要ります。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.ignoresOldThrottleFeedback
#check Reliability.System.laterControllersRespectTrafficLimit
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

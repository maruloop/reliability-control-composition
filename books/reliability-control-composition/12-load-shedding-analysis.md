---
title: "12-2 合成・分析・検証 — 枯渇前の優先度別Admission"
---

:::message
Load Shedding、優先度別Admission、Retry、Adaptive ThrottlingをSTPAで合成します。サービスAの共有容量とクラス別の最低保証を変数にし、Leanで最低保証が成立する条件と、個別の受付では共有容量を超える条件を確認します。設計判断へ進む場合は[12-3 設計判断](./12-load-shedding-decisions)を開いてください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L12-1 | サービスAとサービスBを必要とする重要要求が利用できない。 | H12-1　通常クラスのSheddingが重要クラスの最低容量を奪う。 | SC12-1　共有容量100のうち重要60と通常20を最低保証する。 |
| L12-2 | 受付後の過負荷で必須処理が遅延する。 | H12-2　枯渇後に拒否し、Retryが流量を増やす。 | SC12-2　実行前にクラス別Admissionし、拒否理由をRetryから除外する。 |

## 2. 制御構造

Load SheddingはBFF入口でクラスを分類し、サービスAのAdmissionが共有容量を割り当てます。Retryは実行後の一時失敗だけを再試行し、Adaptive Throttlingはクラス別受付率、in-flight、DB遅延をFeedbackにします。サービスCは任意情報なので、重要要求のサービスA・サービスB処理を守るため先に省略できます。

## 3. UCA（4つのガイドワード）

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Load Shedding | 優先度・必須依存・残Capacity | 受付率・in-flight・拒否理由 | 実行前Admission |
| Service A Admission | 共有容量・予約枠 | 受付・処理完了 | サービスA受付 |
| Adaptive Throttling | クラス別上限・観測epoch | p99・DB遅延・拒否率 | 次回送信量 |
| BFF CB/Retry | OPEN状態・元要求Budget | 503理由・完了結果 | 通常送信と追加送信 |

### CA12-1　クラス別に受付する

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | 共有容量が枯渇する前に通常クラスを拒否せず、重要処理の枠を奪う。［H12-2］ |
| 提供する | 通常クラスへ全容量を貸し、重要60または通常20の最低保証を壊す。［H12-1］ |
| 早すぎる・遅すぎる・順序が違う | DB遅延やin-flightを観測する前に拒否し、枯渇後にだけSheddingする。［H12-2］ |
| 早く止めすぎる・長く適用しすぎる | 一時的な圧力で重要クラスまで止める、または回復後も通常を拒否する。［H12-1］ |

### CA12-2　RetryとAdaptive Throttlingを調整する

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | 実行後の一時失敗を抑えず、過負荷を継続させる。［H12-2］ |
| 提供する | Admission拒否をRetryし、Adaptive Throttlingも同じ拒否を失敗として送信量を誤調整する。［H12-2］ |
| 早すぎる・遅すぎる・順序が違う | 受付結果より先にRetryを開始する、または回復後も流量を戻さない。［H12-1、H12-2］ |
| 早く止めすぎる・長く適用しすぎる | 重要クラスの流量まで止める、または共有Budgetを使い切る。［H12-1］ |

## 4. Loss Scenario

1. LS12-1　サービスAの容量100に通常クラスが先に到着し、Admissionが共有余力まで貸し出す。重要クラスが到着した時点で最低60を確保できず、サービスAとサービスBを必要とする集約要求が拒否される。［CA12-1 → H12-1 → L12-1］
2. LS12-2　重要60と通常20を予約せず、DB遅延が見えてから初めてSheddingを始める。受付済み処理が枠を使い切り、サービスAの応答遅延がBFFの共有枠へ波及する。［CA12-1 → H12-2 → L12-2］
3. LS12-3　通常クラスへの理由付き503をRetryが実行後失敗と分類する。Retryが到着率をさらに増やし、Adaptive Throttlingはサービス全体の拒否率だけを見て重要クラスまで絞る。［CA12-2 → H12-1、H12-2 → L12-1］
4. LS12-4　サービスCの任意情報を重要要求と同じAdmission枠で処理し、Cの遅延がサービスAとサービスBの必須応答を待たせる。［CA12-1 → H12-2 → L12-1］

## 5. Leanで確認した範囲

```lean
namespace Chapter12

def admit (sharedCapacity critical normal : Nat) : Bool :=
  decide (critical ≤ sharedCapacity ∧ normal ≤ sharedCapacity - critical)

theorem minimumsFit (sharedCapacity criticalMin normalMin : Nat)
    (fits : criticalMin + normalMin ≤ sharedCapacity) :
    admit sharedCapacity criticalMin normalMin = true := by
  have criticalFits : criticalMin ≤ sharedCapacity := by omega
  have normalFits : normalMin ≤ sharedCapacity - criticalMin := by omega
  simp [admit, criticalFits, normalFits]

theorem separateAdmissionCanExceedCapacity (sharedCapacity critical normal : Nat)
    (criticalFits : critical ≤ sharedCapacity) (normalFits : normal ≤ sharedCapacity)
    (combinedExceeds : sharedCapacity < critical + normal) :
    admit sharedCapacity critical 0 = true ∧ admit sharedCapacity 0 normal = true ∧
      admit sharedCapacity critical normal = false := by
  have normalExceedsRemainder : sharedCapacity - critical < normal := by omega
  simp [admit, criticalFits, normalFits, Nat.not_le_of_gt normalExceedsRemainder]

end Chapter12
```

各クラスの最低保証が共有容量内に収まれば、同時に確保できます。各クラスが単独で受付可能でも、合計が共有容量を超える場合、共有の残り枠を確認する制御は同時受付を拒否します。このモデルは一度の受付判断を扱います。

## 前章までの制御を含めたLean検証

現在の受付済み処理と、別クラスがまだ使っていない予約枠が共有上限内に収まっているとします。その時点で受付と予算を更新すれば、新しい送信を数えても別クラスの予約枠を使い切りません。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.protectsOtherPriorities
#check Reliability.System.retainsConcurrencyAndPriority
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

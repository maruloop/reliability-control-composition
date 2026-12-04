---
title: "11-2 合成・分析・検証 — 末尾遅延と追加試行を制約する"
---

:::message
この節では、Hedged Requests、Retry、CancellationをSTPAで合成し、サービスAの別Replicaへの追加試行がBFFと共有資源へ与える影響を分析します。Leanでは、1要求あたりの追加試行数と、Cancellationが届かない場合の重複作業上限を小さなモデルで確認します。設計判断へ進む場合は[11-3 設計判断](./11-hedged-requests-decisions)を開いてください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L11-1 | サービスAとサービスBを必要とする要求がDeadline内に完了しない。 | H11-1　末尾遅延が共有枠を占有し、追加試行も同じ資源を使う。 | SC11-1　Hedgeは残り時間と共有Budgetの範囲でだけ実行する。 |
| L11-2 | 読み取り以外の操作が二重に適用される。 | H11-2　Cancellation前に一次処理が継続し、Hedgeが副作用を重ねる。 | SC11-2　読み取りまたは明示的冪等性のある操作だけを対象にする。 |

## 2. 制御構造

制御器はHedged Requests、制御対象はBFFの送信、サービスAのAdmission、共有スレッド・接続・DB枠である。Feedbackは成功、失敗、拒否理由、処理時間、Cancellation。Process Modelの推定と実際の処理継続・遅延応答は別状態である。

## 3. UCA（4つのガイドワード）

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Hedge Controller | 一次経過時間・追加Budget・冪等性 | 応答・Cancellation | 別Replicaへの追加送信 |
| Retry Controller | 元要求の残試行数 | 失敗理由・Deadline | Retry送信 |
| Service A Admission | Replica in-flight・共有DB枠 | 受付・完了 | 実行前拒否 |
| BFF CB | サービスA状態・試行枠 | 完了結果・503理由 | 通常送信遮断 |

### CA11-1　別ReplicaへHedgeを送る

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | 末尾遅延でDeadlineに間に合わず、別Replicaに余力と共有BudgetがあるのにHedgeを送らない。［H11-1］ |
| 提供する | 一次試行が成功済み、または読み取り・冪等性がない操作へHedgeを送る。［H11-2］ |
| 早すぎる・遅すぎる・順序が違う | 300msより前に重複を開始する、または残りDeadlineがない後に送る。［H11-1］ |
| 早く止めすぎる・長く適用しすぎる | Hedge成功後も一次試行を止めない、またはBudgetを超えて追加試行を続ける。［H11-1、H11-2］ |

### CA11-2　一次試行をCancellationする

| ガイドワード | UCAと対応するHazard |
| --- | --- |
| 提供しない | Hedge成功後も一次試行を放置し、共有枠を保持する。［H11-1］ |
| 提供する | 先着応答を確認する前に一次試行を取消し、唯一の成功を失う。［H11-1］ |
| 早すぎる・遅すぎる・順序が違う | 応答採用前に取消す、または採用後も取消しを送らない。［H11-1］ |
| 早く止めすぎる・長く適用しすぎる | 必須処理まで取り消す、または取消し未達を無期限に待つ。［H11-2］ |

## 4. Loss Scenario

1. LS11-1　サービスAのReplica 1が300msを超えて未完了になる。BFFは残りDeadlineと追加試行Budgetを確認し、Replica 2へHedgeを送る。Replica 2が成功してもCancellationがReplica 1へ届かず、2つの読み取りがDB枠を保持し続ける。［CA11-1、CA11-2 → H11-1 → L11-1］
2. LS11-2　Retry ControllerとHedge Controllerが別々に「残り1回」を持つ。一次試行の遅延、Retry、RetryからのHedgeが同時に走り、1要求の共有Budgetを超える。［CA11-1 → H11-1 → L11-1］
3. LS11-3　サービスAの読み取りに対する正常なAdmission拒否を一時障害と分類し、BFFが拒否をRetryする。追加試行が同じAdmissionへ集中し、サービスBの必須呼び出し用共有枠を奪う。［CA11-1 → H11-1 → L11-1］
4. LS11-4　副作用のある更新を読み取りと同じ設定でHedgeする。一次更新がCancellation前にコミットし、Replica 2の同じ更新もコミットして二重適用になる。［CA11-1、CA11-2 → H11-2 → L11-2］

## 5. Leanで確認した範囲

```lean
namespace Chapter11

def maxAttempts (primary retries hedges : Nat) : Nat := primary + retries + hedges

def sharedAttempts (primary extraBudget retries hedges : Nat) : Nat :=
  primary + min extraBudget (retries + hedges)

theorem independentBudgetsCanOverlap (primary budget : Nat) (positive : 0 < budget) :
    primary + budget < maxAttempts primary budget budget := by
  simp [maxAttempts, positive]

theorem sharedBudgetBoundsWork (primary budget retries hedges : Nat) :
    sharedAttempts primary budget retries hedges ≤ primary + budget := by
  exact Nat.add_le_add_left (Nat.min_le_left _ _) _

end Chapter11
```

RetryとHedgingがそれぞれ追加試行の上限を使うと、両方を合わせた試行数は追加枠を超えます。追加枠を共有し、両方の試行開始前に取得する場合、先行試行がすべて残っていても、その合計は一次試行数と共有枠の和以下です。実際に同時実行される時間は、Cancellationの到達と処理完了に依存します。

## 前章までの制御を含めたLean検証

Replicaを選び直して追加試行を要求しても、既に確保した期限・同時実行上限は増えません。RetryとHedgeは同じ追加の試行枠を消費します。送信前に元の試行先と別の障害の範囲を観測できることが、Hedgeの候補選択の前提です。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.afterHedgingLimit
#check Reliability.TrafficControl.planKeepsAttemptBudget
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

---
title: "28-2 合成・分析・検証 — SLOと残余リスクをつなぐ"
---

:::message
STPAのLossと安全制約を、SLO、Error Budget、費用、責務分担の判断へ接続します。Leanでは、許容失敗数をError Budgetとして表す小さな算術条件だけを確認します。設計判断は[28-3 設計判断](./28-risk-acceptance-decisions)へ進んでください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L28-1 | 重要機能のSLO違反を繰り返す。 | H28-1　Error Budgetを超える変更を続ける。 | SC28-1　変更速度と信頼性をBudget内で判断する。 |
| L28-2 | 過剰な制御で価値ある機能を止める。 | H28-2　残余リスクと対策費を比較しない。 | SC28-2　受容条件、責任者、再評価時点を記録する。 |

## 2. 制御構造

SLOの制御主体は自律的なAdmission器ではなく、ユーザー影響を観測するプロダクト責任者と、技術指標を報告するSREです。変更承認者がError Budgetの消費を見て、追加容量、機能縮退、変更停止のいずれかを選びます。

SLO Controllerはユーザー機能の成功率を観測し、変更の許可・停止を作用する。サービス制御器はCB、Rate Limiter、Autoscalerを動かす。事業者がLossの重みを決め、SREが技術制約と実績を報告する。Error BudgetはCBの直接入力ではないが、運用変更の制御入力になる。

## 3. UCA（4ガイドワード）

### CA28-1　プロダクト責任者がSLOとError Budgetを設定する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 必須機能のLossをSLOへ反映しない。 | H28-1 |
| 提供する | 平均値でサービスA必須機能の失敗を隠す。 | H28-1 |
| 早すぎる・遅すぎる・順序が違う | ユーザー影響や費用を確認せずBudgetを決める。 | H28-1、H28-2 |
| 早く止めすぎる・長く適用しすぎる | 一時違反で変更を止め続ける、またはBudget超過後も許可する。 | H28-1 |

### CA28-2　変更承認者が残余リスクを受容する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 必要な改善まで費用だけで却下する。 | H28-2 |
| 提供する | 発生条件・所有者・期限なしで受容する。 | H28-2 |
| 早すぎる・遅すぎる・順序が違う | 計測や復旧条件より先に受容を決める。 | H28-2 |
| 早く止めすぎる・長く適用しすぎる | 暫定受容を恒久化する。 | H28-2 |



## 4. Loss ScenarioとLean

LS28-1　機能全体のSLOだけを見て、サービスA必須の失敗を平均化する。［CA28-1提供する／機能別観測欠落 → H28-1 → L28-1］
LS28-2　CBの理由分類を改善する計測費が高いとして、正常拒否と障害を区別せず過剰遮断を受容する。［CA28-2提供する／費用とLossの比較欠落 → H28-2 → L28-2］
LS28-3　DB Hotspotを防ぐ追加容量の費用と停止損失を比較せず、暫定のRate Limitを恒久化する。［CA28-2早く止めすぎる・長く適用しすぎる／再評価欠落 → H28-2 → L28-2］

```lean
namespace ErrorBudget

def within (budget failures : Nat) : Bool := decide (failures ≤ budget)

theorem withinBudget (budget failures : Nat) (fits : failures ≤ budget) :
    within budget failures = true := by
  simp [within, fits]

theorem separateAllocationsCanExceedBudget (budget first second : Nat)
    (firstFits : first ≤ budget) (secondFits : second ≤ budget)
    (combinedExceeds : budget < first + second) :
    within budget first = true ∧ within budget second = true ∧
      within budget (first + second) = false := by
  simp [within, firstFits, secondFits, Nat.not_le_of_gt combinedExceeds]

end ErrorBudget
```

失敗を重複なく数えて合計する場合、二つの制御がそれぞれ全体のBudget内に収まっても、合計がBudgetを超え得ることを確認しました。失敗の数え方や期間は対象のSLOで定めます。

## 前章までの制御を含めたLean検証

同じ期間と単位で、既に使ったError Budgetと予約済みの額を先に引きます。見積もった追加の損失まで収まり、実際の損失がその見積もり以下なら、採用判断で置いた予算を守れます。見積もりの上限や事業上の受容条件は、運用とレビューで確かめます。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.DesignReview.riskEstimateRequiresAnUpperBound
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

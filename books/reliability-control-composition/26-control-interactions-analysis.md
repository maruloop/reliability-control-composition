---
title: "26-2 合成・分析・検証 — 相互作用を五つの観点で読む"
---

:::message
STPAで、先行章のUCAを観測の意味・範囲・時点・資源・責務に分類します。Leanでは、同じ観測値に異なる安全行動が必要なら、観測だけでは安全な方針を定められないことを確認します。設計判断は[26-3 設計判断](./26-control-interactions-decisions)へ進んでください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L26-1 | 提供可能な機能を不要に停止する。 | H26-1　異なる状態が同じ失敗率に写る。 | SC26-1　制御目的に必要な理由と範囲を観測する。 |
| L26-2 | 共有資源が枯渇する。 | H26-2　複数制御が同時に流量を増やす。 | SC26-2　資源の上限と作用順を合成後にも守る。 |

## 2. 制御構造

分類の対象は自律制御器だけではありません。設計者は契約を定義し、運用者は変更を承認し、サービス所有者は理由コードを公開します。各Actionに観測者、作用者、共有資源、適用時点を記録します。

CBはサービスAへの送信を、Rate Limiterは受付を、LBはReplica選択を、AutoscalerはReplica数を、Probeは候補・再起動を制御する。各制御器は異なるProcess Modelを持ち、結果が次のフィードバックになる。観測の意味はサービスA、範囲はLB/CB、時点はAutoscaler、共有資源はDB、責務はProbeが主な境界である。

## 3. UCA（4ガイドワード）

### CA26-1　設計者が相互作用分類を公開する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 作用範囲や観測者を記録せず、レビューが局所仕様だけを見る。 | H26-1 |
| 提供する | 正常拒否を障害と分類する境界を公開する。 | H26-1 |
| 早すぎる・遅すぎる・順序が違う | 実測や所有者確認前に分類を確定する。 | H26-1、H26-2 |
| 早く止めすぎる・長く適用しすぎる | 一時的なレビュー判断を恒久制約として残す。 | H26-2 |

### CA26-2　運用者が変更を承認する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 共有DBやRetry Budgetの影響を確認せず変更する。 | H26-2 |
| 提供する | 別制御器の観測を変える変更を単独で承認する。 | H26-1、H26-2 |
| 早すぎる・遅すぎる・順序が違う | 仮定違反やRollback条件の前に承認する。 | H26-2 |
| 早く止めすぎる・長く適用しすぎる | 暫定の保守設定を解除せず、提供可能機能を止める。 | H26-1 |




## 4. Loss ScenarioとLean

LS26-1　正常な `503` と実障害が同じ失敗率60%になる。CBだけでは、blockとallowの必要状態を分けられない。［CA26-1提供する／意味の分類欠落 → H26-1 → L26-1］
LS26-2　CB遮断後の低流量をAutoscalerが観測し、Scale In後に遮断解除する。［CA26-2提供する／時点と共有資源のレビュー欠落 → H26-2 → L26-2］
LS26-3　ReadinessとLivenessを同じ健全性として扱い、依存障害で全Replicaを除外し再起動する。［CA26-1提供しない／責務の分類欠落 → H26-1、H26-2 → L26-1］

```lean
namespace InteractionClassification

inductive Action where | block | allow

theorem noObservationOnlyPolicy {Observation : Type} (choose : Observation → Action)
    (fault refusal : Observation) (sameObservation : fault = refusal) :
    ¬ (choose fault = .block ∧ choose refusal = .allow) := by
  intro ⟨blocks, allows⟩
  rw [sameObservation] at blocks
  cases blocks.symm.trans allows

end InteractionClassification
```

観測が同じで必要な行動が異なるとき、同じ入力に一つの判断を返す方針で両方の要求を満たせないことを、観測の型を変数にして示しました。第2章では、正常な受付拒否と受付後の処理失敗にこの形を当てはめています。

## 前章までの制御を含めたLean検証

初期のCBから見える観測が同じなら、観測だけから一方で許可し、もう一方で遮断することはできません。この命題は、第2章で使った正常な受付拒否と処理後の失敗の投影に直接適用します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.DesignReview.oneObservationCannotChooseBothActions
#check Reliability.RateLimit.sameStatuses
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

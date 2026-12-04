---
title: "29-2 合成・分析・検証 — 仮定を信号で確かめる"
---

:::message
STPAで、制御器のProcess Modelと本番の実状態のずれをLoss Scenarioとして整理します。Leanでは、観測された信号が契約を満たすときだけ仮定を採用する型付きレコードを確認します。設計判断は[29-3 設計判断](./29-observability-decisions)へ進んでください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L29-1 | 誤った観測で制御を続ける。 | H29-1　Offered load、拒否、Cache missが欠損・遅延する。 | SC29-1　判断に使う信号の鮮度・完全性を測る。 |
| L29-2 | 仮定違反を見逃して設計を維持する。 | H29-2　Process Modelと実状態の差を再評価しない。 | SC29-2　仮定違反に所有者、通知、停止または再検証を結び付ける。 |

## 2. 制御構造

| 観測者 | Process Model | Feedback | 作用者 |
| --- | --- | --- | --- |
| BFF | Offered loadが需要を表す | 入口RPS・Deadline | Autoscaler設計者 |
| サービスA | 拒否理由が分類可能 | admitted/rejected | CB運用者 |
| SRE | 信号がfreshで欠損しない | 鮮度・欠損率 | 設計レビュー責任者 |

BFF入口はOffered load、サービスAは受付結果、ReplicaはCache、DBは遅延を観測する。Telemetry Collectorは信号を集約し、SREはProcess Modelと照合する。CBやAutoscalerが作用する一方、設計再評価の作用者は担当チームと変更承認者である。

## 3. UCA（4ガイドワード）

### CA29-1　SREが観測契約を公開する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Offered loadや拒否理由の欠損を検出しない。 | H29-1 |
| 提供する | 世代・範囲の違う値を同じ信号として公開する。 | H29-1、H29-2 |
| 早すぎる・遅すぎる・順序が違う | 集計・鮮度確認前に制御判断へ渡す。 | H29-1 |
| 早く止めすぎる・長く適用しすぎる | 一時欠損で観測を止め、古い値を使い続ける。 | H29-2 |

### CA29-2　設計責任者が仮定を再評価する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 仮定違反の信号を見ても設計を変更しない。 | H29-2 |
| 提供する | 欠損や誤警報だけで大規模変更を決める。 | H29-2 |
| 早すぎる・遅すぎる・順序が違う | 信号の品質確認前、または障害後に再評価する。 | H29-1、H29-2 |
| 早く止めすぎる・長く適用しすぎる | 暫定保守設定を復元しない。 | H29-2 |



## 4. Loss ScenarioとLean

LS29-1　CB前の需要計測が欠損し、AutoscalerがサービスAの低流量を需要低下と解釈する。［CA29-1提供しない／欠損通知欠落 → H29-1 → L29-1］
LS29-2　Cache missがReplica単位でしか記録されず、DB Hot Partitionの実負荷を平均値が隠す。［CA29-1提供する／範囲の観測欠落 → H29-1 → L29-2］
LS29-3　新旧Replicaの理由コードを同じラベルに集約し、契約違反を観測できない。［CA29-2提供しない／世代差の再評価欠落 → H29-2 → L29-2］

```lean
namespace TelemetryContract

structure Signal where
  value : Nat
  source : Nat
  observedAt : Nat

def usable (s : Signal) (expectedSource now maxAge : Nat) : Bool :=
  decide (s.source = expectedSource ∧ s.observedAt ≤ now ∧ now ≤ s.observedAt + maxAge)

theorem usableRequiresMatchingSourceAndFreshness (s : Signal) (expectedSource now maxAge : Nat) :
    usable s expectedSource now maxAge = true ↔
      s.source = expectedSource ∧ s.observedAt ≤ now ∧ now ≤ s.observedAt + maxAge := by
  simp [usable]

end TelemetryContract
```

観測元が一致し、判定時点から見た観測の経過時間が許容範囲に収まることを、信号を採用する条件にしました。観測時刻と判定時刻を比較できることを仮定しています。

## 前章までの制御を含めたLean検証

フィードバックには共有資源の識別子、集計周期、観測時刻を付けます。対象または有効期間を確認できなければ、このフィードバックから共有枠を使う新規送信を許可しません。使える観測が届いたときは、モデルの実際の送信を報告された残予算内に絞ります。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.DesignReview.staleQuotaDoesNotAuthorizeSend
#check Reliability.DesignReview.validQuotaBoundsDispatch
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

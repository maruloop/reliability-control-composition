---
title: "24-2 合成・分析・検証 — DrainとRetryの境界"
---

:::message
Scale In、LB、Connection Draining、BFFのRetryをSTPAで合成します。LeanではDrain期限内の処理だけを完了扱いにする状態条件を確認します。設計判断は[24-3 設計判断](./24-connection-draining-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L24-1 | 実行中処理が切断され、ユーザーが失敗する。 | H24-1　Drain中に新規受付または即時切断を行う。 | SC24-1　新規受付を止め、期限内の処理を完了させる。 |
| L24-2 | 切断を通常障害と誤認しRetryが負荷を増やす。 | H24-2　停止理由を失敗理由から区別しない。 | SC24-2　Draining理由と残りDeadlineを伝える。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Autoscaler | Replicaを減らしても処理が残る | in-flight数 | Drain開始 |
| LB | 除外後は新規送信しない | Endpoint状態 | 候補から除外 |
| Replica | 処理が期限内に終わる | Deadline・Cancellation | 完了・取消し・終了 |

BFFは停止理由を観測し、通常障害と区別してRetryの有無を決めます。

AutoscalerがDrainを開始し、LBは候補から外す。Replicaはin-flight処理を追跡し、BFFは応答理由に応じてRetryを選ぶ。Endpoint情報の遅れは新規送信をDrain中へ戻す。Process Modelの「候補外」と「接続終了」は別時刻である。

## 3. UCAとLoss Scenario

### CA24-1　新規送信を止める

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Drain中Replicaへ新規要求を送り続ける。 | H24-1 |
| 提供する | 既存のサービスA・サービスB処理まで即時切断する。 | H24-1、H24-2 |
| 早すぎる・遅すぎる・順序が違う | LB除外前に接続を閉じる、または除外後もEndpointを使う。 | H24-1 |
| 早く止めすぎる・長く適用しすぎる | 必須処理を早期終了、または停止を無期限に待つ。 | H24-1、H24-2 |

### CA24-2　Retryを開始する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Deadline内で救える一時的停止を再試行しない。 | H24-2 |
| 提供する | Drain理由を障害と誤認して重複処理を始める。 | H24-2 |
| 早すぎる・遅すぎる・順序が違う | Cancellation確認前、またはDeadline後に再送する。 | H24-2 |
| 早く止めすぎる・長く適用しすぎる | Retry Budgetを使い切る、または停止後も再送する。 | H24-2 |



LS24-1　LBの除外が遅れ、Drain中Replicaが新規要求を受け、接続を閉じてBFFのRetryを誘発する。［CA24-1提供しない／Endpoint観測の遅延 → H24-1、H24-2 → L24-1、L24-2］
LS24-2　期限を超えた処理が下流で続き、BFFが再送して二重のDB処理を作る。［CA24-2提供する／停止理由とCancellation状態の欠落 → H24-2 → L24-2］

## 4. Leanで確認した範囲

```lean
namespace Draining

def completes (elapsed grace : Nat) : Bool := decide (elapsed ≤ grace)

theorem inFlightWorkCanOutlastLocalDeadline (elapsed grace : Nat) (late : grace < elapsed) :
    completes elapsed grace = false := by
  simp [completes, Nat.not_le_of_gt late]

theorem observedCompletionFitsGrace (elapsed grace : Nat) (within : elapsed ≤ grace) :
    completes elapsed grace = true := by
  simp [completes, within]

end Draining
```

期限比較だけを確認した。キャンセルが下流へ届くこと、処理が冪等であること、実時間の単位はモデル外である。

## 前章までの制御を含めたLean検証

LBの候補から新規の送信を外しても、既に受け付けた処理は残ります。残作業があり猶予が残っていれば完了を待ち、猶予を過ぎれば停止を指示します。指示の完了と処理枠の解放は第8・10章の条件を使います。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ReplicaLifecycle.excludesDrainingReplica
#check Reliability.ReplicaLifecycle.allowsExistingWorkUntilGraceEnds
#check Reliability.ReplicaLifecycle.afterGraceCancelsRemainingWork
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

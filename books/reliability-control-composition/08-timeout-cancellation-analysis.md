---
title: "8-2 合成・分析・検証 — Cancellationの到達と重複Retry"
---

:::message
STPAでBFFのTimeout、Cancellation request、サービスAのapplicationとconfirmation、Retryを合成します。Leanで待機終了と実処理終了が別状態なら、直後のRetryが重なる条件を確認します。[8-3 設計判断](./08-timeout-cancellation-decisions)へ進んでください。
:::

## Loss、Hazard、安全制約

L8-1はサービスAとサービスBの情報を期限内に得られないこと、L8-2は遅い処理がサービスAの容量を枯渇させることです。H8-1はBFFがTimeout後に処理終了と誤認する状態、H8-2はRetryと旧処理が重なる状態です。SC8-1は待機終了と実処理終了を別イベントにする、SC8-2はCancellation confirmation前のRetry数を制限する、SC8-3はAdmission拒否を実行失敗に分類しない、です。

## 制御構造とUCA

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| BFF Timeout | 待機中・期限・返却状態 | 経過時間と応答 | BFFの待機終了 |
| Cancellation Controller | Request ID・送信済み・確認済み | Cancellation確認 | 同一要求の中止要求 |
| Service A worker | 実行中・終了済み | 完了通知・Admission | サーバー処理終了 |
| Retry Controller | 元要求・残Budget・確認状態 | Timeout、完了、503理由 | 追加送信 |

| 制御アクション | 提供しない | 提供する | 早すぎる・遅すぎる・順序が違う | 早く止めすぎる・長く適用しすぎる |
|---|---|---|---|---|
| BFFがTimeoutする | 共有枠を待機が占有し、サービスB必須の要求も遅れます。［H8-2］ | 必須情報を得る前に失敗として返し、L8-1になります。［H8-1］ | 返却期限後まで待つ、または予算前に閉じます。［H8-1］ | 短い一時遅延で全要求を打ち切り続けます。［H8-1］ |
| BFFがCancellationを送る | サービスAの実処理が残り、H8-2になります。［H8-2］ | 別Request IDへ送ると正常処理を停止します。［H8-1］ | workerへ届く前にRetryを開始します。［H8-2］ | confirmation後も取消状態を保持します。［H8-1］ |
| Retryを開始する | 一時的失敗を吸収できずL8-1になります。 | confirmation前に開始すると旧処理と重なります。［H8-2］ | 元DeadlineまたはBackoff前に再送します。［H8-2］ | Budget消費後も再送を続けます。［H8-2］ |

## Loss Scenario

LS8-1ではBFFが100 msでTimeoutし、Cancellation requestがサービスAのworkerへ届かない。BFFはスロットを解放してRetryを送り、旧処理と新処理が同じKeyを更新する。LS8-2ではrequestは届くがapplicationがキャンセルフラグを確認せず、confirmationが返らない。LS8-3ではTimeoutを5xxとしてCBへ渡し、健全なサービスAを遮断する。LS8-4ではRetryが先行処理のconfirmationを待たず、サービスAのin-flight上限を超える。

```lean
namespace Chapter08

def overlap (running retryAllowed : Bool) : Bool := running && retryAllowed

def retryAfterConfirmation (timedOut confirmed : Bool) : Bool := timedOut && confirmed

theorem localTimeoutAllowsOverlap (running timedOut : Bool)
    (stillRunning : running = true) (callerTimedOut : timedOut = true) :
    overlap running timedOut = true := by
  simp [overlap, stillRunning, callerTimedOut]

theorem confirmationPreventsOverlap (running timedOut confirmed : Bool)
    (validConfirmation : confirmed = true → running = false) :
    overlap running (retryAfterConfirmation timedOut confirmed) = false := by
  cases confirmed
  · simp [overlap, retryAfterConfirmation]
  · simp [overlap, validConfirmation rfl]

end Chapter08
```

タイムアウトが確定していてもサービスAで処理が続いていれば、BFFがすぐRetryすると処理が重なります。サービスAから届いた確認が実際の終了を示すと仮定し、その確認を受けてからRetryする方針では重ならないことを確かめました。Cancellationの配送遅延と分散ロックはモデル外で、実装では到達率と終了時刻を測ります。

## 前章までの制御を含めたLean検証

サービスAからの完了確認が同じ試行を指し、実処理の終了を表すと仮定します。処理が続いている間は同じ処理のRetryを許可できません。この試行条件は、その後にキャッシュやReplicaの制御を追加しても適用されます。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.pendingExecutionRejectsRetryWhenFeedbackIsSound
#check Reliability.System.laterControllersRequireRetryConfirmation
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

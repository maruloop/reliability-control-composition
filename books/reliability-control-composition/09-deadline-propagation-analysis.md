---
title: "9-2 合成・分析・検証 — 未送信を障害観測にしない"
---

:::message
STPAでDeadline Propagation、Deadline-aware Execution、CBのprobeを合成します。Leanで残り時間不足なら送信しない、かつ未送信を依存先failureに数えない条件を確認します。[9-3 設計判断](./09-deadline-propagation-decisions)へ進んでください。
:::

## Loss、Hazard、安全制約

L9-1は必須情報を期限内に返せないこと、L9-2は短い期限のTimeoutを依存先障害と誤認してCBを開くことです。H9-1は残り時間を超えるRPCを開始する状態、H9-2は未送信をfailureに数える状態です。SC9-1は下流期限を上流期限と返却予約以内にする、SC9-2は未送信を未観測として記録する、SC9-3はprobe slotを十分な期限の試行に限定する、です。

## UCA（4つのガイドワード）

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| BFF Deadline Controller | 受信期限・経過時間・返却予約 | 時計と下流推定時間 | 下流Deadline値 |
| Deadline-aware Executor | 必須性・残時間・未送信理由 | 送信完了・未送信 | RPC開始または省略 |
| CB Probe Selector | 試行期限とProbe状態 | 十分な期限の完了結果 | HALF_OPEN試行 |
| Service A Admission | 残時間・処理予算 | 受付・Timeout理由 | 実行前拒否 |

| 制御アクション | 提供しない | 提供する | 早すぎる・遅すぎる・順序が違う | 早く止めすぎる・長く適用しすぎる |
|---|---|---|---|---|
| 下流へDeadlineを渡す | サービスAとサービスBが期限後まで処理しH9-1になります。 | 過去時刻や延長した期限を渡し、必須RPCを誤って拒否します。［H9-1］ | 経過時間を引く前に伝播します。［H9-1］ | 期限を延長し続け、失効後も処理します。［H9-1］ |
| RPCを開始する | 必須情報を未送信にしてL9-1になります。 | 残時間不足のサービスCを送信し、返却予約を奪います。［H9-1］ | 予約を確保する前に開始します。［H9-1］ | Deadline失効後にRetryを続けます。［H9-1］ |
| CB probeへ試行を割り当てる | 復旧観測の機会を失います。［L9-1］ | 短期限要求をprobeへ入れ、健全なサービスAをOPENと判定します。［H9-2］ | Deadline確認より先にprobe枠を消費します。［H9-2］ | 失効したprobeを長く観測窓へ残します。［H9-2］ |

## Loss Scenario

LS9-1ではBFF内部遅延で残り50 msなのに、サービスCへ200 msのRPCを開始し、必須Bの返却予約を奪う。LS9-2では残り時間不足でサービスCを未送信にしたのに、CBが未送信をfailureとしてprobe失敗に数える。LS9-3では短いDeadlineのユーザー要求をHALF_OPEN probeへ割り当て、健全なサービスAを復旧失敗と判定する。

```lean
namespace Chapter09

def canSend (remaining cost reserve : Nat) : Bool := decide (cost + reserve ≤ remaining)

def countsAsFailure (sent failed : Bool) : Bool := sent && failed

theorem staleDeadlineCanPermitLateExecution (oldRemaining actualRemaining cost reserve : Nat)
    (fitsOldView : cost + reserve ≤ oldRemaining)
    (missesCurrentWindow : actualRemaining < cost + reserve) :
    canSend oldRemaining cost reserve = true ∧ canSend actualRemaining cost reserve = false := by
  simp [canSend, fitsOldView, Nat.not_le_of_gt missesCurrentWindow]

theorem unsentDoesNotCount (failed : Bool) :
    countsAsFailure false failed = false := rfl

end Chapter09
```

時刻同期、推定誤差、通信遅延は境界条件です。実装では未送信理由と短期限Timeoutを別メトリクスにします。

## 前章までの制御を含めたLean検証

以前の残り時間なら予算に収まる要求が、現在の残り時間では送信できない場合があります。見積もった処理時間と返却用の時間をその判断時の予算に含めると、不足時は最終構成でも通常送信が始まりません。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.staleDeadlineCanAllowUnsafeSend
#check Reliability.System.deadlineStillStopsNewSend
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

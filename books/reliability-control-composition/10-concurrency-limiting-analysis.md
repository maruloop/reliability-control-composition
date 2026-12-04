---
title: "10-2 合成・分析・検証 — permitの二重計上と解放順序"
---

:::message
STPAでBFFとサービスAのbulkhead、Deadline、Cancellationを合成します。Leanで下位permit数が上限を超えず、release後に再利用できる条件を確認します。[10-3 設計判断](./10-concurrency-limiting-decisions)へ進んでください。
:::

## Loss、Hazard、安全制約

L10-1はサービスAの過負荷で必須情報が遅れること、L10-2はサービスAの枠の占有により後続のクライアントまで集約結果を待たされることです。H10-1はpermitの二重取得・二重計上、H10-2は下位だけ解放して上位を保持する状態です。SC10-1は各in-flightを一つのpermitで数える、SC10-2はcompletionまたはconfirmation後に下位・上位の順で解放する、SC10-3はサービス別poolを分離する、です。

## UCA（4つのガイドワード）

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| BFF Bulkhead | pool別permit・待機数 | 取得・解放 | BFF入口の同時実行 |
| Service A Bulkhead | 実in-flight・confirmation | 完了・Cancellation確認 | サービスA実行枠 |
| DB Budget | 共有流量・Partition負荷 | DB処理時間・枯渇 | DB向け同時流量 |
| Retry Controller | 元要求のpermit取得状態 | Timeout・再送結果 | 追加送信 |

| 制御アクション | 提供しない | 提供する | 早すぎる・遅すぎる・順序が違う | 早く止めすぎる・長く適用しすぎる |
|---|---|---|---|---|
| permitを与える | 余力がある要求も待たせL10-2になります。 | 容量超過で与え、H10-1になります。 | 実処理開始前に複数層へ重複付与します。［H10-1］ | 取消不能な処理へ長く保持します。［H10-2］ |
| permitを解放する | 後続要求が枯渇しH10-2になります。 | 二重解放で上限以上を許可します。［H10-1］ | completion・confirmation前に解放します。［H10-1］ | 下位だけを解放し、上位を保持します。［H10-2］ |
| サービス別poolを選ぶ | サービスBの余力をサービスAが使えません。［L10-2］ | サービスC任意処理が必須A/Bのpoolを奪います。［H10-1］ | Deadline・優先度より先に共有poolを選びます。［H10-1］ | 障害後も同じpoolへ流し続けます。［H10-2］ |

## Loss Scenario

LS10-1ではRetryが同じ要求のpermitを二重取得し、サービスAの6枠を越える。LS10-2ではBFFがTimeoutで上位permitを解放するが、サービスAの処理は続き、実in-flightと認識値がずれる。LS10-3ではサービスA permitだけを解放しBFF permitを保持するため、後続のリクエストがサービスA向けの送信枠を取得できなくなる。LS10-4では局所poolを合算せず、各Replicaの6 permitsが共有DBへ同時に流れる。

```lean
namespace Chapter10

def acquire (limit inFlight : Nat) : Nat :=
  if inFlight < limit then inFlight + 1 else inFlight

def release (inFlight : Nat) (confirmed : Bool) : Nat :=
  if confirmed then inFlight - 1 else inFlight

theorem acquisitionPreservesLimit (limit inFlight : Nat) (within : inFlight ≤ limit) :
    acquire limit inFlight ≤ limit := by
  unfold acquire
  split <;> omega

theorem confirmedReleaseMakesRoom (limit inFlight : Nat)
    (within : inFlight ≤ limit) (active : 0 < inFlight) :
    release inFlight true < limit := by
  simp [release]
  omega

theorem noReleaseWhileUnconfirmed (inFlight : Nat) :
    release inFlight false = inFlight := rfl

end Chapter10
```

このモデルは単一poolの会計を確認します。複数Replicaの合算上限、Cancellation到達、優先度別poolは実装検証が必要です。

## 前章までの制御を含めたLean検証

BFFとサービスAのそれぞれで、使用中の枠を数えた残りが分かるとします。採用構成は、小さいほうの残りに合わせて送信します。開始と枠の取得を一緒に扱う条件で、両方の上限を次の構成にも引き継ぎます。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.planRespectsPermits
#check Reliability.System.retainsConcurrencyAndPriority
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

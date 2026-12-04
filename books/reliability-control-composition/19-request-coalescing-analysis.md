---
title: "19-2 合成・分析・検証 — 共有待機と失敗の波及"
---

:::message
STPAでRequest Coalescing、Cache、Deadline、CBを合成します。Leanで同一Keyのin-flight数が一つという中心条件を確認します。結論は[19-3 設計判断](./19-request-coalescing-decisions)へ進んでください。
:::

## 損失・ハザード・安全制約

L19-1は同じKeyの重複取得でサービスCを過負荷にすること、L19-2は一つの失敗が全待機要求を不必要に失敗させることです。H19-1はKeyごとのin-flight上限超過、H19-2は共有結果の期限・認可の誤りです。SC19-1は同一Keyのin-flightを一つにする、SC19-2は待機要求自身のDeadlineを守る、SC19-3は結果の認可境界を確認する、です。

## 2. 制御構造

制御対象はKeyごとのin-flight取得と待機者、プロセスモデルはKey・認可スコープ・origin Deadline・個別Deadline・結果型、フィードバックはCacheとorigin結果です。

## 3. 不適切な制御アクションを特定する

### CA19-1　同一Key・scopeの要求をin-flightへ参加させる

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 同一KeyのmissをそれぞれCへ送り重複取得する | H19-1／LS19-5 |
| 提供する | 認可scopeの異なる要求を同じin-flightへ混ぜる | H19-2／LS19-4 |
| 早すぎる・遅すぎる・順序違い | 誤ったKeyへ参加させる | H19-2／LS19-4 |
| 早く止めすぎる・長く適用しすぎる | 完了済みin-flightを待ち続ける | H19-2／LS19-3 |

### CA19-2　origin結果を待機者へ配布する

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 待機要求がDeadline前に結果を受け取れない | H19-2／LS19-6 |
| 提供する | 5xxやFallbackを通常成功として返す | H19-2／LS19-7 |
| 早すぎる・遅すぎる・順序違い | 個別Deadlineを無視して配布する | H19-2／LS19-6 |
| 早く止めすぎる・長く適用しすぎる | 古い結果を次のin-flightへ再配布する | H19-2／LS19-7 |

## 4. Loss Scenarioを特定する

LS19-1ではBFFのReplicaごとにcoalescerがあり、10 Replicaが同じKeyを一つずつ取得する。LS19-2では最初の要求の短いDeadlineを全待機要求に適用し、十分な期限を持つ要求も失敗する。LS19-3では失敗結果を通常Cacheへ保存し、CBの観測とユーザー応答を混同する。LS19-4ではKeyにユーザーを含めず、同じデータに見えるが認可が異なる要求へ結果を配布する。

LS19-5はReplicaごとのorigin取得、LS19-6は先頭要求の短期限共有、LS19-7は5xxの通常Cache保存です。H19-1/H19-2からL19-1/L19-2へ追跡します。

一つのReplicaの取得処理はKeyごとの上限を守れます。二つのReplicaで別々に上限まで処理を開始すると、全体では一つのReplicaに設定した上限を超えます。分散coalescingの設計では、共有ロックやLeaseの効果を追加で調べます。

```lean
namespace Coalescing

def acquire (perKeyLimit active : Nat) : Nat :=
  if active < perKeyLimit then active + 1 else active

theorem acquirePreservesPerKeyLimit (perKeyLimit active : Nat) (within : active ≤ perKeyLimit) :
    acquire perKeyLimit active ≤ perKeyLimit := by
  unfold acquire
  split <;> omega

theorem independentReplicasCanExceedSharedLimit (perKeyLimit : Nat) (positive : 0 < perKeyLimit) :
    perKeyLimit < perKeyLimit + perKeyLimit := by
  omega

end Coalescing
```

## 前章までの制御を含めたLean検証

認可スコープと取得するリソースが一致し、同じ取得処理を実行中と観測できる場合だけ、追加取得を抑えます。複数Replicaが同時に開始する場合に上限を守るには、枠の確保を共有するか、各Replicaに分担した枠を守らせます。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.sameKeyFlightPreventsAnotherStart
#check Reliability.ResponseControl.independentKeyScopesDoNotCoalesce
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

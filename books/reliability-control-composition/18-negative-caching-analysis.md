---
title: "18-2 合成・分析・検証 — 不存在の期限と無効化"
---

:::message
STPAでNegative Cache、Cache、Rate Limiterを合成します。Leanで負の結果が短いTTL以内だけ有効であることを確認します。結論は[18-3 設計判断](./18-negative-caching-decisions)へ進んでください。
:::

## 損失・ハザード・安全制約

L18-1は作成済みデータを不存在と誤表示すること、L18-2は不存在KeyのstormでサービスCを過負荷にすることです。H18-1はnegative entryの期限が長すぎること、H18-2はnegative hitを現在の健全性と誤認することです。SC18-1は短いTTLと作成時の無効化を守る、SC18-2は404を障害失敗と数えない、SC18-3はnegative hitを別に観測する、です。

## 2. 制御構造

制御対象は不存在結果の保存・返却、プロセスモデルはKey・404理由・保存時刻・無効化バージョン、フィードバックはorigin結果と作成イベントです。

## 3. 不適切な制御アクションを特定する

### CA18-1　不存在結果を保存・返却する

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 存在しないKeyを毎回Cへ送りstormを起こす | H18-2／LS18-1 |
| 提供する | 作成済みKeyに古い404を返す | H18-1／LS18-2、LS18-6 |
| 早すぎる・遅すぎる・順序違い | 404確定前、または作成イベント処理前に保存する | H18-1／LS18-6 |
| 早く止めすぎる・長く適用しすぎる | TTL超過後もnegative hitを返す | H18-1／LS18-2 |

### CA18-2　originへ存在確認を送る

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 作成直後の値を確認できない | H18-1／LS18-2 |
| 提供する | 503や認可エラーを404として保存する | H18-1／LS18-5、LS18-7 |
| 早すぎる・遅すぎる・順序違い | 無効化イベントより前に古いnegativeを再保存する | H18-1／LS18-6 |
| 早く止めすぎる・長く適用しすぎる | negative hit後も不要なorigin確認を続ける | H18-2／LS18-1 |

## 4. Loss Scenarioを特定する

LS18-1ではTTLを通常Cacheと同じ60秒にし、ユーザーが作成した直後も404になる。LS18-2では無効化イベントがReplicaへ届かず、古いnegative entryが残る。LS18-3では404を5xxと同じCB失敗に分類し、健全なサービスCへの通信を遮断する。LS18-4ではnegative hitを成功率に含め、origin障害を見えなくする。

LS18-5は503を404保存、LS18-6は無効化イベント欠落、LS18-7は認可スコープ欠落です。H18-1/H18-2からL18-1/L18-2へ追跡します。

元データが作成済みでも、TTL内の負の結果が有効なら古い応答を返します。対象の無効化を判定前に受け取れば、古い結果は使いません。期限と受信済みの無効化を、このモデルの判断条件にしています。

```lean
namespace NegativeCache

def valid (now storedAt ttl : Nat) : Bool := decide (storedAt ≤ now ∧ now ≤ storedAt + ttl)

def reuse (now storedAt ttl : Nat) (invalidated : Bool) : Bool :=
  valid now storedAt ttl && !invalidated

def reportsMissing (resourceExists : Bool) (now storedAt ttl : Nat) (invalidated : Bool) : Bool :=
  reuse now storedAt ttl invalidated || !resourceExists

theorem freshNegativeCanOutliveRecovery (now storedAt ttl : Nat)
    (storedEarlier : storedAt ≤ now) (withinTTL : now ≤ storedAt + ttl) :
    reportsMissing true now storedAt ttl false = true ∧
    reportsMissing true now storedAt ttl true = false := by
  simp [reportsMissing, reuse, valid, storedEarlier, withinTTL]

theorem invalidationStopsReuse (now storedAt ttl : Nat) :
    reuse now storedAt ttl true = false := by
  simp [reuse]

theorem expiredEntryIsNotReused (now storedAt ttl : Nat) (expired : storedAt + ttl < now)
    (invalidated : Bool) :
    reuse now storedAt ttl invalidated = false := by
  simp [reuse, valid, Nat.not_le_of_gt expired]

end NegativeCache
```

## 前章までの制御を含めたLean検証

同じ対象の負の結果が期限内なら追加の取得を抑えられます。作成に対応する無効化が先に届けば、その負の結果を使いません。無効化の配送や、複数Replicaへ反映する時間は別途観測が必要です。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.negativeInvalidationDisablesCache
#check Reliability.ResponseControl.needsOrigin
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

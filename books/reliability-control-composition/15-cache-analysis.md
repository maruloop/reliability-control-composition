---
title: "15-2 合成・分析・検証 — Cacheが障害を隠す条件"
---

:::message
STPAでCache ControllerとCB、Fallbackを合成します。LeanでTTL内の値だけをhitと認める条件を確認します。結論は[15-3 設計判断](./15-cache-decisions)へ進んでください。
:::

## 損失・ハザード・制約

L15-1は他ユーザーのデータを返すこと、L15-2は期限切れを最新として返すことです。H15-1はKeyの分離不足、H15-2は期限切れhitです。SC15-1は認可境界をKeyに含める、SC15-2はTTLを超えた値をhitにしない、SC15-3はhit率とmiss後の下流失敗を別に観測する、です。

## 2. 制御構造

制御対象は保存値返却とmiss時のサービスC呼び出し、プロセスモデルはKey・認可スコープ・origin時刻・TTL、フィードバックはhit・miss・下流結果・無効化です。

## 3. 不適切な制御アクションを特定する

### CA15-1　Cache hitを返す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | TTL内のC値を捨て下流を不要に呼ぶ | H15-2／LS15-6 |
| 提供する | 認可Keyが異なるユーザーへ返す | H15-1／LS15-5 |
| 早すぎる・遅すぎる・順序違い | origin時刻の検査前、または無効化通知前に返す | H15-2／LS15-2 |
| 早く止めすぎる・長く適用しすぎる | 無効化後も同じentryを返す | H15-1／LS15-5 |

### CA15-2　Cache missをサービスCへ送る

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | Cの新しい値が必要なのに取得しない | H15-2／LS15-2 |
| 提供する | Cache Store障害で全Replicaからstormを起こす | H15-2／LS15-6 |
| 早すぎる・遅すぎる・順序違い | 同一Keyのin-flight確認前に重複送信する | H15-2／LS15-6 |
| 早く止めすぎる・長く適用しすぎる | hit後も再検証を送り続ける | H15-2／LS15-7 |

## 4. Loss Scenarioを特定する

LS15-1では認可識別子をKeyに含めず、ユーザー1の値をユーザー2へ返す。LS15-2ではアプリケーションの時計とCacheの時計が違い、TTL後もhitになる。LS15-3ではCache Store障害をmissとして扱い、すべてのReplicaがサービスCへ殺到する。LS15-4ではhitを成功としてCBの観測から除外し、サービスCの障害を検知できない。

LS15-5は認可Key欠落、LS15-6はCache Store障害時の全miss、LS15-7はhitだけを成功としてCB観測から除外する経路です。H15-1/H15-2からL15-1/L15-2へ追跡します。

モデルの境界は単一時計・単一Keyです。分散無効化、認可、同時更新は別途必要です。

```lean
namespace Cache

def Fresh (now storedAt ttl : Nat) : Prop :=
  storedAt ≤ now ∧ now - storedAt ≤ ttl

theorem hitWithinTTL (now storedAt ttl : Nat) (validClock : storedAt ≤ now)
    (notExpired : now ≤ storedAt + ttl) :
    Fresh now storedAt ttl :=
  ⟨validClock, by omega⟩

theorem expiredEntryIsNotHit (now storedAt ttl : Nat) (expired : storedAt + ttl < now) :
    ¬ Fresh now storedAt ttl := by
  intro h
  unfold Fresh at h
  omega

end Cache
```

## 前章までの制御を含めたLean検証

同じキー・認可スコープと世代であり、元の時刻から期限内のCache hitは、サービスCへの新しい呼び出しを抑えます。この抑制はAutoscalingやReplicaの候補選択を通した後も残ります。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.expirationUsesOrigin
#check Reliability.System.optionalCacheHitStopsNewSend
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

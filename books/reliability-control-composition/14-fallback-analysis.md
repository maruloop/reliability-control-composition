---
title: "14-2 合成・分析・検証 — 代替値の鮮度と意味を制約する"
---

:::message
STPAでFallback Controller、Partial Response、CBを合成し、代替値の期限と理由を分析します。Leanでは、許容年齢以内の代替値だけが安全条件を満たすことを確認します。結論は[14-3 設計判断](./14-fallback-decisions)へ進んでください。
:::

## 1. 損失・ハザード・安全制約

| ID | 損失／ハザード | 安全制約 |
| --- | --- | --- |
| L14-1 | ユーザーが古い代替情報を最新情報と誤認する。 | SC14-1 代替値の取得時刻と上限を必ず表示する。 |
| L14-2 | 下流障害で必須情報まで誤って代替値になる。 | SC14-2 サービスAとサービスBの欠損はFallback成功にしない。 |
| H14-1 | 許容年齢を超えた値を返す。［L14-1］ |  |
| H14-2 | 障害理由を隠し、通常成功として計測する。［L14-1,L14-2］ |  |

制御対象は代替値の選択、観測は障害理由・保存時刻・現在時刻・必須性です。プロセスモデルはFallbackの年齢を `now - storedAt` として保持します。

## 2. 制御構造

制御対象はサービスC任意情報の代替値、プロセスモデルは保存時刻・年齢・失敗理由・必須性、フィードバックはCの完了結果とCB状態です。

## 3. 不適切な制御アクションを特定する

### CA14-1　サービスCの代替値を返す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 上限内のFallbackがあるのにCの一時障害で機能を止める | H14-2／LS14-1 |
| 提供する | 最大年齢を超えた値を最新として返す | H14-1／LS14-1、LS14-5 |
| 早すぎる・遅すぎる・順序違い | Cの完了前、または復旧確認後もFallbackを選ぶ | H14-1／LS14-2 |
| 早く止めすぎる・長く適用しすぎる | Fallbackを通常Cacheへ書き戻す | H14-1／LS14-6 |

### CA14-2　代替理由と取得時刻を表示する

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 代替値を最新値と誤認する | H14-1／LS14-4 |
| 提供する | A・Bの必須欠損をCのFallbackと表示する | H14-2／LS14-7 |
| 早すぎる・遅すぎる・順序違い | CBの未送信を実エラーと確定する | H14-2／LS14-5 |
| 早く止めすぎる・長く適用しすぎる | 復旧後もfallback=trueを保持する | H14-1／LS14-6 |

## 3. Loss Scenario

LS14-1では保存時刻を更新する処理が、Fallback採用時にも `storedAt=now` と書き換え、無期限に古い値を許す。LS14-2ではCBのOPENを「サービスCが永久故障」と解釈し、復旧後も通常呼び出しを行わない。LS14-3ではサービスCの正常な過負荷拒否を障害と区別せずFallbackを採用し、必要な需要を隠す。LS14-4ではFallbackのHTTP 200だけを成功率に計上し、Autoscalerと運用者が障害を認識できない。

LS14-5ではCB OPENを恒久障害と解釈しFallbackを更新し続け、LS14-6ではFallbackを通常Cacheへ書き戻します。LS14-7ではサービスAとサービスBの必須欠損をFallbackで埋めます。各LSは対応するUCA→H14-1/H14-2→L14-1/L14-2で追跡します。

このチェックは自然数の単純な経過時間だけを扱い、時計の巻き戻り、分散時計、保存値の改ざんは保証しません。実装では単調時計と署名または信頼できるメタデータが必要です。

```lean
namespace Fallback

def Allowed (now storedAt maxAge : Nat) : Prop :=
  storedAt ≤ now ∧ now - storedAt ≤ maxAge

theorem freshFallbackAllowed (now storedAt maxAge : Nat)
    (validClock : storedAt ≤ now) (withinAge : now ≤ storedAt + maxAge) :
    Allowed now storedAt maxAge := by
  exact ⟨validClock, by omega⟩

theorem expiredFallbackDisallowed (now storedAt maxAge : Nat) (expired : storedAt + maxAge < now) :
    ¬ Allowed now storedAt maxAge := by
  intro h
  unfold Allowed at h
  omega

end Fallback
```

## 前章までの制御を含めたLean検証

サービスCのFallbackは実障害の観測と許容年齢を使い、元の時刻から年齢を計算します。代替値によってサービスAやサービスBの必須性は変わりません。観測していない障害や本番の鮮度を判定するには、結果と取得元のメタデータが要ります。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.staleOrFallbackNeedsFailure
#check Reliability.ResponseControl.expirationUsesOrigin
#check Reliability.System.replyKeepsRequiredServices
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

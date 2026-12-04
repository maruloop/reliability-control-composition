---
title: "16-2 合成・分析・検証 — 層をまたぐ鮮度契約"
---

:::message
STPAで三層のCache Controllerを合成し、元データ時刻を保持する条件を調べます。Leanで各層がTTLをリセットする場合と、年齢を加算する場合を比較します。結論は[16-3 設計判断](./16-multi-layer-cache-decisions)へ進んでください。
:::

## 損失・ハザード・制約

L16-1はユーザーが許容鮮度を超えた値を見ること、L16-2は更新直後の値を古いまま返すこと、L16-3は再検証が共有枠を奪い必須情報の応答を遅らせることです。H16-1はユーザーへ渡す値が元データの許容年齢を超えているか、無効化済みの世代に属する状態、H16-2は再検証がサービスA・サービスBの必須処理枠を占有する状態です。SC16-1はorigin時刻を伝播し、SC16-2はエンドツーエンドの最大年齢で判断し、SC16-3は層ごとのhitとorigin到達を別に観測し、SC16-4は再検証に独立した共有枠を割り当てます。

## 2. 制御構造

各層の制御対象は保存値とorigin時刻、プロセスモデルは保存時刻・バージョン・再検証状態、フィードバックはhit・miss・無効化です。

## 3. 不適切な制御アクションを特定する

### CA16-1　origin時刻とバージョンを層間で引き継ぐ

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 元データの年齢を計算できない | H16-1／LS16-1 |
| 提供する | 受信時刻をorigin時刻として上書きする | H16-1／LS16-1 |
| 早すぎる・遅すぎる・順序違い | 無効化前のentryを新しい層へ伝播する | H16-1／LS16-5 |
| 早く止めすぎる・長く適用しすぎる | 古いバージョンを全層で使い続ける | H16-1／LS16-5 |

### CA16-2　下位層へ再検証を送る

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | ClientやBFFが古い値を使い続ける | H16-1／LS16-4 |
| 提供する | サービスC向けの再検証を同時に開始し、必須の要求を処理する枠を使う | H16-2／LS16-6 |
| 早すぎる・遅すぎる・順序違い | サービスAとサービスBへの必須呼び出しの枠を確保する前に再検証する | H16-2／LS16-6 |
| 早く止めすぎる・長く適用しすぎる | 復旧後も全層で再検証を繰り返す | H16-2／LS16-6 |

## 4. Loss Scenarioを特定する

1. LS16-1　サービスCのLocal Cacheは取得後60秒以内に応答する。BFFとクライアントが、その応答を受け取った時点からそれぞれTTLを再起算する。どの層も自分の期限を守る一方、ユーザーが使う時点で元データの年齢は許容範囲を超える。［CA16-1の提供する → H16-1 → L16-1］
2. LS16-2　BFFが新しい値を取得していても、クライアントが古い値の失効を観測する前は保存値を返す。［CA16-1の長く適用しすぎる → H16-1 → L16-2］
3. LS16-3　時計の差で元時刻が現在より先に見える。年齢をゼロに丸める実装では、期限を過ぎていても保存値を有効と判断する。［CA16-1の提供する → H16-1 → L16-1］
4. LS16-4　再検証を一時的に抑える制御を解除する信号が届かず、クライアントの古い値を更新できない。［CA16-2の提供しない → H16-1 → L16-1］
5. LS16-5　無効化通知を受け取った後で古い世代の値が届く。受信順だけを使う層がその値を保存すると、無効になった値が引き続きユーザーに返る。［CA16-1の順序違い → H16-1 → L16-2］
6. LS16-6　同じ元時刻を使う複数のキャッシュで、期限が同時に切れる。各層が期限内の値だけを返す方針を守っていても、再検証が集中してBFFの共有枠を使い、サービスAとサービスBの必須情報の取得が遅れる。［CA16-2の提供する → H16-2 → L16-3］

各層が自分の取得時刻からTTLを守っていても、元データの経過時間が上限を超える場合を表します。元データの時刻を保持し、その時刻を基準に判定すれば、その時刻からの上限が守られます。時刻は同じ時計で比較できることを仮定しています。

```lean
namespace LayeredCache

def Fresh (now origin maxAge : Nat) : Prop :=
  origin ≤ now ∧ now - origin ≤ maxAge

theorem localFreshnessCanHideOldData (origin fetched now innerTTL outerTTL maxAge : Nat)
    (originKnown : origin ≤ fetched) (fetchedEarlier : fetched ≤ now)
    (innerAge : fetched ≤ origin + innerTTL) (outerAge : now ≤ fetched + outerTTL)
    (expiredAtOrigin : origin + maxAge < now) :
    Fresh fetched origin innerTTL ∧ Fresh now fetched outerTTL ∧ ¬ Fresh now origin maxAge := by
  unfold Fresh
  omega

theorem originTimestampEnforcesEndToEndAge (now origin maxAge : Nat)
    (withinOriginTTL : Fresh now origin maxAge) :
    now ≤ origin + maxAge := by
  unfold Fresh at withinOriginTTL
  omega

end LayeredCache
```

## 前章までの制御を含めたLean検証

各層が受信時刻から見たTTLを守っても、元の時刻から見た年齢が上限を超えます。元の時刻を引き継いだ採用ルールでは、鮮度上限を超えた値を使えません。元の時刻と判定時刻を同じ基準で比較できる条件を置きます。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.localTTLsCanServeExpiredOrigin
#check Reliability.ResponseControl.expirationUsesOrigin
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

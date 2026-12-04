---
title: "17-2 合成・分析・検証 — staleを障害時の限定手段にする"
---

:::message
STPAでStale Cache、CB、Fallbackを合成します。Leanで「エラーがあり、stale ageが上限以内」のときだけ返せる条件を確認します。結論は[17-3 設計判断](./17-stale-cache-decisions)へ進んでください。
:::

## 損失・ハザード・安全制約

L17-1は古い情報でユーザーの判断を誤らせること、L17-2は一時障害で機能を全停止することです。H17-1は正常時にもstaleを返すこと、H17-2は上限超過のstaleを返すことです。SC17-1は下流エラーを観測した場合だけstaleを許す、SC17-2は年齢上限を守る、SC17-3はstale表示と観測を行う、です。

## 2. 制御構造

制御対象はC任意値の採用、プロセスモデルはorigin時刻・stale age・エラー分類・復旧確認、フィードバックはC結果とCB状態です。

## 3. 不適切な制御アクションを特定する

### CA17-1　実障害時にstale値を返す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 上限内のstaleがあるのに任意情報を停止する | H17-2／LS17-1 |
| 提供する | 正常時、または年齢上限超過で返す | H17-1／LS17-2 |
| 早すぎる・遅すぎる・順序違い | 未送信やCB OPENを実障害と確定する | H17-1／LS17-5 |
| 早く止めすぎる・長く適用しすぎる | 復旧後もstaleを返し続ける | H17-1／LS17-7 |

### CA17-2　復旧後に通常Cacheへ戻す

| ガイドワード | 危険文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 復旧したCの値へ戻れない | H17-1／LS17-7 |
| 提供する | stale値を通常値として書き戻す | H17-1／LS17-6 |
| 早すぎる・遅すぎる・順序違い | 成功確認前に通常更新する | H17-1／LS17-6 |
| 早く止めすぎる・長く適用しすぎる | 障害中に通常更新を続ける | H17-2／LS17-5 |

## 4. Loss Scenarioを特定する

LS17-1ではtimeoutを受けた後にstaleを返すが、CBのOPEN理由を正常応答として記録する。LS17-2では時刻メタデータが欠け、期限判定を省略してしまう。LS17-3ではサービスCが復旧したのに更新リクエストが少なく、staleが継続する。LS17-4ではstaleを通常Cacheに書き戻し、以後の障害がなくても古い値を返す。

LS17-5はCB未送信を実エラー扱い、LS17-6はstaleの通常Cache書戻し、LS17-7は復旧後も終了条件未成立の経路です。H17-1/H17-2からL17-1へ追跡します。

境界は単一のエラー分類と時計です。Partial Responseの任意情報だけに適用し、必須情報や書き込み結果には適用しません。

```lean
namespace Stale

def Safe (isError : Bool) (now origin maxStale : Nat) : Prop :=
  isError = true ∧ origin ≤ now ∧ now - origin ≤ maxStale

theorem noErrorDisallowsStale (now origin maxStale : Nat) : ¬ Safe false now origin maxStale := by
  simp [Safe]

theorem staleUseBoundsOriginAge (isError : Bool) (now origin maxStale : Nat)
    (allowed : Safe isError now origin maxStale) :
    isError = true ∧ now ≤ origin + maxStale := by
  refine ⟨allowed.1, ?_⟩
  have validClock := allowed.2.1
  have ageBound := allowed.2.2
  omega

end Stale
```

## 前章までの制御を含めたLean検証

期限切れの値を障害時の縮退に使う経路では、サービスCの失敗を観測し、元の時刻から許容年齢を確認します。再検証とユーザーに返した品質は別の観測として扱います。復旧後に再検証が進む条件は、実行中の仕事の終了や再試行の有無に依存します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.staleOrFallbackNeedsFailure
#check Reliability.ResponseControl.expirationUsesOrigin
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

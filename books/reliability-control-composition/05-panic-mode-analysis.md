---
title: "5-2 合成・分析・検証 — 候補が減ったときに可用性を守る"
---

:::message
STPAを使い、LBのPanic Modeが健全性判定による除外を緩めたときと、BFFのCBが遮断を維持したときを分析します。

設計上の結論から読む場合は、第3節に進めます。[5-3 設計判断へ進む](./05-panic-mode-decisions)
:::

## 1. 分析の目的と安全制約

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L5-1　提供できる集約機能をユーザーが使えない。 | H5-1　一斉に異常判定され、実際には処理できるReplicaへ送れない。 | SC5-1　一斉除外の根拠と、候補を再評価できる条件を決める。 |
| L5-2　ユーザーが許容時間内に応答を得られない。 | H5-2　実際に接続不能なReplicaへの試行で、BFFの共有枠が占有される。 | SC5-2　通常の除外を緩める範囲と、追加試行に使える枠を制限する。 |

## 2. 制御構造

LBは、有効な候補の数と健全と判定したReplicaの割合を観測し、通常の除外を緩めるか決めます。Panic Modeの候補に含められるのは、その時点でDiscoveryやReadinessが参加を認めたReplicaです。BFFが新しい送信を許可するかは、BFFのCBの状態にも依存します。

## 3. 不適切な除外の緩和

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Health Checker | 健全候補数とProbe理由 | Probe結果・Readiness | 通常除外 |
| Panic Mode | 登録候補、健全割合、発動状態 | 候補数・実要求失敗 | 除外規則の緩和 |
| LB | 復帰候補と送信量 | Replica選択結果 | 次の宛先 |
| BFF CB | OPEN/CLOSEDと試行枠 | 完了結果・理由付き503 | サービスA全体の送信 |

| ガイドワード | Panic Modeで候補の範囲を広げるアクション |
| --- | --- |
| 提供しない | Probe設定ミスにより健全なReplicaが多数除外されたときに、健全性判定を再評価しない。［H5-1］ |
| 提供する | 実際に接続不能なReplicaが多いときに広く候補に戻し、追加試行を増やす。［H5-2］ |
| 早すぎる・遅すぎる・順序が違う | 新しいReplicaの参加条件が揃う前に、健全性による除外と一緒にReadinessまで解除する。［H5-2］ |
| 早く止めすぎる・長く適用しすぎる | 一度のProbe成功で緩和を止めて候補を減らすか、実障害が判明した後も緩和を続ける。［H5-1、H5-2］ |

## 4. Loss Scenario

1. LS5-1　評価対象3台中2台がProbe設定ミスで除外されます。実際には3台が動いていても、通常のLBは残る1台に送信を集中させます。［H5-1 → L5-1］
2. LS5-2　同じ1/3の観測が本物の障害からも得られます。候補を戻せば、接続できないReplicaにも試行が届き、待機枠を使います。［H5-2 → L5-2］
3. LS5-3　LBがPanic Modeに入るより先にBFFのCBがOPENになります。候補を復帰させてもBFFからの送信が許可されない間は、サービスAへ要求が届きません。［H5-1 → L5-1］

## 5. 候補と送信許可をLeanで確かめる

```lean
namespace PanicEligibility

def panic (healthy registered numerator denominator : Nat) : Bool :=
  decide (0 < registered ∧ healthy * denominator < registered * numerator)

def candidate (registered healthy panicMode : Bool) : Bool :=
  registered && (healthy || panicMode)

def send (registered healthy panicMode breakerOpen : Bool) : Bool :=
  !breakerOpen && candidate registered healthy panicMode

theorem panicCanSelectUnhealthy (healthy registered numerator denominator : Nat)
    (present : 0 < registered) (below : healthy * denominator < registered * numerator) :
    candidate true false (panic healthy registered numerator denominator) = true := by
  simp [candidate, panic, present, below]

theorem breakerRetainsVeto (registered healthy panicMode : Bool) :
    send registered healthy panicMode true = false := rfl

theorem excludesUnregistered (healthy panicMode : Bool) :
    candidate false healthy panicMode = false := rfl

end PanicEligibility
```

健全と観測できたReplicaの割合が閾値を下回れば、Panic Modeは異常と判定したReplicaも候補に戻します。LeanではReplicaの件数と閾値を変数にし、どの候補を選んでもCBがOPENなら送信を開始しないことを確認しました。

## 前章までの制御を含めたLean検証

Panic ModeはProbeで除外したReplicaを候補へ戻します。Service Discoveryの登録と受付準備はそのまま条件に残ります。後続の全制御を含む送信でも、CBがOPENなら通常呼び出しを開始しません。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.panicCanOverrideProbe
#check Reliability.TrafficControl.entryMustStillBeRegistered
#check Reliability.System.preservesOpenBreaker
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

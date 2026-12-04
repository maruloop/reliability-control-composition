---
title: "22-2 合成・分析・検証 — Slow Startと下流負荷"
---

:::message
新Replicaの重みを増やすLBと、DB負荷を受けるCacheをSTPAで分析します。Leanでは重みが上限以下ならCold Cache流量もBudget以下になるという局所性を確認します。設計判断は[22-3 設計判断](./22-slow-start-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L22-1 | Slow Start中の過負荷でサービスAの応答が遅れる。 | H22-1　Cold Cacheへの重みがDBのBudgetを超える。 | SC22-1　重み増加はDB流量とin-flight上限を満たすときだけ行う。 |
| L22-2 | 追加Replicaが永遠に使われず容量を失う。 | H22-2　悪化後も重みを増やさず、回復後も増やさない。 | SC22-2　停止条件と再開条件を観測可能にする。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Cache Warming | Keyが温まったか | hit/miss | 限定Keyを先に取得 |
| LB Slow Start | 新Replicaの処理能力 | 重み、DB待ち、拒否 | 送信重みを増減 |
| Rate Limiter | 局所受付予算 | admitted/rejected | Replica受付を制限 |

DBは負荷を観測するが、重みを変更するのはLBです。

LBはReady Replicaへ重みを配り、CacheはhitならDBを読まずmissなら読む。Rate LimiterはReplica局所の受付を制限し、Autoscalerは拒否とDB待ちを入力にする。LBが「Readyなら通常容量」と認識するとCold Cacheを過小評価する。

## 3. UCAとLoss Scenario

### CA22-1　新Replicaへの重みを増やす

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 温まったReplicaがあるのに追加容量を使わない。 | H22-2 |
| 提供する | Cold Cacheへ通常重みを与えDB Budgetを超える。 | H22-1 |
| 早すぎる・遅すぎる・順序が違う | hit率やDB待ち時間の観測前に増量する。 | H22-1 |
| 早く止めすぎる・長く適用しすぎる | 一時的な遅延で固定減量し、回復後も戻さない。 | H22-2 |

### CA22-2　Cache missをDBへ送る

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 必須のサービスA・サービスB情報を古いまま返す。 | H22-2 |
| 提供する | Hot KeyのmissをDBへ集中させる。 | H22-1 |
| 早すぎる・遅すぎる・順序が違う | Warming前に送る、または回復後も送らない。 | H22-1、H22-2 |
| 早く止めすぎる・長く適用しすぎる | 低重みを固定して利用可能なReplicaを遊休化する。 | H22-2 |



LS22-1　Readyと同時に通常重みを割り当て、missが増えDB遅延がCBへ返る。［CA22-1提供する／Cold状態のFeedback欠落 → H22-1 → L22-1］
LS22-2　DB遅延を新ReplicaのCPUが表さず、LBが重みを増やし続ける。［CA22-1早すぎる／DB負荷観測の範囲不足 → H22-1 → L22-1］
LS22-3　悪化時の減重みが全Replicaの流量を旧Replicaへ寄せ、別のHotspotを作る。［CA22-1早く止めすぎる／再配分の影響未観測 → H22-2 → L22-1］

## 4. Leanで確認した範囲

```lean
namespace SlowStart

def coldLoad (offered weight denominator : Nat) : Nat := offered * weight / denominator

theorem boundedWeightKeepsColdLoadWithinBudget (offered weight denominator budget : Nat)
    (positiveDenominator : 0 < denominator) (fits : offered * weight ≤ budget * denominator) :
    coldLoad offered weight denominator ≤ budget := by
  have divided := Nat.div_le_div_right (c := denominator) fits
  simpa [coldLoad, positiveDenominator] using divided

end SlowStart
```

提供需要と配分の重みから計算した新Replica向け流量がDBの受付予算内になる条件を示しました。流量の配分がモデルの重みに従い、DBの残り予算を計測できることが、この結果を使う前提です。

## 前章までの制御を含めたLean検証

温まっていないReplicaに向けた実際の送信数に、Replica別に割り当てたCold Cache用の上限がかかります。共有DBの使用量と一件あたりの処理数が把握できるなら、前章までの送信を含めたDB上限も同時に守れます。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.System.retainsColdReplicaLimit
#check Reliability.System.retainsDatabaseCapacity
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

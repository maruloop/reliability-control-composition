---
title: "25-2 合成・分析・検証 — 新旧Replicaの契約をそろえる"
---

:::message
Rolling Update中のReadiness、Slow Start、Draining、CBの観測をSTPAで分析します。Leanでは、新旧の応答分類が一致するときだけ同じ判定を共有できることを確認します。設計判断は[25-3 設計判断](./25-rolling-update-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L25-1 | 更新中に提供可能な機能をCBが遮断する。 | H25-1　旧新Replicaの同じ `503` の意味が違う。 | SC25-1　応答分類と理由契約を世代間で互換にする。 |
| L25-2 | 更新でReady容量が不足する。 | H25-2　旧ReplicaをDrainする前に新Replicaが実処理可能でない。 | SC25-2　最小Ready数とDrain期限を同時に満たす。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Deployment | 新Replicaが互換でReady | Probe・契約検査 | 新旧の台数を変更 |
| LB | 世代別に処理能力が違う | 重み・遅延 | 新Replicaへ段階配分 |
| BFFのCB | 応答理由が世代間で同じ意味 | status・reason | 失敗分類・遮断 |

サービスAの所有者が契約を公開し、BFFの所有者が分類を更新します。

Deployment Controllerが新Replicaを作り、Readinessが候補参加を決め、LBがSlow Startする。旧ReplicaにはDrainを命じる。BFFのCBは両世代の結果を一つの観測窓で分類する。Process Modelが世代を持たないと、理由コードの差を失う。

## 3. UCAとLoss Scenario

### CA25-1　新ReplicaをReadyにする

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 互換確認済みの新Replicaを候補に加えない。 | H25-2 |
| 提供する | 理由コードやCB分類が旧Replicaと異なるままReadyにする。 | H25-1 |
| 早すぎる・遅すぎる・順序が違う | Contract CheckやWarming前にReadyを返す。 | H25-1、H25-2 |
| 早く止めすぎる・長く適用しすぎる | 検証前に旧ReplicaをDrain、または新世代を低重みのまま固定する。 | H25-2 |

### CA25-2　旧ReplicaをDrainする

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 更新失敗後も旧Replicaを安全に残さない。 | H25-2 |
| 提供する | 新Replicaの容量・互換性確認前に旧Replicaを外す。 | H25-2 |
| 早すぎる・遅すぎる・順序が違う | maxUnavailableを先に適用し、Ready数を下げる。 | H25-2 |
| 早く止めすぎる・長く適用しすぎる | Rollbackに必要な旧Replicaを削除、または旧版を残し続ける。 | H25-1、H25-2 |



LS25-1　旧Replicaが理由なし `503`、新Replicaが正常拒否理由を返す。CBが両方を障害として数え、サービスA全体をOPENにする。［CA25-1提供する／世代別契約の観測欠落 → H25-1 → L25-1］
LS25-2　maxUnavailableの設定で旧Replicaを先にDrainし、新ReplicaのCache準備前に負荷が集中する。［CA25-2早すぎる／Ready数とWarmingの観測欠落 → H25-2 → L25-2］
LS25-3　Rollbackで旧Replicaを戻すが、旧契約の分類をCBが既に変更している。更新の巻戻しが別の遮断を作る。［CA25-1長く適用しすぎる／世代認識の欠落 → H25-1 → L25-1］

## 4. Leanで確認した範囲

```lean
namespace RollingUpdate

inductive Meaning where
  | overload
  | dependencyFailure
  deriving DecidableEq

def compatibleAt (old new : Nat → Meaning) (code : Nat) : Bool :=
  decide (old code = new code)

theorem mixedVersionsDisagree (old new : Nat → Meaning) (code : Nat)
    (different : old code ≠ new code) :
    compatibleAt old new code = false := by
  simp [compatibleAt, different]

theorem sharedInterpretationAgrees (old new : Nat → Meaning) (code : Nat)
    (agreed : old code = new code) :
    compatibleAt old new code = true := by
  simp [compatibleAt, agreed]

end RollingUpdate
```

分類値の一致だけを確認した。HTTPヘッダーの互換性、複数世代の割合、Deployment Controllerの時系列は未検証である。

## 前章までの制御を含めたLean検証

理由コードを解釈できる世代を候補の条件にします。互換のあるReplicaを選べ、他の送信条件を満たす場合は、第2章で採用した正常な拒否の扱いを最終の送信にも引き継ぎます。変換規則を使う場合は、世代から共通の意味へ正しく正規化できることが前提です。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ReplicaLifecycle.excludesIncompatibleRefusalVersion
#check Reliability.System.selectedReplicaComesFromAuthorizedCandidates
#check Reliability.System.stillSendsAfterNormalRefusals
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

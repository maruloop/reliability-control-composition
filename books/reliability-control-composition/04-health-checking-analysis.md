---
title: "4-2 合成・分析・検証 — 通信先の健全性を判断する"
---

:::message
STPAを使い、Service Discovery、Health Checking、Outlier Detectionの判断がLBの候補に届く経路を調べます。

設計上の結論だけを読む場合は、第3節に進めます。[4-3 設計判断へ進む](./04-health-checking-decisions)
:::

## 1. 分析の目的と安全制約

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L4-1　ユーザーが集約APIの応答を許容時間内に得られない。 | H4-1　受付できないサービスAのReplicaが送信先に残る。 | SC4-1　リクエストを処理する能力の観測に基づいて候補を更新する。 |
| L4-2　処理可能な集約機能をユーザーが使えない。 | H4-2　実際には処理できるサービスAのReplicaが、候補表から外れ続ける。 | SC4-2　観測が無効になった時点と再評価の条件を定める。 |

## 2. 制御構造

Service Discoveryは候補の存在と参加状態を伝えます。Health Checkingは能動的なProbeの結果を返します。Outlier Detectionは実通信で観測した失敗を用いて、一定期間の除外を選びます。LBのプロセスモデルには観測済みの判定と除外の期限があり、Replicaの現在の処理能力はそれぞれの観測が届くまで変わり得ます。

## 3. 不適切な候補の維持

| 制御器 | Process Model | Feedback | 権限の範囲 |
|---|---|---|---|
| Service Discovery | 登録済み・削除済みの候補 | 登録イベントと時刻 | 候補への参加可否 |
| Health Checker | Probe成功とReadiness | Probe結果・応答時刻 | 能動Probeの判定 |
| Outlier Detector | 連続失敗数・除外期限 | 実要求のp99・5xx・503理由 | Replica単位の除外 |
| BFF CB | サービスAの全体状態 | 完了結果と分類済み理由 | サービスA全体の送信 |

| ガイドワード | LBが候補として維持するアクション |
| --- | --- |
| 提供しない | 実際に処理できるReplicaが、有効な観測を得た後も候補へ戻らない。［H4-2］ |
| 提供する | Probeで接続できた事実だけを使い、実際のリクエストを処理できないReplicaを維持する。［H4-1］ |
| 早すぎる・遅すぎる・順序が違う | Discoveryによる削除より前の観測で候補を作り、削除後もその表を使う。［H4-1］ |
| 早く止めすぎる・長く適用しすぎる | 認証に失敗したProbeを根拠に全候補の利用を止めるか、古い失敗を使って除外を続ける。［H4-2］ |

## 4. Loss Scenario

1. LS4-1　Probeが通る経路では200が返るものの、実リクエストは接続プールで滞留します。実通信の失敗が除外判定に達するまで、LBはそのReplicaへ送ります。［H4-1 → L4-1］
2. LS4-2　Probeの資格情報だけが無効です。サービスAは通常のリクエストを処理できますが、すべてのProbeが401になり、LBが健全な候補まで外します。［H4-2 → L4-2］
3. LS4-3　接続プールが回復した後も、前の失敗で設定した除外期間が残っています。更新を受け取るまで候補が減ったままになります。［H4-2 → L4-2］

## 5. 候補の条件をLeanで確かめる

```lean
namespace HealthEvidence

structure View where
  registered : Bool
  probePassed : Bool
  excludedUntil : Nat

def eligible (view : View) (now : Nat) : Bool :=
  view.registered && view.probePassed && decide (view.excludedUntil ≤ now)

def misplaced (view : View) (now : Nat) (canServe : Bool) : Bool :=
  eligible view now != canServe

theorem staleSuccessCanRouteToFailure (now exclusion : Nat) (expired : exclusion ≤ now) :
    misplaced ⟨true, true, exclusion⟩ now false = true := by
  simp [misplaced, eligible, expired]

theorem staleFailureCanHideRecovery (now exclusion : Nat) :
    misplaced ⟨true, false, exclusion⟩ now true = true := by
  simp [misplaced, eligible]

theorem freshProbeMatchesService (now exclusion : Nat) (canServe : Bool)
    (expired : exclusion ≤ now) :
    misplaced ⟨true, canServe, exclusion⟩ now canServe = false := by
  simp [misplaced, eligible, expired]

theorem exclusionExpires (before after exclusion : Nat)
    (stillExcluded : before < exclusion) (expired : exclusion ≤ after) :
    eligible ⟨true, true, exclusion⟩ before = false ∧ eligible ⟨true, true, exclusion⟩ after = true := by
  simp [eligible, Nat.not_le_of_gt stillExcluded, expired]

theorem removalWins (probe : Bool) (excludedUntil now : Nat) :
    eligible ⟨false, probe, excludedUntil⟩ now = false := rfl

end HealthEvidence
```

Probeの結果とReplicaの実際の状態が食い違うと、受付可能なReplicaを除外したり、受付できないReplicaを候補に残したりします。登録済みで除外期限も過ぎたReplicaについて、Probeが現在の状態を正しく伝えれば候補と実際の状態が一致します。判定時刻と除外期限は変数です。

## 前章までの制御を含めたLean検証

過去のProbe結果で回復したReplicaが候補に見えない場合と、更新した結果で候補に戻る条件を比較します。候補に残ったReplicaは登録済みであることを、LBに渡すリストの定義から確かめます。Probeが実要求に必要な処理能力を表すかは、この性質を使う前提です。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.TrafficControl.staleProbeCanHideRecovery
#check Reliability.TrafficControl.entryMustStillBeRegistered
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

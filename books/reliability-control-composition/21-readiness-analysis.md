---
title: "21-2 合成・分析・検証 — Readyの意味を限定する"
---

:::message
STPAでStartup Check、Readiness、CB、Autoscalerの境界を調べます。Leanでは、依存先をReady条件にしたReplicaが依存先停止中に候補にならないことを状態で確認します。設計判断は[21-3 設計判断](./21-readiness-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L21-1 | 準備前のReplicaに要求が送られ、ユーザーが失敗する。 | H21-1　接続・Cache未準備のReplicaがReadyになる。 | SC21-1　Readyは対象経路の処理条件を満たした後だけtrueにする。 |
| L21-2 | 共有依存先の一時障害で提供可能な機能まで停止する。 | H21-2　継続的依存確認が全ReplicaをNot Readyにする。 | SC21-2　稼働中の依存障害はCB等へ委譲し、Readiness範囲を限定する。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Startup Check | 必須依存が起動可能 | 接続・設定の応答 | 初回Ready判定 |
| Readiness | Replicaが要求を処理可能 | Probe成功率 | LB候補への参加・離脱 |
| BFFのCB | サービスAの実障害 | 応答理由・遅延 | 新規送信の許可・遮断 |

AutoscalerはReady数と実流量を観測しますが、Readiness自身はReplica候補だけを制御します。

Startup Checkは初回の依存応答、ReadinessはLB候補への参加、AutoscalerはReady数と負荷を入力にする。CBは稼働後のサービスBの一時失敗を扱う。Process Modelが「プロセス起動済み」と「処理可能」を混同すると、Readyが早くなる。

## 3. UCAとLoss Scenario

### CA21-1　Readinessをtrueにする

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 接続・Cacheが準備済みなのに候補へ戻さない。 | H21-1 |
| 提供する | 必須依存の応答前にReadyを返す。 | H21-1 |
| 早すぎる・遅すぎる・順序が違う | Startup Check前にtrue、または復旧後も古いNot Readyを使う。 | H21-1、H21-2 |
| 早く止めすぎる・長く適用しすぎる | 任意依存の短い障害で全Replicaを外し続ける。 | H21-2 |

### CA21-2　Startup Checkを要求する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | サービスA・サービスBの必須接続を確認せず起動する。 | H21-1 |
| 提供する | 任意のサービスCまで必須にして候補を失う。 | H21-2 |
| 早すぎる・遅すぎる・順序が違う | Cache準備前に確認を終える、または循環依存で待ち続ける。 | H21-1 |
| 早く止めすぎる・長く適用しすぎる | 復旧済みのReplicaを再確認せずNot Readyに固定する。 | H21-2 |



LS21-1　新Replicaがプロセス起動だけでReadyとなり、CB解除直後にCold CacheからDBへ流量を送る。［CA21-1提供する／Startup観測欠落 → H21-1 → L21-1］
LS21-2　サービスBの一時障害を継続Readinessが検知し、サービスAの全Replicaを候補から外す。サービスAのCacheで返せる要求まで失う。［CA21-1長く適用しすぎる／依存範囲の誤認 → H21-2 → L21-2］
LS21-3　サービスAとサービスBが互いのReadyを待ち、最初から両方Not Readyの循環になる。［CA21-2早すぎる・順序違い／依存グラフ未観測 → H21-1 → L21-1］

## 4. Leanで確認した範囲

```lean
namespace Readiness

structure State where
  processUp : Bool
  dependencyUp : Bool

def ready (s : State) : Bool := s.processUp && s.dependencyUp

theorem dependencyOutageExcludesEveryReplica (replicas : List State)
    (sharedOutage : ∀ replica ∈ replicas, replica.dependencyUp = false) :
    ∀ replica ∈ replicas, ready replica = false := by
  intro replica member
  simp [ready, sharedOutage replica member]

theorem initializedReplicaIsReadyWhenDependencyIsHealthy (s : State)
    (initialized : s.processUp = true) (healthy : s.dependencyUp = true) :
    ready s = true := by
  simp [ready, initialized, healthy]

end Readiness
```

どのReplicaも同じ依存先の稼働をReadyの条件にすると、その依存先が停止したときに候補がなくなります。依存先を必須にするか、Cacheで代替できるかは、提供する機能ごとに判断します。

## 前章までの制御を含めたLean検証

Readyを返せるReplicaでも、不要な依存先の状態をReadyに含めると、その依存先だけの障害で候補を失います。採用構成では、Replica自身の準備と、その機能の提供に必要な依存条件を候補に反映します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ReplicaLifecycle.unrelatedFailureCanRemoveReadyReplica
#check Reliability.System.selectedReplicaComesFromAuthorizedCandidates
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

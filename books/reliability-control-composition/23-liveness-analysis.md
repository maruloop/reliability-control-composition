---
title: "23-2 合成・分析・検証 — Restartを復旧に使う条件"
---

:::message
Liveness、Readiness、CBを別の制御器としてSTPAで分析します。Leanでは、プロセス停止だけをLiveness失敗とする判定を確認します。設計判断は[23-3 設計判断](./23-liveness-decisions)へ進んでください。
:::

## 1. 目的、Loss、Hazard

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L23-1 | 再起動ループでサービスAの容量が失われる。 | H23-1　依存先の一時遅延をLiveness失敗として再起動する。 | SC23-1　Livenessはプロセスの進行不能に限定する。 |
| L23-2 | 処理可能なReplicaまで候補から外れる。 | H23-2　ReadinessとLivenessの観測を共有し全体を停止する。 | SC23-2　候補除外と再起動の責務を分離する。 |

## 2. 制御構造

| 制御器 | Process Model | Feedback | Action |
| --- | --- | --- | --- |
| Liveness Probe | プロセスが進行中 | 進行カウンタ | Restart要求 |
| Readiness | 要求経路を処理可能 | 受付Probe | LB候補から離脱 |
| Runtime | 再起動が復旧になる | 起動回数・時間 | プロセス再生成 |

依存先の遅延はサービスAのCBとReadinessへ渡し、Livenessの直接入力にはしません。

Liveness Probeはプロセスの進行を観測し、Restartを命じる。ReadinessはLB候補を制御し、CBは依存先への送信を制御する。Autoscalerは再起動中のReady数を観測する。Process ModelがDB遅延をプロセス停止と誤認すると、Cache消失が外乱になる。

## 3. UCAとLoss Scenario

### CA23-1　Liveness失敗を通知する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | デッドロックで進行しないReplicaを残す。 | H23-1 |
| 提供する | DB遅延やサービスB障害だけでRestartを要求する。 | H23-1 |
| 早すぎる・遅すぎる・順序が違う | 進行カウンタの更新前に失敗、または再起動ループ後に検知する。 | H23-1 |
| 早く止めすぎる・長く適用しすぎる | Cacheを消す再起動を連続し、復旧後も続ける。 | H23-1 |

### CA23-2　Readinessを下げる

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | Restart中のReplicaへ新規送信する。 | H23-2 |
| 提供する | Liveness失敗を全Replicaへ広げる。 | H23-2 |
| 早すぎる・遅すぎる・順序が違う | プロセス停止前に外さない、または復旧後も候補に戻さない。 | H23-1、H23-2 |
| 早く止めすぎる・長く適用しすぎる | 一時的な依存遅延で容量を長く失う。 | H23-2 |



LS23-1　共有DB遅延をLiveness失敗と判定して再起動し、Cache missが増えてDB遅延が続く。［CA23-1提供する／依存遅延と進行停止の観測混同 → H23-1 → L23-1］
LS23-2　再起動中のReady数低下をAutoscalerが負荷増加と解釈し、Cold Cache Replicaを追加する。［CA23-2提供しない／Restart状態のFeedback欠落 → H23-2 → L23-1］

## 4. Leanで確認した範囲

```lean
namespace Liveness

def dependencyAwareRestart (processProgress dependencyUp : Bool) : Bool :=
  !(processProgress && dependencyUp)

def restart (processProgress : Bool) : Bool := !processProgress

theorem dependencyOutageCanRestartAll (processProgress : Bool) :
    dependencyAwareRestart processProgress false = true := by
  simp [dependencyAwareRestart]

theorem restartFollowsLocalProgress (processProgress : Bool) :
    restart processProgress = true ↔ processProgress = false := by
  simp [restart]

end Liveness
```

同じ依存先の状態を全Replicaが再起動の判断に使うと、依存先の障害が全Replicaの再起動につながります。プロセスの進捗を個別に観測する方針では、再起動はそのプロセスの進捗に基づいて決まります。実際のProbeのタイムアウトや再起動回数、Cache再構築は含めていない。

## 前章までの制御を含めたLean検証

プロセスが進捗していても、共有依存先の状態をLivenessに含めると不要な再起動が起きます。進捗を原因にする判断に変え、再起動中はそのReplicaを候補から外すことを検査します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ReplicaLifecycle.deepLivenessCanRestartAProgressingProcess
#check Reliability.ReplicaLifecycle.excludesRestartingReplica
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

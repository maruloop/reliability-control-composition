---
title: "21-1 Startup CheckとReadiness — 安全に通信を受け入れる"
---

## 起動直後のReplicaへ送った要求が失敗する

サービスAの新しいReplicaが起動し、ポートを開いたとします。プロセスには接続できますが、必須設定の読み込みや共有DBへの最初の接続はまだ終わっていません。この状態でLBが候補に加えると、届いた呼び出しに失敗が返ります。サービスBが正常に応答していても、ユーザーはサービスAの情報が欠けたため集約結果を得られません。

送信先を選ぶには、新しいReplicaが起動したという情報に加え、その時点でどの要求を受け付けられるかを知る必要があります。

## Readinessで受付を始められることを伝える

Readinessは、プロセスが起動したかではなく、指定した経路の要求を受けられるかをLoad Balancerへ伝える信号です。サービスAのReplicaについて、接続プール、必須設定、必要なLocal Cacheが準備できたときだけReadyを返します。サービスBが任意の情報しか提供しないなら、サービスBの一時停止をサービスA全体のNot Ready条件にはしません。

```mermaid
flowchart LR
    Pod[Service A Replica] --> Startup[Startup Check]
    Startup --> Ready{Ready?}
    Ready -->|Yes| LB[Load Balancer]
    Ready -->|No| LB
    LB --> Request[User request]
```

## Startup CheckとReadinessを実装する

サービスAがサービスBの情報を必須とする経路だけ、Startup CheckでサービスBへの接続と設定を確認してからReadyにします。KubernetesではStartup Probeで初期化時間を許容し、Readiness Probeで候補参加を制御します。稼働後のサービスBの一時障害は、CBやFallbackが扱います。

Startup Probe、Readiness Probe、Liveness Probeは用途が異なります。[Kubernetes probes](https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/)

## この問題にStartup CheckとReadinessを適用する

- 第20章のScale Outで、ReadyになったばかりのReplicaへ送信してよい条件は何か。
- Readiness低下とLiveness再起動を混同していないか。
- 新ReplicaがReadyになった瞬間の実処理能力をどう保証するか。

### 代表的な設定例

サービスAのStartup Checkは接続プール、サービスBの必須参照、設定ファイルを順に確認し、最大30秒で失敗とします。Readinessは5秒間隔で3回連続成功したときにtrue、2回連続失敗でfalseにします。これはサービスAとサービスBを必須、サービスCを任意とする集約APIの例です。

この構成で、サービスBの一時障害をサービスA全体のNot Readyと扱うべきか、サービスCの任意情報をReady条件に含めるべきかが合成上の問いになります。

[21-2 合成・分析・検証へ進む](./21-readiness-analysis)

[21-3 設計判断へ進む](./21-readiness-decisions)

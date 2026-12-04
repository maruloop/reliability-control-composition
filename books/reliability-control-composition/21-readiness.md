---
title: "21-1 Startup CheckとReadiness — 安全に通信を受け入れる"
---

## Readinessを単独の実装として理解する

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

## 先行章との接点と、この章で確かめること

- 第20章のScale Outで、ReadyになったばかりのReplicaへ送信してよい条件は何か。
- Readiness低下とLiveness再起動を混同していないか。
- 新ReplicaがReadyになった瞬間の実処理能力をどう保証するか。

### 代表的な設定例

サービスAのStartup Checkは接続プール、サービスBの必須参照、設定ファイルを順に確認し、最大30秒で失敗とします。Readinessは5秒間隔で3回連続成功したときにtrue、2回連続失敗でfalseにします。これはサービスAとサービスBを必須、サービスCを任意とする集約APIの例です。

[21-2 合成・分析・検証へ進む](./21-readiness-analysis)

[21-3 設計判断へ進む](./21-readiness-decisions)

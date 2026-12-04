---
title: "24-1 Graceful ShutdownとConnection Draining — 安全にシステムから離脱する"
---

## Connection Drainingを単独の実装として理解する

Connection Drainingは、停止対象を新規送信の候補から外し、すでに開始した処理を猶予時間内に終わらせるGraceful Shutdownの手順です。接続を直ちに切るのではなく、新規受付停止、in-flight追跡、Deadline伝播、猶予期限、強制終了を順に行います。

```mermaid
sequenceDiagram
    participant AS as Autoscaler
    participant LB as Load Balancer
    participant R as Service A Replica
    participant B as BFF
    AS->>LB: remove endpoint
    LB->>R: drain signal
    R->>R: finish in-flight work
    R-->>B: response or deadline
    R->>R: close connections
```

## ShutdownとDrainを実装する

Drain開始後は新しい要求を受け付けず、既存要求には残りDeadlineを伝えます。期限を超えた処理はCancellationし、下流で処理が続く可能性を記録します。KubernetesではEndpointからの除外、preStop、termination grace periodの順序を設定します。[Pod lifecycle](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/)

## 第23章との接点と、この章で確かめること

- 第23章のRestartやScale Inが始まったとき、Drainの時間がユーザーのDeadlineとRetry予算を超えないか。
- Scale Inで処理能力を落とす間、サービスAの最小容量を守れるか。
- 遅延したEndpoint情報が新規送信を再びDrain中Replicaへ向けないか。

### 代表的な設定例

Drain開始から30秒は既存のサービスA・サービスB処理を待ち、残りDeadlineがない要求をCancellationします。サービスCは任意情報として先に省略し、Drain中のReplicaを通常障害と区別する理由コードをBFFへ返します。

[24-2 合成・分析・検証へ進む](./24-connection-draining-analysis)

[24-3 設計判断へ進む](./24-connection-draining-decisions)

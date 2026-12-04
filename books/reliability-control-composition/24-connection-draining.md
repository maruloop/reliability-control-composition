---
title: "24-1 Graceful ShutdownとConnection Draining — 安全にシステムから離脱する"
---

## Scale Inで実行中の処理を切断する

サービスAの需要が減り、AutoscalerがReplicaを1台減らすとします。そのReplicaへの新しい送信を止めた時点でも、すでに送っている呼び出しは残っています。そこで接続をすぐに切ると、処理が間もなく終わる呼び出しでもBFFは結果を受け取れません。サービスBの結果がそろっていても、ユーザーには集約結果が返りません。

BFFが失敗と判断してRetryすると、サービスAがすでに始めた処理と重なる場合があります。台数を減らしつつこの失敗を抑えるには、新しい送信を止める時点と、始めた仕事を終える時点を分ける必要があります。

## Connection Drainingで開始済みの呼び出しを終える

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

## この問題にShutdownとDrainを適用する

- 第23章のRestartやScale Inが始まったとき、Drainの時間がユーザーのDeadlineとRetry予算を超えないか。
- Scale Inで処理能力を落とす間、サービスAの最小容量を守れるか。
- 遅延したEndpoint情報が新規送信を再びDrain中Replicaへ向けないか。

### 代表的な設定例

Drain開始から30秒は既存のサービスA・サービスB処理を待ち、残りDeadlineがない要求をCancellationします。サービスCは任意情報として先に省略し、Drain中のReplicaを通常障害と区別する理由コードをBFFへ返します。

この構成で、新規送信停止と既存処理の完了をどう分け、停止理由をRetryの判断へどう伝えるかが合成上の問いになります。

[24-2 合成・分析・検証へ進む](./24-connection-draining-analysis)

[24-3 設計判断へ進む](./24-connection-draining-decisions)

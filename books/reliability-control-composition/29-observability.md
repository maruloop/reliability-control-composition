---
title: "29-1 Observability — 設計の前提を本番環境で確かめる"
---

## Observabilityを単独の実装として理解する

Observabilityは、Metrics、Logs、Tracesを使って、システム内部の状態を外部の信号から説明できるようにする実践です。OpenTelemetryで共通のTrace IDと属性を持たせ、BFF、サービスA、Replica、DBの境界を横断して観測します。[OpenTelemetry](https://opentelemetry.io/docs/)

```mermaid
flowchart LR
    System[System] --> Signals[Metrics Logs Traces]
    Signals --> Model[Process Model]
    Model --> Decision[Controller decision]
    Decision --> System
```

OpenTelemetryはメトリクス、ログ、トレースを統合して扱う標準です。[OpenTelemetry](https://opentelemetry.io/docs/)

## 仮定を観測契約にする

Offered loadはBFF入口、Admitted/RejectedはサービスA、Cache hit/missはReplica、DB遅延はDBが出します。Traceには拒否理由、世代、Drain状態、Deadlineを付け、信号の鮮度と欠損率も記録します。CBとAutoscalerは同じ失敗率を見ても意味が違うため、ダッシュボードを統合しつつ責務は分けます。

## 先行章へ適用すると何が見えるか

- 第20章の「CB前の需要」と第25章の「新旧理由コード」の仮定を、本番信号で反証できるか。
- メトリクスの遅れ・欠損・集約が判断を歪めないか。
- 異常を検出した後に、誰が設計を再評価するか。

### 独立した観測例

BFFはOffered loadとDeadline、サービスAは受付理由とReplica世代、サービスBは必須応答時間、サービスCは任意参照の欠損を出します。SREは信号の鮮度を確認し、サービス所有者はProcess Modelの仮定を更新します。

[29-2 合成・分析・検証へ進む](./29-observability-analysis)

[29-3 設計判断へ進む](./29-observability-decisions)

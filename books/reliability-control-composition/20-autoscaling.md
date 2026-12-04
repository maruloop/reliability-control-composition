---
title: "20-1 Horizontal Autoscaling — 需要に応じて処理能力を変える"
---

## 観測した負荷に応じてReplica数を変える

サービスAに届く需要は変動します。常に同じReplica数で運用すると、需要が増えたときの処理能力や、需要が減ったときの費用を調整できる範囲が限られます。Horizontal Autoscalingでは、Autoscalerが観測した負荷を使い、サービスAの望ましいReplica数を更新します。

たとえば現在のReplica数が10台、平均の観測値が120、目標値が80なら、単純な比例計算で `10 × 120 / 80 = 15` 台になります。実際に動き始める台数は、起動や準備にかかる時間にも左右されます。

```mermaid
flowchart LR
    A["Service A replicas"] -->|"Observed load"| C["Autoscaler"]
    C -->|"Desired replica count"| W["Workload controller"]
    W -->|"Add or remove replicas"| A
```

更新が速すぎると、前回増やしたReplicaの効果を観測する前にさらに増減することがあります。Stabilization Windowは過去の推奨値を判断に使う期間を定め、Scale Velocity Limitingは一定期間に増減できる台数を制限します。

## 代表的な実装

KubernetesのHorizontal Pod Autoscalerは、現在の台数と観測値、目標値から希望台数を求めます。Scale UpとScale Downの増減幅や、推奨値を参照する期間も設定できます。[Kubernetes — Horizontal Pod Autoscaling](https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/)

## CB、Rate Limiter、キャッシュと組み合わせるとき

BFFのCBがOPENになると、サービスAに届く流量が減ります。到着数を需要と見てReplicaを減らした後、CBが送信を再開したら、各ReplicaのRate Limiterにはどれだけ流れるでしょうか。逆にReplicaを増やした直後のLocal Cacheが空なら、同じ需要でも共有DBに届くリクエスト数は変わります。

[20-2 合成・分析・検証へ進む](./20-autoscaling-analysis)

[20-3 設計判断へ進む](./20-autoscaling-decisions)

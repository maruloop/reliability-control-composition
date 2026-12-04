---
title: "20-1 Horizontal Autoscaling — 需要に応じて処理能力を変える"
---

## 需要が増えても、固定された台数では受付能力が増えない

サービスAが10台のReplicaで動いており、一台あたり毎秒100件を受け付けられるとします。需要が毎秒600件の間は、受付上限まで余裕があります。ある時間帯にユーザーのリクエストが増え、サービスAへの需要が毎秒1,400件になると、LBが均等に送っても、サービスAが受け付けられるのは毎秒1,000件までです。

各Replicaが受付上限を守ると、処理できない分だけ正常な拒否が増えます。サービスBから情報が届いていても、BFFの集約APIが必要とするサービスAの情報を取得できないユーザーが出ます。需要の増減に応じて処理能力も変えるには、いつ何台を稼働させるかを判断する仕組みが必要です。

## Horizontal Autoscalingを導入する

Horizontal Autoscalingでは、Autoscalerが観測した負荷を使い、サービスAの希望Replica数を更新します。判断に使う指標と目標値を決め、現在の台数で目標を超えるときは台数を増やし、余裕が続くときは台数を減らせます。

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

## 既存の制御と組み合わせるときに問うこと

BFFのCBがOPENになると、サービスAに届く流量が減ります。到着数を需要と見てReplicaを減らした後、CBが送信を再開したら、各ReplicaのRate Limiterにはどれだけ流れるでしょうか。逆にReplicaを増やした直後のLocal Cacheが空なら、同じ需要でも共有DBに届くリクエスト数は変わります。

- CBが隠したユーザー需要をAutoscalerはどこで観測するべきでしょうか。
- Cold CacheのReplicaを追加した直後、サービスAとサービスBの必須処理を守るDB予算をどう制限するでしょうか。

[20-2 合成・分析・検証へ進む](./20-autoscaling-analysis)

[20-3 設計判断へ進む](./20-autoscaling-decisions)

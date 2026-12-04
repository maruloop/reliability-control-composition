---
title: "25-1 Rolling Update — 新旧の制御が混在する間も安全性を保つ"
---

## Rolling Updateを単独の実装として理解する

Rolling Updateは、サービスAの新Replicaを段階的に候補へ加え、旧ReplicaをDrainして置き換える方法です。更新中は新旧Replicaが同時に存在するため、Readiness、応答契約、Rate Limiter範囲を世代間で互換にします。

```mermaid
flowchart LR
    BFF[BFF] --> LB[Load Balancer]
    LB --> Old[Old Replica]
    LB --> New[New Replica]
    New --> Check[Compatibility Check]
    Old --> Drain[Connection Draining]
```

## Deploymentの更新順序を実装する

新ReplicaをReadyにする前に、サービスAの応答契約、Rate Limiterの範囲、CBが理由を解釈する規則を確認します。maxUnavailableで最低Ready数を守り、maxSurgeで新Replicaを少量だけ追加し、Slow Startで観測が安定した後に旧ReplicaをDrainします。Kubernetes DeploymentはmaxSurgeとmaxUnavailableで更新中のPod数を制御します。[Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/)

## 第24章との接点と、この章で確かめること

- 第24章のDrain中に新旧Replicaの応答意味が混在しても、CBは判断できるか。
- 更新速度、最小Ready数、Draining期限が同時に成立するか。
- 失敗した新Replicaを戻すとき、旧ReplicaのCacheと容量を再利用できるか。

### 代表的な設定例

maxUnavailableを0、maxSurgeを1とし、新Replicaを1台ずつ5%の重みから開始します。サービスAとサービスBの応答契約と各依存のCB分類を確認してから旧ReplicaをDrainし、サービスCの任意応答は互換性確認の対象から外しませんが失敗時は縮退します。

[25-2 合成・分析・検証へ進む](./25-rolling-update-analysis)

[25-3 設計判断へ進む](./25-rolling-update-decisions)

---
title: "25-1 Rolling Update — 新旧の制御が混在する間も安全性を保つ"
---

## すべてのReplicaを一斉に置き換えると、応答が途切れる

サービスAの実装を新しい版に更新するとします。旧版のReplicaを一斉に停止すると、既存の呼び出しをDrainできた場合でも、新版の準備ができるまで、BFFには新しく送れる先がありません。ユーザーがサービスAの情報を必要とする集約リクエストを送れば、その間は応答を返せません。

更新中の通信を維持するには、旧版が処理を続けている間に新版を準備し、受け入れられる数を確認してから旧版を外す必要があります。

## Rolling Updateで一部ずつ置き換える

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

## 新旧Replicaが同時に応答するとき、CBは何を観測するか

たとえば受付上限に達した旧版が理由を付けずに `503` を返し、新版は同じ拒否に理由を付けるとします。旧版への正常な拒否がサービスA向けCBの失敗として数えられ、観測窓の閾値を超えれば、新版に余力があってもサービスA全体への通信が止まります。

- 更新中に新旧Replicaから届く応答を、どの条件で同じ意味として扱えるか。
- 更新速度、最小Ready数、Draining期限が同時に成立するか。
- 失敗した新Replicaを戻すとき、旧ReplicaのCacheと容量を再利用できるか。

### 代表的な設定例

maxUnavailableを0、maxSurgeを1とし、新Replicaを1台ずつ5%の重みから開始します。サービスAとサービスBの応答契約と各依存のCB分類を確認してから旧ReplicaをDrainし、サービスCの任意応答は互換性確認の対象から外しませんが失敗時は縮退します。

この構成で、新旧Replicaの理由コードを同じCB観測窓へ入れてよいか、旧ReplicaをDrainする前に何を互換性として確認するかが合成上の問いになります。

[25-2 合成・分析・検証へ進む](./25-rolling-update-analysis)

[25-3 設計判断へ進む](./25-rolling-update-decisions)

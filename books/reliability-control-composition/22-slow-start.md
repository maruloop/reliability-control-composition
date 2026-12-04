---
title: "22-1 Cache WarmingとSlow Start — 新しいReplicaを安全に参加させる"
---

## ReadyになったReplicaへ一度に負荷が移る

サービスAの新しいReplicaはReadyになり、BFFからの呼び出しを受けられます。しかし、そのReplicaのLocal Cacheにはまだ値がありません。既存Replicaのhit率が95%なら、同じ100件を送ったときに既存Replicaが共有DBへ送るのは5件程度です。新しいReplicaで100件すべてがmissになれば、BFFの送信量が同じでもDBへ届く件数は増えます。

共有DBがその増加を処理できないと、サービスAの応答が遅れ、ユーザーは集約結果を待たされます。Readyになったことを観測した後にも、新しいReplicaへどのくらい流量を移せるかを判断する必要があります。

## Slow Startで段階的に流量を増やす

Slow Startは、候補に加わったHostへいきなり通常流量を送らず、重みを段階的に増やすLBの機能です。Readinessがtrueでも、サービスAのLocal Cacheが空、接続プールが未使用、共有CacheのKeyが局所的なら既存Replicaと同じ容量ではありません。

```mermaid
flowchart LR
    BFF[BFF] --> LB[Load Balancer]
    LB -->|Low weight| New[New Replica]
    LB -->|Normal weight| Old[Existing Replicas]
    New --> Cache[Cold Local Cache]
```

## Cache Warmingと重みの実装

最初に限定したKeyをWarmingし、Slow Startの重みを5%、10%、25%のように増やします。重みの更新にはCache hit率、Replicaのin-flight数、DB待ち時間、Rate Limiterの拒否を使います。経過時間だけで増やすと、Cache missによるDB遅延を見落とします。EnvoyのSlow Startは新しいHostへのトラフィックを段階的に増やす設定を提供します。[Envoy slow start](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/slow_start)

## この問題にCache WarmingとSlow Startを適用する

- Readinessがtrueになった直後のReplicaへ、何を根拠に5%から増やすか。
- Slow Startが完了する前にCBが遮断を解除しても安全か。
- 新旧ReplicaでRate Limiterの予算をどう分けるか。

### 代表的な設定例

新Replicaの初期重みを5%、30秒で25%まで増やし、DB待ち時間が50msを超えたら増加を停止します。サービスAとサービスBの必須処理を優先し、サービスCの任意参照はWarming中に省略できます。

この構成で、Readiness成功を通常容量と見なしてよいか、CB解除とSlow Startのどちらを先に進めるかが合成上の問いになります。

[22-2 合成・分析・検証へ進む](./22-slow-start-analysis)

[22-3 設計判断へ進む](./22-slow-start-decisions)

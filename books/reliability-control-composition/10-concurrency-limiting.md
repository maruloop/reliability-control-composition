---
title: "10-1 Concurrency LimitingとBulkhead — 共有リソースを保護する"
---

## Bulkheadとpermit accounting

BFFのサービスA向け送信枠を10件、サービスA自身の実行枠を6件とします。サービスAへの呼び出しは両方の枠を取得し、完了またはCancellation confirmationの後にサービスA側、BFF側の順に解放します。BFFのサービスB向け送信枠を分けると、サービスAの応答待ちがサービスB向けの枠まで占有することを防げます。集約APIが応答するにはサービスAとサービスBの両方の結果が必要です。通常のAdmission拒否は503と理由を返します。

```mermaid
flowchart LR
    BFF["BFF Bulkhead 10 permits"] --> A["Service A Bulkhead 6 permits"]
    BFF --> B["Service B Pool"]
    A --> Release["Release after completion confirmation"]
```

下位のpermitだけ解放して上位を保持すると、BFF枠が戻らず、逆順解放では新しい要求が先に下位を奪う競合が起きます。[Envoy circuit breaking](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking) [10-2 合成・分析・検証へ進む](./10-concurrency-limiting-analysis)

[10-3 設計判断](./10-concurrency-limiting-decisions)
選べる設定はBFF、サービスA、共有DBのpool容量、取得・解放順、Timeout後のconfirmation待ちです。BFF 10、サービスA 6、DB 4 permitsはモデル例で、証明済み設定ではありません。サービスA処理が確認前ならpermitを解放せず、サービスC任意処理は予約枠を越えたらSheddingします。

既存制御との接点は、サービスAとサービスBを必須、サービスCを任意とする集約APIです。TimeoutでBFF permitを先に解放してもサービスAの処理が残るため、Admission拒否503、実行中、Cancellation確認を別Feedbackとして扱います。

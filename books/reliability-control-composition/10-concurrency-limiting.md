---
title: "10-1 Concurrency LimitingとBulkhead — 共有リソースを保護する"
---

## 同じ送信量でも、応答が遅いと処理枠が埋まる

サービスAに毎秒100件を送り続けるとします。処理に20ミリ秒かかるときは、平均して同時に処理するのは2件程度です。同じ流量でも、応答を1秒待つようになると、同時に100件程度が待つことになります。

サービスAのRate Limiterが毎秒100件の受付上限を守っていても、待機に使うBFFのスレッドやコネクションは増えます。その待ちが共有枠を使い切ると、後から来たリクエストは処理を始められません。BFFがTimeoutで待つのをやめた後も、サービスAでは引き受けた処理が実行中であることがあります。新しい処理を始められるか決めるには、流量に加え、その時点で何件が枠を使っているかを知る必要があります。

## Concurrency Limitingで実行中の件数を制限する

Concurrency Limitingでは、新しい処理を始める前に、その処理が使う枠を取得します。枠を使い切っていれば、同時にこれ以上の処理を始めません。枠を再利用できるのは、その枠を使っている処理の終了を確認したときです。

たとえばBFFのサービスA向け送信に10枠、サービスA自身の実行に6枠、共有DBで追加処理に使える余力が4枠あるとします。各制御は、自分が守る資源の使用数を数えます。BFFの送信枠が空いていても、サービスAや共有DBにも空きがあることを確かめてから、その資源を使う処理を始めます。

## Bulkheadで使える枠の範囲を分ける

BFFの中で、サービスAへの送信とサービスBへの送信に別々の枠を用意できます。これにより、サービスAの応答待ちがサービスB向けの枠まで占有することを防げます。集約APIはサービスAとサービスBの両方を必要とするため、サービスB向けの枠を確保した上で、サービスAの処理も期限内に終える必要があります。

```mermaid
flowchart LR
    BFF["BFF"]
    BFF --> A["Service A call pool"]
    BFF --> B["Service B call pool"]
    A --> ServiceA["Service A execution slots"]
    B --> ServiceB["Service B execution slots"]
```

## 代表的な実装

Envoyには、上流クラスタへの接続数、保留中のリクエスト数、同時に処理するリクエスト数に上限を置ける設定があります。アプリケーションが使うDBの処理枠も制限するなら、その資源を使う箇所で枠を確認します。[Envoy — Circuit breaking](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking)

## BFFの待機終了とサービスAの処理終了をどう数えるか

BFFのTimeoutをそのままサービスAの処理終了とみなすと、サービスAの枠を使い続けている間に新たな試行を始められてしまいます。第2節では、各制御がどこで枠を取得し、どんな終了の確認で再利用できるか、Rate LimiterやRetryと組み合わせて考えます。[10-2 合成・分析・検証へ進む](./10-concurrency-limiting-analysis)

[10-3 設計判断へ進む](./10-concurrency-limiting-decisions)

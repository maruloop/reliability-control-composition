---
title: "2-1 Rate Limiting — 正常な拒否と障害を区別する"
---

## リクエストが集中すると、引き受けた処理まで遅れる

BFFの集約APIは、リクエストに必要な情報をサービスAから取得します。ある時間帯にサービスAへ処理能力を超えるリクエストが集中し、それをすべて受け付けると、実行枠が埋まって待ちが増えます。すでに引き受けた処理も資源を取り合い、ユーザーが集約結果を待てる時間に間に合わなくなることがあります。

サービスAでその周期に使える処理能力には限りがあります。追加の要求をどの時点まで引き受ければ、先に受け付けた処理を進められるでしょうか。

## サービスAが独自に受付を制御する

この状況に対して、サービスAのチームは、自分たちの処理能力を守るためにRate Limiterを導入します。受付件数を数え、上限に達したときは新しい要求の処理を始める前に拒否します。

## 何を見て受付を決めるか

この章のRate Limiterは、サービスA全体で一周期に受け付けた件数を数えます。予算が残っていれば受付を許可し、その時点で一件分の予算を使います。上限に達した後は追加のリクエストを拒否し、次の周期に入ると予算を補充します。

```mermaid
flowchart LR
    Request["Incoming requests"] --> Admission["Service A admission"]
    Limiter["Rate Limiter"] -->|"Admit or reject"| Admission
    Admission -->|"Admitted request count"| Limiter
    Admission -->|"Admitted"| Worker["Service A processing"]
    Admission -->|"Rejected"| Refusal["503 Service Unavailable"]
```

| 設定項目 | この章の例 |
| --- | --- |
| 制限の範囲 | サービスA全体 |
| 受付上限 | 一周期あたり100件 |
| 受付拒否の応答 | `503 Service Unavailable` |

一つの周期に250件が届くと、サービスAは100件を通し、超過した150件を `503` で拒否します。次の周期に入ると、また100件を受け付けられます。この例では `503` は、一時的な過負荷に対してサービスAが受付上限を守った結果です。[RFC 9110 §15.6.4](https://www.rfc-editor.org/rfc/rfc9110#section-15.6.4)

## 受付件数をどこで数えるか

サービスAを複数のReplicaで動かす場合は、受付上限をどの範囲で守るかに応じて、カウンターを置く場所を選びます。

| 方式 | 利点 | トレードオフ |
| --- | --- | --- |
| Global Counter | 全Replicaで受付件数を共有するので、サービスA全体の上限を守りながら、余っている予算をどのReplicaでも使える。 | 共有上限を厳密に守るには、受付時の上限確認と加算を調整する必要がある。共有ストアや別の制御器に依存する構成では、その応答時間や障害が受付に影響する。 |
| Local Counter | 各Replicaが自分の受付件数を数えるので、Replica間の通信を待たずに判断できる。 | Replicaごとに上限を割り当てるので、あるReplicaで余った予算を別のReplicaが使えない。各Replicaに同じ上限を置く場合、サービスA全体の上限はReplica数とともに変わる。 |

たとえばサービスAに二つのReplicaがあり、Local Counterでそれぞれ一周期に100件まで受け付けるとします。一方が100件を受け付け、もう一方にまだ余力があれば、送信先によって同じサービスAから成功と拒否が返ります。この差を送信先の選択に使うのが次章の題材です。

## 代表的な実装

サービスAの各ReplicaにEnvoyを一つずつ置く構成では、HTTP Local Rate LimitフィルターでReplicaごとに受付を制限できます。フィルターは既定でEnvoyプロセス内でトークンバケットを共有し、リクエストを一件通すごとにトークンを一つ使います。バケットの容量で一度に受け付けられる件数の上限を、補充数と補充間隔で継続して受け付けられるレートを決めます。トークンが尽きたときはリクエストを拒否し、`status` を `503` に設定すれば、この章と同じ応答を返せます。[Envoy — Local rate limit](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/local_rate_limit_filter)

サービスA全体で上限を共有する場合は、HTTP Rate Limitフィルターから外部のRate Limit Serviceに問い合わせます。各Envoyが同じ制限キー（ディスクリプター）を送り、Rate Limit Serviceがそのキーのカウンターを共有すれば、どのReplicaに届いたリクエストも同じ上限の対象になります。拒否の応答は `rate_limited_status` で `503` に設定できます。[Envoy — Global rate limit](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/rate_limit_filter)

## Circuit Breakerと組み合わせると何が起きるか

サービスAはBFFとは独立に、自分の受付を制御しています。BFFのサービスA向けCircuit Breaker（CB）は、5xxを失敗として数えます。サービスAのRate Limiterが返す正常な `503` も、初期のCBには失敗として届きます。

サービスAのキャパシティに余裕が戻った後でCBがその結果を評価すると、BFFはその余力を使えるでしょうか。第2節で、両方の制御がそれぞれの仕様どおりに働くときの遮断を確かめます。[2-2 合成・分析・検証へ進む](./02-rate-limiting-analysis)

設計上の結論から読む場合は、第3節に進めます。[2-3 設計判断へ進む](./02-rate-limiting-decisions)

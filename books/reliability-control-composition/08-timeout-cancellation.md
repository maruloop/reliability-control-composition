---
title: "8-1 TimeoutとCancellation — 待ち続けることをやめる"
---

## 応答が返らず、後から来たリクエストまで待たされる

BFFは、サービスAとサービスBの結果がそろうまで、集約APIの応答を返せません。サービスBの結果が届いていても、サービスAから応答がないと、BFFはサービスAを待つ間、処理に使う枠を占有します。同じ状態の呼び出しが増えると、後から来たリクエストを始めるための枠まで足りなくなります。

ユーザーが結果を待てるのが100ミリ秒で、サービスAの処理に300ミリ秒かかるとします。BFFが最後まで待つと、ユーザーが応答を使える時間を過ぎても、BFFとサービスAで仕事が続きます。

## TimeoutでBFFの待機を打ち切る

BFFはTimeoutを設け、決めた時間までに応答が届かなければ自分の待機を終了します。先ほどの例では、100ミリ秒で集約結果を返せないと判断し、ユーザーに期限切れを伝えます。

ここで打ち切ったのはBFFの待機です。サービスAが中止を知らなければ、BFFが応答を返した後も処理が続きます。BFFがそこで同じ操作を再試行すると、最初の処理と再試行がサービスAで重なることがあります。

## CancellationでサービスAの処理終了を求める

Cancellationでは、不要になった処理の中止をサービスAに伝えます。サービスA側では、実行中の処理が中止の通知を確認し、可能な場合は終了します。たとえば副作用を持つ処理を再試行したいときは、サービスAから同じ試行の終了を確認できてから判断します。

```mermaid
sequenceDiagram
    participant Client
    participant BFF
    participant A as Service A
    Client->>BFF: Aggregation request
    BFF->>A: Service A request
    BFF-->>Client: Timeout response at 100 ms
    BFF->>A: Cancellation request
    A-->>BFF: Cancellation confirmation or late completion
```

| できごと | 確認できること |
| --- | --- |
| BFFのTimeout | BFFがその呼び出しを待つのをやめた。 |
| Cancellationの送信 | BFFがサービスAに停止を依頼した。 |
| サービスAからの終了確認 | 対応する試行の処理が終了したことをサービスAが報告した。 |

## 代表的な実装

Envoyではルートや試行ごとにTimeoutを設けられます。gRPCではクライアントからCancellationを伝えられます。サーバー側で実行中の処理まで止めるためには、ハンドラーがその通知を確認し、自身の処理や下流の呼び出しを終了する必要があります。[Envoy — Timeouts](https://www.envoyproxy.io/docs/envoy/latest/faq/configuration/timeouts) · [gRPC — Cancellation](https://grpc.io/docs/guides/cancellation/)

## 待機の終了をRetryやCBがどう受け取るか

BFFの待機終了をRetryのきっかけにすると、同じ処理がサービスAに残ったまま新しい試行が始まり得ます。また、サービスAが受付時に返した正常な `503`、BFFのTimeout、サービスAで処理した後の失敗は原因がそれぞれ異なります。第2節では、中止や終了のどの確認があれば再試行を許可でき、どの結果をCBの判断に使えるかを調べます。[8-2 合成・分析・検証へ進む](./08-timeout-cancellation-analysis)

[8-3 設計判断へ進む](./08-timeout-cancellation-decisions)

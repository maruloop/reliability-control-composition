---
title: "8-1 TimeoutとCancellation — 待ち続けることをやめる"
---

## BFFの待機を閉じても、下流処理は残る

サービスAの処理に300 msかかる一方、BFFの集約APIの期限が100 msだとします。BFFはユーザーへの待機をTimeoutで閉じ、CancellationをサービスAへ送ります。しかしCancellation requestがworkerへ届くまで、サービスAはさらに処理を続けることがあります。BFFの空いたスロットだけを見てRetryを通すと、サービスA側のin-flightは増えます。Timeoutは待機終了、Cancellationは中止要求、確認応答は実処理終了という別のFeedbackです。

サービスAとサービスBの情報は必須、サービスCは任意です。通常のAdmission拒否は503と理由を返し、Timeout、Cancellation、処理後の失敗を別に記録します。[Envoy timeout and retries](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream)
選べる設定はBFF待機Timeout、下流Timeout、Cancellation方式、確認待ち期間、同一KeyのRetry抑制です。Timeoutは待機終了だけでworker終了を保証しません。サービスA処理300ms、BFF期限100msなら、confirmation前は同じKeyをRetryしませんが、別Keyの新規要求全体は止めません。

```mermaid
sequenceDiagram
    participant U as User
    participant BFF as BFF
    participant A as Service A
    U->>BFF: Aggregation request
    BFF->>A: Request with timeout
    BFF-->>U: Timeout response at 100 ms
    BFF->>A: Cancellation request
    A-->>BFF: Cancellation confirmation or late completion
```

確かめる問いは、Cancellation requestがapplicationへ届きconfirmationで実処理終了を確認できるか、Retryが古い処理と重ならないかです。[8-2 合成・分析・検証へ進む](./08-timeout-cancellation-analysis)

[8-3 設計判断](./08-timeout-cancellation-decisions)

既存制御との接点は、サービスAとサービスBを必須、サービスCを任意とする集約APIです。通常のAdmission拒否503、Timeout、Cancellation確認を別分類し、Retryが未完了処理を重ねないようにします。

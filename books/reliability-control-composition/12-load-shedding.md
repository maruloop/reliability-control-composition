---
title: "12-1 Load SheddingとPriority — 限られた処理能力を配分する"
---

## 枯渇する前に入口を守る

サービスAとサービスBを必須、サービスCを任意とするBFFの集約APIでは、すべての要求を通してから拒否すると共有スレッドと接続が枯渇します。Load Sheddingは、実行前のAdmissionで需要を落とし、サービスAとサービスBを必要とする重要な要求を守ります。

サービスAの共有処理容量を100同時実行とし、重要クラスには最低60、通常クラスには最低20、余り20を共有余力として予約します。重要クラスが空いていても通常クラスへ全量を貸すのではなく、通常クラスの最低20を残します。拒否は通常のAdmission拒否として理由付き503を返し、実行後の失敗と分けます。

```mermaid
flowchart LR
    BFF[BFF] --> Classify[Classify priority]
    Classify -->|Critical| CA[Service A admission: min 60]
    Classify -->|Normal| NA[Service A admission: min 20]
    Classify -->|Optional C| Shed[Shedding / partial response]
    CA --> B[Service B required]
```

## RetryとAdaptive Throttlingを同じFeedbackへつなぐ

Retryは理由付きAdmission拒否を再試行対象から外し、実行後の一時失敗だけを共有Budget内で再試行します。Adaptive Throttlingは、クラス別の受付率、in-flight、DB遅延を見て送信量を下げます。拒否率だけをサービス全体の失敗と解釈すると、通常クラスのSheddingが重要クラスまで絞るため、クラスを分けて観測します。

EnvoyのOverload Managerはリソース圧力に応じた保護を提供します。[Envoy overload manager](https://www.envoyproxy.io/docs/envoy/latest/configuration/operations/overload_manager/overload_manager)

## この章で確かめること

- 容量100の中で、重要60と通常20の最低保証を本当に守れるか。
- RetryとAdaptive Throttlingが同じ拒否を増幅しないか。
- サービスCの任意情報を省略しても、サービスAとサービスBの必須応答を返せるか。

[12-2 合成・分析・検証へ進む](./12-load-shedding-analysis)

[12-3 設計判断へ進む](./12-load-shedding-decisions)

既存制御との接点は、サービスAとサービスBを必須、サービスCを任意とする集約APIです。入口のLoad Sheddingは理由付き503として伝え、サービスAのAdmission、BFFのCB、Retryが同じ拒否を障害として増幅しないよう分類します。任意のサービスC情報は次章のPartial Responseへ引き継ぎます。

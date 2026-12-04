---
title: "12-1 Load SheddingとPriority — 限られた処理能力を配分する"
---

## 通常の要求だけで枠が埋まり、急ぐ処理を始められない

BFFの集約APIに通常クラスのリクエストが集中したとします。サービスAの同時実行上限を守っていても、空いた枠を順にすべて通常クラスに渡せば、その直後に届いた重要なリクエストは処理を始められません。BFFの共有枠にも、ユーザーにとって任意のサービスCの情報を取得するために使っているものがあります。

使える共有枠が少なくなると、どの処理も同じように受け付け続けることで、急ぐ処理にも時間が回らなくなります。すべての要求を実行前に選べるなら、優先して引き受ける処理に先に枠を残せます。

## Load Sheddingで新しい処理を選ぶ

Load Sheddingは、処理能力を超えるリクエストを、実行を始める前に減らす制御です。優先度を使う場合は、クラスごとに必要な処理枠を決めます。BFFでサービスAとサービスBの必須情報を取りに行く処理と、サービスCの任意情報を取得する処理も、残りの処理能力に応じて扱えます。

サービスAの共有処理容量を100枠とします。重要クラスには60枠、通常クラスには20枠をそれぞれ予約し、残り20枠はどちらのクラスでも使える枠とします。拒否は通常のAdmission拒否として理由付き503を返し、実行後の失敗と分けます。

```mermaid
flowchart LR
    BFF[BFF] --> Classify[Classify priority]
    Classify -->|Critical| CA[Service A admission: min 60]
    Classify -->|Normal| NA[Service A admission: min 20]
    Classify -->|Optional C| Shed[Shedding / partial response]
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

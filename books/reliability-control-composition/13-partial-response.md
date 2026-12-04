---
title: "13-1 Partial Response — 任意情報が欠けても応答を返す"
---

## サービスCの遅延が必須情報の応答まで止める

BFFはサービスAとサービスBから必須情報を取得し、必要に応じてサービスCの情報も集めます。サービスAとサービスBの情報が期限内にそろい、サービスCからだけ応答を得られなかったとします。集約APIがすべての項目をそろえてから返す仕様なら、BFFは不足したままでは成功応答を作れず、ユーザーはすでに取得できた必須情報も見られません。

## Partial Responseでそろった必須情報を返す

BFFの集約APIは、サービスAとサービスBの情報を必須、サービスCの情報を任意として返します。サービスCの応答が期限に間に合わなくても、必須情報がそろえば、欠損理由を示した部分応答をユーザーへ返します。これはサービスCの障害を成功として隠す仕組みではありません。

| 設定 | 例 |
|---|---|
| 必須 | サービスA、サービスB |
| 任意 | サービスC |
| 表示 | `degraded=true`、欠損サービス、判定時刻 |
| 期限 | 500 ms、返却予約20 ms |

```mermaid
flowchart LR
    Client["Client App"] --> BFF["BFF Aggregation API"]
    BFF --> CBA["Circuit Breaker A"] --> A["Service A"]
    BFF --> CBB["Circuit Breaker B"] --> B["Service B"]
    BFF --> CBC["Circuit Breaker C"] --> C["Service C"]
    A --> Controller["Partial Response Controller"]
    B --> Controller
    C --> Controller
    Controller --> Response["Complete or Partial Response"]
```

Partial Response Controllerは、必須性、完了結果、残り時間を入力にします。サービスAとサービスBのどちらかが欠けたときは部分応答にせず、サービスCだけが欠けたときに限り、欠損理由を応答へ付けます。GraphQLのnullable fieldはフィールド単位の欠損を表現する実装例です。[GraphQL Nullability](https://spec.graphql.org/October2021/#sec-Handling-Field-Errors)

## このプラクティスを既存制御と合成する問い

DeadlineがサービスCを未送信にした場合と、サービスCが実行後に失敗した場合を同じ欠損と扱ってよいでしょうか。前章までのCBやConcurrency Limitingが返す拒否理由は、部分応答の理由として保持できるでしょうか。第2節で分析します。[13-2 合成・分析・検証へ進む](./13-partial-response-analysis)

[13-3 設計判断](./13-partial-response-decisions)

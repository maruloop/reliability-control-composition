---
title: "14-1 FallbackとGraceful Degradation — 縮退した状態でも機能を提供する"
---

## サービスCの一時障害で任意情報が欠ける

前章のBFFは、サービスAとサービスBの必須情報がそろえば、サービスCが応答しないときにも部分応答を返します。たとえばサービスCが提供する概要だけが数分間欠けると、ユーザーは集約画面を開けても、その概要を確認できません。直近に取得した概要がユーザーの判断に使える場合は、その値で一部の情報を提供できます。

## Fallbackで使える代替情報を返す

サービスCの応答が得られないとき、BFFは直近の概要や業務上の既定値をFallbackとして返します。サービスAとサービスBは必須なので、Fallbackで置き換えません。代替値であること、取得時刻、許容年齢を応答に表示します。

| 設定 | 例 |
|---|---|
| 代替対象 | サービスCの概要 |
| 最大年齢 | 300秒 |
| 表示 | `fallback=true`、`originFetchedAt` |
| 失敗分類 | timeout、拒否、処理失敗を分離 |

```mermaid
flowchart LR
    Request["Aggregation Request"] --> Controller["Fallback Controller"]
    Controller --> C["Service C"]
    Controller --> Store["Fallback Store"]
    C --> Controller
    Controller --> Response["Response with fallback reason"]
```

Fallback Controllerは、サービスCの失敗理由と保存値の年齢を確認します。期限を超えた値は返さず、サービスCの復旧後に通常値へ戻せるよう、Fallback採用を通常成功とは別に記録します。[RFC 9110](https://www.rfc-editor.org/rfc/rfc9110)

## このプラクティスを既存制御と合成する問い

サービスCへのCB遮断はFallbackを選ぶ十分な理由でしょうか。Partial Responseの欠損をFallbackで埋めた結果を、CacheやRetryが通常の成功として再利用しないでしょうか。第2節で前章の制御との境界を分析します。[14-2 合成・分析・検証へ進む](./14-fallback-analysis)

[14-3 設計判断](./14-fallback-decisions)

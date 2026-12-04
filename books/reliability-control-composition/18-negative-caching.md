---
title: "18-1 Negative Caching — 繰り返す失敗の下流負荷を抑える"
---

## Negative Cachingを単独で導入する

サービスCが対象を存在しないと返したとき、BFFは404の意味を保ったまま、Keyごとに5秒だけ不存在を保存します。サービスAとサービスBの必須情報はNegative Cacheで置き換えません。作成イベントを受け取ったら対象Keyを無効化します。

```mermaid
flowchart LR
    Request["Request"] --> Cache["Negative Cache Controller"]
    Cache -->|"Negative hit"| NotFound["Not Found"]
    Cache -->|"Miss"| C["Service C"]
    C --> Cache
```

404の意味は[RFC 9110 §15.5.5](https://www.rfc-editor.org/rfc/rfc9110#section-15.5.5)に従います。Negative hit、origin 404、origin 5xxを別に観測し、404を障害成功率へ混ぜません。

## このプラクティスを既存制御と合成する問い

サービスCへのRate Limit拒否を404として保存すると、実在する情報を隠さないでしょうか。第17章のstale値とNegative Cacheが同じKeyに存在すると、どちらの意味を優先すべきでしょうか。第2節で拒否理由とCache状態の合成を分析します。[18-2 合成・分析・検証へ進む](./18-negative-caching-analysis)

[18-3 設計判断](./18-negative-caching-decisions)

---
title: "17-1 Stale-if-errorとStale-while-revalidate — 古いデータを使って障害に耐える"
---

## Stale-if-errorを単独で導入する

サービスCへの取得がtimeoutまたは処理失敗になったとき、BFFは通常TTLを超えた値を最大30秒だけ返します。これはサービスAとサービスBの必須情報を代替するものではなく、サービスCの任意情報に限定します。応答にはorigin時刻、年齢、stale理由を含めます。

```mermaid
flowchart LR
    Request["Request"] --> Policy["Stale-if-error Policy"]
    Policy --> C["Service C"]
    Policy --> Store["Stale Store"]
    Policy --> Response["Response with age and reason"]
```

正常時はstaleを返さず、サービスCが復旧した成功応答だけが通常Cacheを更新します。`stale-if-error`の考え方は[RFC 5861](https://www.rfc-editor.org/rfc/rfc5861)を参照します。

## このプラクティスを既存制御と合成する問い

CBのOPENによる未送信を、サービスCの実エラーと同じstale条件にしてよいでしょうか。第16章のorigin時刻を失うと、stale上限を検査できないのではないでしょうか。第2節でStale Cacheと既存のCache・CBを分析します。[17-2 合成・分析・検証へ進む](./17-stale-cache-analysis)

[17-3 設計判断](./17-stale-cache-decisions)

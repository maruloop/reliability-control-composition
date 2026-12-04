---
title: "15-1 Local CacheとShared Cache — 依存先への通信を減らす"
---

## 同じサービスCの読み取りが共有枠を繰り返し使う

BFFが集約APIの画面を返すたびに、サービスCから同じ概要を読み取るとします。その概要が変わらない間に画面が何度も開かれると、内容が同じでも毎回ネットワーク通信とサービスCの処理が発生します。その待ちがBFFの共有枠を使えば、後からサービスAとサービスBの情報を集めるリクエストまで待たされます。

## Cacheで以前の呼び出しの結果を再利用する

BFFはサービスCの読み取り結果をKeyとTTLで保存し、同じユーザー・機能の要求に再利用します。サービスAとサービスBの必須情報はCacheの有無にかかわらず取得契約を守り、サービスCだけをCache対象にします。

| 設定 | 例 |
|---|---|
| TTL | 60秒 |
| Key | ユーザー、機能、認可スコープ |
| hit | 保存値を返す |
| miss | サービスCを呼び出す |

```mermaid
flowchart LR
    Request["Request"] --> Cache["Cache Controller"]
    Cache -->|"Hit"| Response["Response"]
    Cache -->|"Miss"| C["Service C"]
    C --> Cache
    Cache --> Store["Cache Store"]
```

Cache Controllerは期限と認可境界を検査します。hit率はサービスCの現在の健全性ではありません。HTTPの再利用条件は[RFC 9111](https://www.rfc-editor.org/rfc/rfc9111)を参照し、アプリケーションのKey設計を別に管理します。

## このプラクティスを既存制御と合成する問い

Cache hitがサービスCへの観測を隠すとき、CBは何を健全性と判断できるでしょうか。Fallbackの代替値を通常Cacheへ保存すると、障害後にも古い結果を返さないでしょうか。第2節でCacheと既存のDeadline・CBを分析します。[15-2 合成・分析・検証へ進む](./15-cache-analysis)

[15-3 設計判断](./15-cache-decisions)

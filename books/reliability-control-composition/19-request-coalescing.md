---
title: "19-1 Request Coalescing — キャッシュ失効時の負荷集中を防ぐ"
---

## 同時missが同じサービスCの処理を重複させる

前章までのBFFはfresh値、stale値、negative結果をCacheで扱います。期限切れやmissが同じ時刻に到着すると、要求がそれぞれサービスCを呼び、同じKeyの処理が重複します。Replicaが増えると重複数も増え、サービスAとサービスBの必須情報を返す共有枠まで圧迫します。

## Request Coalescingで同じ取得結果を共有する

Cache missが同じKeyに同時到着したとき、BFFは一つのin-flight取得を作り、後続要求をその結果へ参加させます。Keyにはユーザー、機能、認可スコープ、バージョンを含め、サービスAとサービスBの必須情報を誤って共有しません。成功、404、Fallback、5xxは結果の型を保って配布します。

```mermaid
flowchart LR
    R1["Request 1"] --> Ctl["Coalescing Controller"]
    R2["Request 2"] --> Ctl
    Ctl -->|"One in-flight call"| C["Service C"]
    C --> Ctl
    Ctl --> Out["Shared result"]
```

Goの`singleflight`は同一Keyの重複関数呼び出しを抑える実装例です。[singleflight](https://pkg.go.dev/golang.org/x/sync/singleflight)。待機要求は自身のDeadlineを監視し、先頭要求の期限を無条件に共有しません。

## このプラクティスを既存制御と合成する問い

第15〜18章のCache結果をcoalescingするとき、FallbackやNegative Cacheを通常成功として全待機者へ配布しないでしょうか。第10章のpermitを一つのorigin取得に対応させても、Replicaごとのcoalescerが下流負荷を増やさないでしょうか。第2節で同時取得と既存のDeadline・permitを分析します。[19-2 合成・分析・検証へ進む](./19-request-coalescing-analysis)

[19-3 設計判断](./19-request-coalescing-decisions)

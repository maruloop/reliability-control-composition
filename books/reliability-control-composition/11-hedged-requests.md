---
title: "11-1 Hedged Requests — 遅いリクエストを待たない"
---

## 一部の遅い呼び出しが集約APIの応答を遅らせる

サービスAの多くの呼び出しは50ミリ秒程度で返る一方、一部はReplica内の待ちで800ミリ秒かかるとします。サービスBの結果が早く届いても、BFFの集約APIはサービスAの結果を待ちます。同じような待ちが重なると、後から来たリクエストにも影響します。

このとき、選んだReplicaが応答を返すまで、別のReplicaにまだ処理の余力があっても使えません。先の呼び出しが失敗してからRetryする方針では、失敗と分かるまで新しい試行は始まりません。

## Hedged Requestsで遅い処理を待つ時間を抑える

Hedged Requestsでは、先の呼び出しが一定時間のうちに返らない場合に、別のReplicaでも同じ操作を実行します。先に成功した結果を使います。追加の試行も処理枠を使うので、許可する範囲と追加試行の上限を決めます。

そこでBFFは、最初の試行が300msを超えて未完了なら、別Replicaへ一度だけHedged Requestを送ります。先に成功した応答を採用し、もう一方へCancellationを送ります。サービスAの読み取りは副作用を持たず、どちらの成功結果を使っても要件を満たすとします。書き込みや二重決済にはこの設定を適用しません。

```mermaid
sequenceDiagram
    participant BFF
    participant R1 as Service A Replica 1
    participant R2 as Service A Replica 2
    participant ServiceB as Service B
    BFF->>R1: Primary read (300ms hedge delay)
    BFF->>R2: Hedge read
    R2-->>BFF: First successful response
    BFF-->>R1: Cancellation
    BFF->>ServiceB: Required read
```

## 共有Budgetで試行数を制限する

RetryとHedgeを別々に許すと、1つのユーザー要求が最大で一次試行、Retry、Hedge、RetryのHedgeという4試行になります。BFFの下流呼び出しBudgetを1要求あたり最大2試行、サービスA向けの追加試行を全体で毎秒20件にします。Hedgeで成功したら、残りのRetryは消費しません。

| 条件 | 制御アクション |
| --- | --- |
| 300ms未満で応答 | 一次試行だけを採用 |
| 300ms超で未完了、Budgetあり | 別Replicaへ1回だけHedge |
| 失敗、Budgetあり、読み取りが冪等 | 残り1回をRetry |
| 成功またはCancellation確認 | 追加試行を開始しない |

Envoyのhedging設定には遅延、最大試行数、Cancellationの考慮が必要です。[Envoy upstream architecture](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream)

## この章で確かめること

- 末尾遅延を短くできても、共有Retry/Hedge BudgetとDB負荷を超えないか。
- Cancellationがサーバーまで届かないときの重複処理をどう扱うか。
- 読み取り・冪等性の前提がない要求を、Hedge対象から外せるか。

[11-2 合成・分析・検証へ進む](./11-hedged-requests-analysis)

[11-3 設計判断へ進む](./11-hedged-requests-decisions)

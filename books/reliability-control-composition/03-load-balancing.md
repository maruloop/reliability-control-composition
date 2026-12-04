---
title: "3-1 Load Balancing — 局所的な過負荷を全体へ波及させない"
---

## 余力が残っているのに、サービスAへの呼び出しが拒否される

サービスAでより多くの要求を受け付けるため、サービスAを二つのReplicaで動かします。どちらも、自分のRate Limiterで一周期に100件までを受け付けます。BFFからの呼び出しが片方に偏り、Replica 1がすでに100件を受け付け、Replica 2は20件だけを受け付けたとします。

次の呼び出しもReplica 1に送れば、Replica 1は上限を守って正常な `503` を返します。Replica 2なら残り80件の予算を使えます。その余力を使うには、BFFがサービスAのどのReplicaへ送るかを選ぶ必要があります。

## Load Balancerで送信先を選ぶ

Load Balancer（LB）は、サービスAの候補から呼び出し先を選びます。判断材料として使えるのは、LBに届いた候補情報、健全性の観測、どのReplicaがどんな応答を返したかです。この章の例では、受付の余力を示す情報が、Replicaを識別できる形で届く場合を考えます。

```mermaid
flowchart LR
    LB["Load Balancer"] -->|"Select endpoint"| Dispatch["Dispatch to Service A"]
    Dispatch --> R1["Service A Replica 1"]
    Dispatch --> R2["Service A Replica 2"]
    R1 -.->|"Admission feedback"| LB
    R2 -.->|"Admission feedback"| LB
```

Replica 2の受付余力を確認できれば、BFFの次の呼び出しをそちらへ送れます。すでに拒否された同じ呼び出しを再送する場合は、次章以降のRetryで決める条件と予算が必要です。ここでは次の呼び出し先を選ぶ場面に絞ります。

Replicaごとの予算に加え、全Replicaが共有するQuotaを置くこともあります。共有Quotaを使い切った場合は、Replica 2にローカルの予算が残っていても、追加の要求を受け付ける条件がそろいません。

## 振り分け方と観測の関係

| 方式 | 選び方 | 観測に関する条件 |
| --- | --- | --- |
| Round Robin | 候補を順番に選ぶ。 | 候補の処理能力と呼び出しの重さが近ければ、要求数を均等に配分しやすい。 |
| Least Request | 処理中の要求が少ない候補を優先する。 | LBが把握できる処理中件数を使う。ほかのLBから流れた要求や、要求ごとの重さはその件数だけで分からない。 |
| 重み付きの振り分け | 候補に設定した比率に応じて配分する。 | 受付能力の違いを重みに反映できる。新しいReplicaの起動直後など、能力が変わると重みを見直す必要がある。 |

方式を選ぶ前に、どの範囲の負荷を誰が観測できるかを考えます。たとえば、二つのBFFが独立にLeast Requestで候補を選ぶと、どちらからも余力があるように見えたReplicaに同時に送信することがあります。ReplicaごとのRate Limiterは、このときも自分の受付上限を守ります。

## 代表的な実装

Envoyでは、実際のリクエスト分布や処理状況に応じて、Round RobinやLeast Requestなどの方式を選べます。この章で使う受付余力の情報を判断に加えるには、応答の理由とReplicaの対応を観測できる構成が必要です。[Envoy — Load balancing](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/load_balancing)

## Rate LimiterとCBを組み合わせたとき

第2章のRate Limiterは、受付を断った理由を呼び出し元に伝えます。Replica単位の拒否として受け取れれば、LBはその情報を送信先の選択に使えます。BFFのCBは、サービスA全体への送信を制御します。ここで二つの制御の作用する範囲が重なります。

- 一部のReplicaから返った受付拒否を、サービスA全体の遮断理由にすると何が起きるでしょうか。
- LBの候補表が古く、回復したReplicaが残っていない場合はどうでしょうか。
- Replicaごとの受付余力と共有Quotaのどちらも制約になるとき、何を観測すべきでしょうか。

[3-2 合成・分析・検証へ進む](./03-load-balancing-analysis)

[3-3 設計判断へ進む](./03-load-balancing-decisions)

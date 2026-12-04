---
title: "4-1 Service Discovery、Health Checking、Outlier Detection — 通信先の健全性を判断する"
---

## 登録されたReplicaがリクエストを処理できなくなる

BFFのLoad Balancer（LB）は、サービスAの二つのReplicaから送信先を選びます。あるとき、サービスAのReplica 1では要求を扱う接続プールが枯渇し、応答のp99が2秒まで延びたとします。Replica 2は同じ要求に80ミリ秒程度で応答できます。送信先の一覧に両方が残っているため、LBはどちらにも送り続け、Replica 1に当たったユーザーは集約結果を待たされます。

接続先が分かっていても、そのReplicaが今リクエストを処理できるかは変化します。送信先を選ぶときに判断できるよう、候補とその状態を観測します。

## 候補の登録と現在の状態を観測する

この章では、候補の登録、能動的なProbe、実際に送った要求の結果という三つの情報を使います。

| プラクティス | 得る情報 | 判断への使い方 |
| --- | --- | --- |
| Service Discovery | 登録されたReplicaの識別子と接続先。 | 候補を追加・削除する。登録を失ったReplicaは、最後のProbeが成功していても候補から外す。 |
| Health Checking | 定期的に送ったProbeの結果。 | 到達できるか、Probeが確認した条件がそろっているかを判断する。 |
| Outlier Detection | Replicaごとの実際の呼び出し結果。 | 失敗が集中しているReplicaを一時的に候補から外す。 |

```mermaid
flowchart LR
    Discovery["Service Discovery"] -->|"Registered endpoints"| LB["Load Balancer"]
    Probe["Active Probe"] -->|"Probe results"| LB
    Requests["Calls to Service A"] -->|"Outcomes by replica"| Outlier["Outlier Detection"]
    Outlier -->|"Temporary exclusion"| LB
    LB -->|"Choose endpoint"| Requests
```

## Probeと実際の呼び出しで違う結果が返るとき

冒頭の例で、管理用のProbeが別の接続を使う場合は、接続プールが枯渇したReplica 1もProbeに `200` を返せます。この状態は到達性を確かめるProbeに加え、実際の要求が返るまでの時間を観測すると見つけられます。

たとえば、この構成でLBがReplica 1への連続5件のTimeoutを観測したら、30秒間候補から外すとします。除外中もHealth Checkは状態を確認できます。除外期間が過ぎ、登録と準備の条件もそろった場合は再び候補に入れ、戻した後の実要求も観測します。

| 設定 | この例で決めること |
| --- | --- |
| Probeで確認する対象 | 到達性と、Replicaが要求を受け付けるための準備。 |
| Probeの間隔と確定条件 | 何秒おきに測り、何回失敗すると判定を変えるか。 |
| 除外条件と期間 | 実要求のうちどの結果を数え、どの時点まで候補から外すか。 |

Probeの頻度を上げると候補情報を早く更新できますが、Probe自体が処理能力を使います。実要求の結果を使う場合は、通信が少ないReplicaからは判断に必要な件数が集まるまで時間がかかります。サービスAが受付予算を守るために返した正常な `503` は、受付後の処理失敗と区別します。

## 代表的な実装

Envoyは定期的なHTTP Health Checkや、実際の通信結果を使って送信先を一時的に外すOutlier Detectionを提供します。確認するProbe、連続失敗数、除外期間を設定できます。本章の設定は、制御の結果を比べるための例です。[Envoy — Health Checking](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/health_checking) · [Envoy — Outlier Detection](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/outlier)

## LBの候補とCBの遮断はどう関係するか

LBがサービスAのReplica 1だけを候補から外しても、Replica 2が使える場合はサービスAへの送信を続けられます。ところが候補の更新が遅れたり、同じProbe設定によりすべてのReplicaが失敗と観測されたりすると、BFFはサービスAの情報を返せなくなります。LBの候補と、サービスA向けCBの遮断に使う観測がどこで食い違うかを次の節で調べます。[4-2 合成・分析・検証へ進む](./04-health-checking-analysis)

[4-3 設計判断へ進む](./04-health-checking-decisions)

---
title: "23-1 Liveness Control — 自動再起動による障害の悪化を防ぐ"
---

## プロセスが起動したまま、実行中の処理を進められない

サービスAのあるReplicaで、処理を進めるスレッドがデッドロックを起こしたとします。プロセスは起動したままなので、プロセスの有無を確認しても異常に気づけません。Health Checkで候補から外せても、処理を進められない状態が続けば、そのReplicaの処理能力は戻りません。

別のReplicaが要求を受ける間に、止まったプロセスの状態を確認し、自動で復旧を試すには、プロセス自身が仕事を進めているかを観測する必要があります。

## Livenessでプロセスの進捗を確認する

Livenessは、プロセスの主要ループが進行しているかを監視し、進行不能ならRuntimeへ再起動を依頼する信号です。たとえば共有DBの応答が一時的に遅くても、プロセスが要求の待機や拒否を処理できている間は再起動を求めません。

```mermaid
stateDiagram-v2
    [*] --> Starting
    Starting --> Ready: dependencies prepared
    Ready --> NotReady: cannot serve this path
    NotReady --> Ready: capacity recovered
    Ready --> Restarting: process deadlock
    Restarting --> Starting
```

## ProbeとRestartを実装する

ReadinessはLB候補から外す判断、Livenessはプロセスを再起動する判断として分けます。KubernetesのLiveness Probeは失敗回数と期間を設定し、短い外部遅延で再起動しないようにします。再起動後はStartup CheckとWarmingをやり直します。KubernetesはLiveness失敗時にコンテナを再起動します。[Container probes](https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/)

## 再起動が、CacheやReadinessの判断をどう変えるか

依存する共有DBの応答をLiveness判定の条件に入れると、DBが遅いだけでサービスAのReplicaが一斉に再起動し得ます。再起動したReplicaはLocal Cacheを失うため、復旧のための再取得で、再び共有DBの負荷が増えます。

- 第22章のWarmingで作ったCacheを再起動が消すとき、復旧効果と負荷を比較できるか。
- Liveness失敗の閾値と観測遅延が再起動ループを作らないか。
- 再起動中のReplica数とサービスAの最小容量を守れるか。

### 代表的な設定例

イベントループの進行カウンタを10秒間隔で確認し、3回連続で更新されない場合だけRestartを依頼します。サービスAとサービスBの必須処理が遅いだけではRestartせず、サービスCの任意参照は独立して縮退させます。

この構成で、依存先の遅延とプロセスの進行不能をどう区別し、再起動中のReplicaをサービスAの送信先から外す条件をどう定めるかが合成上の問いになります。

[23-2 合成・分析・検証へ進む](./23-liveness-analysis)

[23-3 設計判断へ進む](./23-liveness-decisions)

---
title: "23-1 Liveness Control — 自動再起動による障害の悪化を防ぐ"
---

## Livenessを単独の実装として理解する

Livenessは、プロセスの主要ループが進行しているかを監視し、進行不能ならRuntimeへ再起動を依頼する信号です。サービスBの障害、DBの一時的な遅延、Rate Limiterの正常拒否は、プロセスが進行している限りLiveness失敗ではありません。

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

## 第22章との接点と、この章で確かめること

- 第22章のWarmingで作ったCacheを再起動が消すとき、復旧効果と負荷を比較できるか。
- Liveness失敗の閾値と観測遅延が再起動ループを作らないか。
- 再起動中のReplica数とサービスAの最小容量を守れるか。

### 代表的な設定例

イベントループの進行カウンタを10秒間隔で確認し、3回連続で更新されない場合だけRestartを依頼します。サービスAとサービスBの必須処理が遅いだけではRestartせず、サービスCの任意参照は独立して縮退させます。

[23-2 合成・分析・検証へ進む](./23-liveness-analysis)

[23-3 設計判断へ進む](./23-liveness-decisions)

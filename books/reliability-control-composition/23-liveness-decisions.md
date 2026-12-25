---
title: "23-3 設計判断 — 再起動を最後の制御にする"
---

## 観測と前提

DB遅延はサービスAの処理を遅くするが、プロセスの進行を止めるとは限りません。Z3Pyでは、Livenessはイベントループ等の進行だけを見て、依存障害はReadiness、CB、Fallbackで扱う。進捗と需要の観測が正確であることが前提です。再起動でLocal Cacheが消えることを容量計画に含めます。

## 今回の設計判断

Liveness失敗はデッドロックやプロセス停止に限定し、短いタイムアウトでは再起動しない。再起動時はReadinessをfalseにし、残る容量が需要を満たす場合だけRestartを実行する。容量が足りない場合は確保後に再判断し、WarmingとSlow Startを再実行する。再起動回数、Cache再構築、Ready数をAutoscalerと同じダッシュボードで追う。

### 残る課題と採用条件

Livenessはプロセス進行だけを対象にし、サービスAとサービスBの依存遅延はCBまたはReadinessへ渡します。Restart後のCold Cacheと最小Replica数を容量計画へ含め、サービスCの任意参照は再起動理由にしません。

| 条件 | 制約と実務上の対処 |
| --- | --- |
| デッドロックをProbeが検知できない。 | 外形監視と処理進行カウンタを追加する。実装方式はランタイムに依存する。 |
| 再起動で容量が不足する。 | Restartを延期して容量を確保する。次章のDrainと組み合わせる。 |
| Cache再構築が長い。 | Ready前のWarmingと共有DB Budgetを設定する。 |

## 次章へ

Replicaを減らすときも、実行中の仕事を守らなければなりません。次章ではConnection Drainingを導入します。[24-1 停止するReplicaから接続を抜く](./24-connection-draining)

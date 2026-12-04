---
title: "25-3 設計判断 — 世代をまたいで観測の意味を保つ"
---

## 観測と前提

更新中は旧Replicaと新Replicaが同じLB候補にいる。両世代がRate Limiterの範囲、拒否理由、Readinessの意味を共有しないと、BFFのCBは観測を合成できない。今回の前提は、契約を先に互換化し、新Replicaを少量から加えることである。

検証では同じ分類値を同じ意味として扱う場合だけ一致を確認した。HTTP応答、時系列、実環境の更新速度は別途検証する。

## 今回の設計判断

新ReplicaをReadyにする前に、理由コード、タイムアウト、Rate Limiter範囲、Probeの契約を確認する。maxUnavailableを0または事業上許容できる最小値にし、新ReplicaをSlow Startで加え、観測が安定してから旧ReplicaをDrainする。Rollbackも同じ契約検査を通す。

### 残る課題と採用条件

新旧ReplicaでサービスAの拒否理由、サービスB必須応答、各依存のCB分類を互換にします。maxUnavailable 0、maxSurge 1、Slow Start 5%を初期条件とし、契約検査と観測が安定するまで旧ReplicaをDrainしません。

| 条件 | 制約と実務上の対処 |
| --- | --- |
| 新旧の拒否理由が異なる。 | CBの分類を世代別に保持し、互換確認が済むまで全体の失敗率に混ぜない。 |
| 更新中にDB負荷が上がる。 | Slow Startと共有DB Budgetを維持し、更新速度を落とす。 |
| RollbackでCacheが再びColdになる。 | 旧Replicaを直ちに削除せず、Ready数とCache状態を確認する。次章で制御相互作用を総合する。 |

## 次章へ

ここまでの制御は、CB、Autoscaler、Readiness、Slow Start、Liveness、Drain、Rolling Updateとして個別に責務を持たせました。次章では、これらが同時に動くときの制御相互作用を分析します。[26-1 制御相互作用を検証する](./26-control-interactions)

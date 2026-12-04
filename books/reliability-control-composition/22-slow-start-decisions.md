---
title: "22-3 設計判断 — 重みを容量の観測に合わせる"
---

## 具体例と検証結果

DB Budgetを100 RPS、提供需要を1000 RPSと置くと、Cold Cacheへの重み20%は200 RPSで過剰です。Leanでは、提供需要に対する配分の重みから、Cold Cacheへの流量をDB Budgetの範囲内に収める条件を確認しました。実装ではhit率、in-flight、DB待ち時間、Rate Limiter拒否を確認します。

- Readiness成功だけでは通常重みを与えない。
- DB遅延が上がれば重み増加を止める。
- 回復後は段階的に重みを増やし、上限に達しなければ使い続ける。

## 今回の設計判断

LBにSlow Startを置き、初期重みをDB Budgetから逆算する。サービスAのAutoscalerは新旧Replicaを合算した負荷だけでなく、Cache missを観測する。Rate Limiterの局所拒否が増えた場合は、Scale Outと重み増加を同時に進めず、原因を切り分ける。

### 残る課題と採用条件

サービスAの新ReplicaはReadiness成功後も初期5%重みで参加し、DB待ち時間とCache hit率を満たしたときだけ増量します。サービスB必須処理の容量を先に確保し、サービスCはWarming中に省略可能とします。

| 条件 | 制約と実務上の対処 |
| --- | --- |
| Hot Keyだけmissが集中する。 | 全体RPSで安全と判断せず、Key・Partition別のBudgetを設ける。後の制御相互作用で検討する。 |
| Slow Startが長く可用性を下げる。 | 復旧時間とDB保護を比較し、段階の上限を運用で変更できるようにする。 |
| LBの重み更新が遅い。 | 遅延をProcess Modelに含め、急な増加を避ける。次章の再起動でも扱う。 |

## 次章へ

通信量を抑えても、プロセス自体が進行しないReplicaは残ります。次章ではLivenessとRestartの境界を定めます。[23-1 生きていることと働けることを分ける](./23-liveness)

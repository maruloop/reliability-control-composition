---
title: "28-1 SLOとError Budget — どこまで保証するかを決める"
---

## SLOとError Budgetを単独で使う

SLOは、ユーザーが期待する機能結果を測る目標です。Error Budgetは、SLOを下回ってよい失敗の余地を変更や信頼性投資の判断へ変換します。たとえばサービスAとサービスBを必須とする集約APIの可用性99.9%を30日で測るなら、許容される失敗時間を先に計算します。

```mermaid
flowchart LR
    Need[User need] --> SLO[SLO]
    SLO --> Budget[Error Budget]
    Budget --> Choice[Control investment]
    Choice --> Risk[Accepted residual risk]
```

Google SREの[Error Budget](https://sre.google/sre-book/embracing-risk/)は、信頼性と変更速度を同じ判断に置くための枠組みです。

## 代替案を比べる実装

サービスAの情報が必須の要求には高い可用性を割り当て、任意情報はPartial Responseを許容します。SLOダッシュボードに機能別成功率、Error Budget消費、変更履歴を置き、DB Hotspotを防ぐ追加容量案、最大流量を制限する案、計測へ投資する案を比較します。Google SREの[Error Budget](https://sre.google/sre-book/embracing-risk/)を参照します。

## 先行章へ適用すると何が見えるか

- 第20章のCold CacheによるDB負荷を、追加容量費用とユーザー機能のSLOで比較できるか。
- Error Budgetを使う変更と、残すリスクを誰が承認するか。
- 保証の不足を受容する条件と再評価時点を明文化できるか。

### 独立した判断例

30日SLOを99.9%とする集約APIでは、サービスAまたはサービスBの必須応答が欠けた時間をBudget消費として数えます。サービスCの任意応答を省略してSLOを守れるなら、追加容量ではなくPartial Responseを選ぶ、という判断を記録します。

[28-2 合成・分析・検証へ進む](./28-risk-acceptance-analysis)

[28-3 設計判断へ進む](./28-risk-acceptance-decisions)

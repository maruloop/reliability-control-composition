---
title: "26-1 相互作用の分析 — 観測・範囲・適用時点のずれを見つける"
---

## 相互作用の分類法を単独で使う

制御機構の相互作用は、ある制御器のアクションが別の制御器の入力、対象範囲、実行時点、共有資源、責務を変える現象です。分類表を先に作り、各行に観測者と作用者を置くと、機構名に依存せず設計レビューできます。

```mermaid
flowchart LR
    A[Controller A] -->|Action changes meaning| B[Controller B]
    B -->|Feedback changes| A
    A -->|Scope| R[Shared resource]
    B -->|Timing| R
```

STAMP/STPAのControl StructureとUCAを使い、観測の意味、作用範囲、時間、共有資源、責務の五つに分類します。[STPA Handbook](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf)

## 何を分類するか

| 分類 | 先行章の例 | 観測者と作用者 |
| --- | --- | --- |
| 意味 | 正常な `503` と障害 | BFFのCBが観測し、サービスAのRate Limiterが返す |
| 範囲 | Replica局所拒否とサービス全体遮断 | LBが選び、CBが遮断する |
| 時点 | CB解除とCold Cache | Autoscalerが観測し、LBが重みを変える |
| 資源 | DrainとRetry | Replicaが停止し、BFFが再送する |
| 責務 | ReadinessとLiveness | Probeが判定し、LBまたはRuntimeが作用する |

## 先行章へ適用すると何が見えるか

- 第25章の旧Replicaの理由なし `503` と新Replicaの理由付き拒否は、観測の意味をどう変えるか。
- 同じ共有資源へ作用する制御の順序を説明できるか。
- 分類が設計レビューのチェックリストになるか。

### 独立した利用例

新しい制御を追加するレビューでは、まず「観測の意味」「範囲」「時点」「共有資源」「責務」を1行ずつ埋めます。たとえば設計者はCBの失敗率を観測し、運用者は遮断を承認し、サービスAの所有者は拒否理由を公開する、と役割を分けて記録します。

[26-2 合成・分析・検証へ進む](./26-control-interactions-analysis)

[26-3 設計判断へ進む](./26-control-interactions-decisions)

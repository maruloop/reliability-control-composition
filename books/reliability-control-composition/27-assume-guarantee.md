---
title: "27-1 Assume-Guarantee Reasoning — 局所保証を合成する"
---

## Assume-Guarantee契約を単独で使う

Assume-Guarantee Reasoningでは、コンポーネントが置く前提（Assumption）と、その前提の下で守る保証（Guarantee）を別の欄に書きます。たとえば受付器が「カウンタ更新は原子的」と仮定し、「受付済み件数は容量以下」と保証する形式です。安全制約の書き方は[安全制約の記述](https://zenn.dev/kokeshim0chi/articles/lean-safety-constraint-build-error)を参照します。

## 小さな実装例を契約にする

| 制御器 | Assume | Guarantee | 観測者／作用者 |
| --- | --- | --- | --- |
| CB | 応答理由が分類可能 | 障害送信を遮断 | BFFが観測・送信を作用 |
| Rate Limiter | 受付と予算更新が原子的 | 受付済み上限を超えない | サービスAが両方を作用 |
| Readiness | 必須準備状態が測れる | 準備前を候補にしない | Replicaが報告、LBが作用 |
| Slow Start | DB Budgetが観測できる | 新Replica流量を制限 | LBが作用、DBが観測 |

## 先行章へ適用すると何が見えるか

- 第20章のCB遮断で低くなった流量をAutoscalerが観測すると、どの前提が壊れるか。
- 前提違反を誰が観測し、どの作用で止めるか。
- 合成後の安全制約を、局所保証より明確に書けるか。

### 独立した契約例

「サービスAのAdmission更新が原子的なら、受付済み件数は容量以下」という契約をレビュー表に置きます。サービスAの実装者が前提を測り、BFFの設計者が保証の利用範囲を記録し、変更承認者が前提違反時の扱いを決めます。

[27-2 合成・分析・検証へ進む](./27-assume-guarantee-analysis)

[27-3 設計判断へ進む](./27-assume-guarantee-decisions)

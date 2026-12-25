---
title: "19-3 設計判断 — まとめる範囲と待機の期限を決める"
---

## 検証結果

Z3Pyでは、共有範囲内の登録が原子的で、Keyと待機者の観測が正確である条件を置きます。

- 同一Keyの取得を共有すると、待機者が残る間は共有処理を取り消さない。
- 後続要求は、先頭要求のDeadline後でも、自身のDeadline内なら結果を受け取れる。
- Replica内のcoalescingは、Replica数に比例したorigin負荷を残す。

## 今回の設計判断

Keyはユーザー、機能、認可スコープ、データバージョンで構成します。in-flightには共有するoriginのDeadlineを設定し、待機要求は自分のDeadlineを個別に監視します。originの5xxは通常Cacheに保存せず、CBには一つの実処理失敗として伝えます。404は第18章のnegative entryとして保存します。

| 責務 | 成立条件 |
| --- | --- |
| Coalescing Controller | Keyごとに一つのorigin処理を管理する。 |
| Deadline Controller | 待機者を個別に期限切れにする。 |
| Cache Controller | 成功・404・Fallback・失敗を異なる型で保存する。 |

### 残る課題

| 条件 | 制約と後の話題 |
| --- | --- |
| Replicaが増える | 共有coalescingまたは下流Budgetを検討する。第20章のAutoscalingで扱う。 |
| originの一つの失敗が多数へ伝播する | Partial Responseとstaleの適用範囲を定義する。 |
| Leaseが切れて重複取得する | Lease更新と障害時の安全な解放を検証する。 |

## 次章へ

ここまでで、送信、受付、時間、応答品質、Cache、同時取得を制御しました。第20章では、CBが送信を止めた観測をAutoscalerがどう受け取り、Replica数とCache状態を変えて再び負荷を生むかを扱います。[20-1 自動スケールの連鎖を制御する](./20-autoscaling)

採用条件は、Keyごとにorigin取得を一つにし、待機者は自身のDeadlineを監視し、5xxを通常Cacheへ保存しないことです。Replica間で原子的な共有登録を実装できるかは未検証として第20章へ残します。

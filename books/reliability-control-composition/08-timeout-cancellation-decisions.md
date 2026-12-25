---
title: "8-3 設計判断 — 終了確認をRetryの条件にする"
---

## 検証結果

- BFFの待機終了だけでは、サービスAの処理終了を意味しません。
- confirmation前のRetryは旧処理と重なり得ます。
- Admission拒否、Timeout、処理後の失敗を分離しないとCBとRetryが誤反応します。

## 単独で追える判断

サービスAの処理が300ms、BFFの期限が100msなら、BFFの待機終了だけではサービスAの実処理終了を意味しません。Cancellation confirmationを受ける前のRetryは、同じKeyを二重に更新し得ます。したがって「Timeoutしたら即Retry」ではなく、「TimeoutしてCancellationを送り、終了確認を得るまで同じKeyを抑制する」と判断します。

第2節のZ3モデルは、待機終了、Cancellationの配送とworkerによる適用、confirmationを分けて確認します。配送にかかる時間、workerがいつ応じるか、分散ロックは検証範囲外です。

## 採用する責務

BFFはユーザー待機とCancellation requestを管理し、サービスAはapplicationでキャンセルを確認し、終了時にconfirmationを返します。confirmationがない間は同じKeyへのRetryを抑え、別Keyの独立した要求だけを許可します。サービスAの通常Admission拒否は理由付き503です。

サービスAとサービスBは必須依存、サービスCは任意依存です。BFFはTimeout、Cancellation送信、confirmation、Admission拒否503を別FeedbackとしてCBへ渡します。サービスAはconfirmationを返せない処理を別のin-flight上限へ置きます。

### 残る課題

| 条件 | 対処 |
|---|---|
| confirmationが遅い | サービスAのin-flight上限を置く。第10章へつなぐ。 |
| 残り時間が下流に伝わらない | Deadlineを伝播する。第9章で扱う。 |
| 任意のサービスCが遅い | 部分応答へ縮退する。第13章で扱う。 |

## 次章へ

Timeout値だけでは、下流が使える残り時間を判断できません。次章でDeadlineを伝播し、送信しない判断とCB・probeの観測対象を分けます。[9-1 残り時間を下流へ伝える](./09-deadline-propagation)

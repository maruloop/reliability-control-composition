---
title: "10-3 設計判断 — 容量の責務とpermitの寿命をそろえる"
---

## 検証結果

- 6 permitsに7件を通す規則は安全制約を満たしません。
- completionまたはconfirmation後のreleaseだけが、実処理継続とのずれを減らします。
- サービスごとにBFFの送信枠を分けると、サービスAへの呼び出しがサービスB向けの枠も占有することを防げます。

## 単独で追える判断

BFFが10 permits、サービスAが6 permits、共有DBが4 permitsなら、サービスA要求を10件受け付けてもDBへ同時に進めるのは4件までです。BFFがTimeoutでpermitを解放しても、サービスAの処理が終了確認前ならDBの実in-flightは減りません。permitの数値は証明済み定数ではなく、負荷試験で決める変数です。

TrafficControlのLean抜粋は単一poolの取得上限とconfirmation後の解放だけを確認します。複数Replicaの合算、Cancellation到達、優先度別poolは追加モデルが必要です。

## 採用する責務

BFFは機能別poolを管理し、サービスAは自サービスの実in-flightをpermitで管理します。取得は一回、releaseは下位処理の終了確認後に下位・上位の順で行います。Timeoutは待機終了であり、confirmationがなければサービスAのpermitを保持します。CBはAdmission拒否を実行失敗と数えません。

サービスAとサービスBは必須依存、サービスCは任意依存です。BFFはサービスA向けpoolをサービスB向けpoolから分離し、サービスCの任意処理は予約枠を越えたら入口でSheddingします。通常のAdmission拒否503、Timeout、confirmationを別Feedbackとして記録します。

### 残る課題

| 条件 | 対処 |
|---|---|
| 上位と下位のpoolが別々に増える | 合算した下流Budgetを測る。第20章でAutoscalingと扱う。 |
| permit保持が長い | Cancellation到達と処理終了を測る。 |
| サービスCが任意なのに共有poolを使う | Partial Responseへ縮退する。第13章へつなぐ。 |

## 次章へ

同時実行数を守っても、遅い要求を複製すれば別のpermitを消費します。次章ではHedged Requestの先着応答、Cancellation、冪等性を分析します。[11-1 遅い要求を別Replicaへ試す](./11-hedged-requests)

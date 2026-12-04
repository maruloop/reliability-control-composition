---
title: "6-1 RetryとRetry Budget — 一時的な失敗を吸収する"
---

## RetryとBackoff

Retryは一時的な通信失敗を再送し、BackoffとJitterで再送の集中を避けます。Envoyの [HTTP retry policy](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/router_filter#x-envoy-retry-on) は条件、最大試行数、Backoffを設定できます。Retry Budgetは元要求に紐付け、サービスAの独立したサーバー側Admissionとは別に上限を持ちます。
選べる設定はRetry理由、最大試行数、Backoff倍率、Jitter、Retry-After、元Deadlineです。クライアント合計2試行とBFF合計3試行ならサービスAへの物理送信は最大6回、クライアントが2回Retryするなら合計3試行で最大9回です。CB OPEN時は下流送信がなく、上位RetryはBFF処理だけを増やします。通常Admission拒否503はRetryせず、Keyなし書き込みはReplayしません。

### 具体例

クライアントの合計試行数を2回（初回+1回Retry）、BFFの合計試行数を3回（初回+2回Retry）とすると、サービスAへの物理送信は最大2×3=6回です。クライアントが「2回Retry」する場合は合計3回なので、最大3×3=9回になります。CBがOPENなら下流への物理送信は発生せず、上位RetryはBFFの503処理だけを繰り返してBFFの負荷を増やします。書き込みはIdempotency-KeyなしにReplayしません。

## 既存制御との接点

BFFの集約APIはサービスAとサービスBを必須とし、サービスCは任意です。通常のAdmission拒否やCBのOPEN応答は無条件Retryから除外し、実行後の一時的な通信失敗だけを共有Budget内で再送します。

### 残る問い

層ごとの試行数、Retry Budget、Replay安全性を[6-2 合成・分析・検証](./06-retry-analysis)で分析します。判断は[6-3 設計判断](./06-retry-decisions)にまとめます。

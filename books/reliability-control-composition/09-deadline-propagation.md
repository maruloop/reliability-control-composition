---
title: "9-1 Deadline Propagation — 残された時間で処理を選ぶ"
---

## Deadlineを予算として扱う

ユーザーの期限が500 ms、BFFで350 ms経過し、返却に20 msを予約したとします。残り130 msではサービスAとサービスBのRPCを開始できますが、推定200 msの任意のサービスCは送信しません。送信しないことはサービスCの障害観測ではありません。CBのprobe slotにも、十分なDeadlineを持つ試行だけを割り当てます。

```mermaid
flowchart LR
    Client["Client App"] --> BFF["BFF"]
    BFF -->|"Deadline 130 ms"| A["Service A"]
    BFF -->|"Deadline 130 ms"| B["Service B"]
    BFF -.->|"No send: insufficient time"| C["Service C"]
```

HTTP `Timeout`の伝播だけでなく、残り時間を処理予算として扱う設計を採用します。[Envoy timeout](https://www.envoyproxy.io/docs/envoy/latest/faq/configuration/timeouts) [9-2 合成・分析・検証へ進む](./09-deadline-propagation-analysis)

[9-3 設計判断](./09-deadline-propagation-decisions)
選べる設定は返却予約、下流推定コスト、必須・任意の優先度、失効時の省略方針です。Deadline 500ms、BFF経過350ms、返却予約20msなら残り130msとなり、推定50msのサービスAと100msのサービスBを実行し、推定200msの任意サービスCを未送信にします。未送信は障害観測ではなく、Retryは元Deadlineを延長しません。

既存制御との接点は、サービスAとサービスBを必須、サービスCを任意とする集約APIです。Deadline不足による未送信はサービスCの障害ではなく、CBの失敗率へ入れません。Retryは元のDeadlineを延長しません。

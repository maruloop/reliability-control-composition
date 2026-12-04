---
title: "27-2 合成・分析・検証 — 前提と保証を接続する"
---

:::message
STPAの安全制約をAssume-Guarantee契約へ写し、局所保証を合成する条件を分析します。Leanでは「受付が原子的」という前提の下で、受付数が上限を超えない不変条件を確認します。設計判断は[27-3 設計判断](./27-assume-guarantee-decisions)へ進んでください。
:::

## 1. Loss、Hazard、安全制約

| ID | Loss | Hazard | 安全制約 |
| --- | --- | --- | --- |
| L27-1 | 共有DBの過負荷でサービスAとサービスBの必須機能が使えない。 | H27-1　Replica別の局所割当の総和が共有DB枠を超える。 | SC27-1　合成後の全Replica割当を共有DB枠以下にする。 |
| L27-2 | 契約を確認できず、提供可能な機能をCBが過剰遮断する。 | H27-2　契約未成立の理由が届かず、正常拒否を障害として扱う。 | SC27-2　契約成立と理由を確認できないとき、保証を拡張せず限定的に扱う。 |

## 2. 制御構造

| 契約主体 | Assumeを観測する者 | Guaranteeを使う者 | 前提違反時のAction |
| --- | --- | --- | --- |
| サービスA Admission | サービスA運用者 | BFF・LB | 受付停止またはBudget縮小 |
| BFF CB | サービスA所有者 | BFF運用者 | 分類を更新し送信を制限 |
| Readiness/LB | Replica運用者 | Autoscaler | 候補から離脱し再評価 |

Rate LimiterのAssumeは原子的なカウンタ更新、Guaranteeは受付数上限である。LBはReadyをAssumeし、Slow StartをGuaranteeする。CBは理由分類をAssumeし、障害送信の遮断をGuaranteeする。前提を測る主体は各サービス・LB・BFFで、違反を止める主体も分ける。

## 3. UCA（4ガイドワード）

### CA27-1　サービス所有者がAssume-Guarantee契約を公開する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 各Replicaの割当を共有DB枠へ合算する前提を契約に書かない。 | H27-1 |
| 提供する | 契約未成立の理由を公開せず、CBが正常拒否を障害と解釈できる状態にする。 | H27-2 |
| 早すぎる・遅すぎる・順序が違う | 実測した割当と理由コードを確認する前にGuaranteeを使う。 | H27-1、H27-2 |
| 早く止めすぎる・長く適用しすぎる | 前提違反後も古い契約を適用し、送信範囲を誤る。 | H27-1、H27-2 |

### CA27-2　レビュー者が合成保証を承認する

| ガイドワード | 危険になるシステム文脈とUCA | H |
| --- | --- | --- |
| 提供しない | 共有DB枠と契約成立状態を確認せず、局所保証を組み合わせる。 | H27-1、H27-2 |
| 提供する | 総和が共有DB枠を超える、または理由未成立のまま過剰遮断する。 | H27-1、H27-2 |
| 早すぎる・遅すぎる・順序が違う | 観測の鮮度やRollback条件より先に合成保証を承認する。 | H27-1、H27-2 |
| 早く止めすぎる・長く適用しすぎる | 暫定のDB制限や遮断を恒久化する。 | H27-1、H27-2 |

## 4. Loss ScenarioとLean

LS27-1　Rate Limiterが単一Replica内では上限を守るが、LBが10台へ各100件を送り、サービス全体のDB上限を超える。［CA27-1提供しない／合算前提の観測欠落 → H27-1 → L27-1］
LS27-2　CBが理由コードをAssumeするが、旧Replicaが理由を付けず、正常拒否を障害としてサービスA全体を遮断する。［CA27-1提供する／契約未成立の理由欠落 → H27-2 → L27-2］
LS27-3　ReadinessがReadyを保証しても、Slow StartのDB前提を含まないためCold Cacheが過負荷を作る。［CA27-2提供する／共有枠の合成確認欠落 → H27-1 → L27-1］

## 前章までの制御を含めたLean検証

制御器ごとの受付が自分に見える上限内でも、同じ共有枠を各制御器が全量持つと、合計は共有枠を上回ります。採用構成では、事前に割り当てた枠の総和と使用中の枠が全体の容量内に収まることを前提に、実際の送信の合計も枠内に収まることを証明します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.DesignReview.independentAllocationsCanExceedCapacity
#check Reliability.DesignReview.sharedAllocationsPreserveCapacity
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

---
title: "20-2 合成・分析・検証 — CBが隠す需要とCold Cache"
---

:::message
この節ではSTPAで、BFFのCB、サービスAのRate Limiter、Autoscaler、LB、キャッシュの相互作用を分析します。Leanで局所仕様を守ったScale Inが復旧時の容量を不足させる条件と、共有DBの残余予算を送信判断に使う効果を確かめます。

設計上の結論から読むこともできます。[20-3 設計判断へ進む](./20-autoscaling-decisions)
:::

## 1. 分析の目的を定める

各Replicaは自分が引き受ける流量を制御し、BFFはサービスA向けの通信をCBで止められます。サービスAのReplicaはLocal Cacheで問い合わせの一部を処理し、missは共有DBへ送ります。ここではサービスAとサービスBの処理が共有DBの容量の一部を使うとします。

| 損失 | ハザード | 安全制約 |
| --- | --- | --- |
| L20-1　ユーザーが集約APIで必要なサービスAの情報を得られない。 | H20-1　サービスAに戻る需要が、現在受付可能なReplicaの合計の処理能力を上回る。 | SC20-1　Scale Inと通常送信の再開の判断に、CBで遮断された需要とRate Limiterで拒否された需要を含める。 |
| L20-2　共有DBの滞留が、サービスAとサービスBを使う機能に波及する。 | H20-2　旧Replicaと新Replicaが共有DBや同じPartitionに送る合計の処理量が、処理能力を上回る。 | SC20-2　新Replicaへの流量を増やすときに共同で使う資源の残り枠を確認し、その範囲から始める。 |
| L20-1　ユーザーが集約APIで必要なサービスAの情報を得られない。 | H20-3　サービスAとBFFに余力が戻り必要な情報を返せるときも、BFFがサービスAへの通常送信を遮断している。 | SC20-3　復旧試行と現在の受付余力を照合し、戻せる分の送信を再開する。 |

## 2. 制御構造を描く

次のミニスライドでは、CBによる需要の不可視化、復旧時の容量不足、新ReplicaのCold Cacheが共有DBに負荷を戻す順序を追います。

```html-embed
<style>
.scale-deck{box-sizing:border-box;max-width:100%;padding:1rem;border:1px solid #94a3b8;border-radius:.7rem;background:#fff;color:#1f2937;font:14px/1.5 system-ui,sans-serif}
.scale-deck input{accent-color:#2563eb}
.scale-deck .select{display:flex;align-items:center;gap:.35rem;flex-wrap:wrap}
.scale-deck .select label,.scale-deck .step label{cursor:pointer;border:1px solid #64748b;border-radius:.4rem;padding:.3rem .65rem}
.scale-deck input:checked+label{background:#1d4ed8;color:#fff;border-color:#1d4ed8}
.scale-deck .pages{flex-basis:100%;min-width:0}
.scale-deck .page{display:none;min-height:190px;padding:.8rem 0}
#scale-loop-1:checked~.pages .s1,#scale-loop-2:checked~.pages .s2,#scale-loop-3:checked~.pages .s3{display:block}
.scale-deck .flow{display:grid;grid-template-columns:1fr auto 1fr;align-items:center;gap:.7rem}
.scale-deck .flow.five{grid-template-columns:1fr auto 1fr auto 1fr}
.scale-deck .node{padding:.8rem;border:1px solid #64748b;border-radius:.55rem;text-align:center;background:#f1f5f9}
.scale-deck .arrow,.scale-deck .feedback{text-align:center;font-weight:600}
.scale-deck .feedback{margin-top:.8rem}
.scale-deck .note{margin:.8rem 0 0}
.scale-deck .step{display:flex;align-items:center;justify-content:space-between;margin-top:.8rem}
html[data-theme="dark"] .scale-deck{background:#111827;color:#e5e7eb}
html[data-theme="dark"] .scale-deck .node{background:#1f2937;border-color:#94a3b8}
@media(prefers-color-scheme:dark){.scale-deck{background:#111827;color:#e5e7eb}.scale-deck .node{background:#1f2937;border-color:#94a3b8}}
@media(max-width:480px){.scale-deck .flow,.scale-deck .flow.five{grid-template-columns:1fr}.scale-deck .arrow{padding:.1rem}}
</style>
<div class="scale-deck">
  <div class="select">
    <input id="scale-loop-1" name="scale-loop-slides" type="radio" checked><label for="scale-loop-1">1. Hidden Demand</label>
    <input id="scale-loop-2" name="scale-loop-slides" type="radio"><label for="scale-loop-2">2. Recovery</label>
    <input id="scale-loop-3" name="scale-loop-slides" type="radio"><label for="scale-loop-3">3. Cold Cache</label>
    <div class="pages">
      <section class="page s1">
        <div class="flow five"><div class="node">User Demand</div><div class="arrow">Requests →</div><div class="node">BFF Circuit Breaker<br>Open Circuit</div><div class="arrow">Few accepted calls →</div><div class="node">Service A</div></div>
        <p class="note">If Autoscaler observes only accepted requests, it can mistake hidden demand for low demand and scale in.</p>
        <div class="step"><span>1 / 3</span><label for="scale-loop-2">Next →</label></div>
      </section>
      <section class="page s2">
        <div class="flow"><div class="node">Recovery Probe<br>Success</div><div class="arrow">Normal Calls Resume →</div><div class="node">Fewer Ready Replicas<br>Rate Limiters</div></div>
        <div class="feedback">Returning demand can exceed current accepted capacity</div>
        <p class="note">A successful probe does not by itself show that the reduced fleet can handle normal demand.</p>
        <div class="step"><label for="scale-loop-1">← Previous</label><span>2 / 3</span><label for="scale-loop-3">Next →</label></div>
      </section>
      <section class="page s3">
        <div class="flow"><div class="node">New Replica<br>Cold Local Cache</div><div class="arrow">Cache Misses →</div><div class="node">Shared Database<br>Load Rises</div></div>
        <div class="feedback">Database errors → Service A → BFF Circuit Breaker</div>
        <p class="note">Scale Out can add capacity while increasing shared-database load; the resulting errors can reopen the CB.</p>
        <div class="step"><label for="scale-loop-2">← Previous</label><span>3 / 3</span></div>
      </section>
    </div>
  </div>
</div>
```

次の図は、これらの変化がどの制御アクションとフィードバックを通じて伝わるかを一つの制御構造にまとめたものです。破線は、需要を数えるために追加する観測を示します。

```mermaid
flowchart LR
    Demand[User Demand] -->|Requests| CB[BFF Circuit Breaker]
    CB -->|Allowed calls| LB[Load Balancer]
    LB -->|Select Replica and weight| RL[Service A Rate Limiter]
    RL -->|Admitted requests| Cache[Local Cache Controller]
    Cache -->|Cache misses| DB[Shared Database]
    DB -->|Fetch result| Cache
    Cache -->|Completed result| CB
    RL -->|Admission rejection| CB
    RL -->|Accepted request count| AS[Autoscaler]
    CB -.->|Blocked demand if measured| AS
    RL -.->|Rejected demand if measured| AS
    AS -->|Desired Replica count| WC[Workload Controller]
    WC -->|Start or stop Replicas| RL
    WC -->|Ready candidates| LB
    Cache -->|Cache hit rate| LB
    DB -->|Remaining budget and wait| LB
    B[Service B] -->|Database requests| DB
```

| 制御器 | 制御対象とアクション | フィードバック | プロセスモデル |
| --- | --- | --- | --- |
| BFFのサービスA向けCB | 通常呼び出しを遮断し、復旧試行を許可する。 | サービスAへの完了結果と拒否理由。 | サービスAへの通信を続けるか、試行だけを許可するか。 |
| サービスAのRate Limiter | 各Replicaが受け付ける要求数を制御する。 | 受付上限と使用済み予算。 | 自分の受付余力。ほかのReplicaの残予算は独立に変わる。 |
| Autoscaler | サービスAの希望Replica数を更新する。実際の起動・停止はWorkload Controllerに指示する。 | 観測窓内の総需要、実際の受付、安定時間、実際に稼働するReplica数。 | 現在の台数で需要を処理できるか。希望台数と受付可能な台数は別に追う。 |
| LB | Readyの新Replicaに流す重みを調整する。 | 候補、Local Cacheのhit率、共有DBの残余枠と待ち時間。 | 各Replicaが今受け付けられる要求の量と、その要求が共有DBに及ぼす負荷。 |
| Cache Controller | hitで応答するか、missで取得元を呼ぶかを決める。 | 保存状態と有効期限。 | 対象のデータをローカルから返せるか。起動直後に他のReplicaの内容を引き継ぐとは限らない。 |

CBとRate Limiterが流入を抑えると、サービスAで観測できる「今受け付けた件数」が減ります。Autoscalerがこれを需要とみなすと、制御により見えなくなった要求を数えなくなります。逆にReplicaの台数を増やすと、LBが同じ需要を振り分けても、Cache missが増えて共有DBに流れる割合が変わります。

## 3. 不適切な制御アクションを特定する

### CA20-1　Autoscalerが希望Replica数を更新する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA20-1　受付後の流量は低くても、遮断や拒否から戻る需要が現在の処理能力を上回るとき、Autoscalerが必要な増設を要求しない。［H20-1］ |
| 提供する | UCA20-2　CBの遮断中に受付後の流量だけを見て目標台数を減らし、需要が戻ったときに必要な台数を下回る。［H20-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA20-3　前の増設で予定したReplicaが準備されていない間に、同じ観測への応答として追加の増設を繰り返し、投入時のDB負荷を同時に増やす。［H20-2］ |
| 早く止めすぎる・長く適用しすぎる | 一回のアクションは目標台数の更新です。旧目標が維持されて補充が遅れる場合は、UCA20-1として扱います。 |

### CA20-2　LBが新Replicaへの流量配分を変更する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA20-4　既存Replicaが上限に達しており、共有DBの枠も含めて新Replicaに余力があるとき、LBがその余力を使える配分にしない。［H20-1］ |
| 提供する | UCA20-5　Local Cacheが空のReplicaに既存Replicaと同じ重みを指定し、共有DBの残り容量より多くのmissを発生させる。［H20-2］ |
| 早すぎる・遅すぎる・順序が違う | UCA20-6　新Replicaのmissの割合やDB負荷の観測が届く前に、次の重みに引き上げる。［H20-2］ |
| 早く止めすぎる・長く適用しすぎる | UCA20-7　増やした重みが共有DBを飽和させた後も、その重みを下げずに維持する。［H20-2］ |

### CA20-3　BFFのCBがサービスAへの通常送信を再開する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA20-8　必要量を処理できるReplicaと共有枠を利用でき、復旧を確認したときも通常送信を再開しない。［H20-3］ |
| 提供する | UCA20-9　少数の試行だけが通る状態で通常流量を一気に戻し、現在の受付余力を上回る。［H20-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA20-10　Scale Outで予定したReplicaがReadyになる前に、増設後の容量を当てにして送信を再開する。［H20-1］ |
| 早く止めすぎる・長く適用しすぎる | 再開の判断自体の継続時間と、再開後の重み・流量を維持する時間は別です。この節では、継続する重みをCA20-2で扱います。 |

## 4. Loss Scenarioを特定する

1. LS20-1　BFFのCBが送信を止めたため、サービスAでは受付が観測されない。Autoscalerは受付後の件数が低いという入力に従い、安定時間を待ってScale Inする。復旧試行が成功した後に通常流量が戻ると、ReplicaごとのRate Limiterは上限を守って拒否する。BFFは必要なサービスAの情報を取得できない。［UCA20-2、UCA20-9 → H20-1 → L20-1］
2. LS20-2　サービスAの台数を増やしLBは同じ重みで配分する。新Replicaは要求を受け付けられるが、Local Cacheが空である。Replicaごとの受付制限は守れていても、合計のDB流量が増え、DBの滞留がサービスAの失敗率を通じてBFFのCBに戻る。［UCA20-5、UCA20-6 → H20-2 → L20-2］
3. LS20-3　Rate Limiterが正常な `503` を返した件数が、受付数のメトリクスに含まれない。Autoscalerは受付数を需要として必要な増設を見送り、増設の契機になるはずの拒否が続く。［UCA20-1 → H20-1 → L20-1］
4. LS20-4　DB全体の使用率しか観測していないため、一つのPartitionの残り容量が尽きたことにLBが気づかない。旧Replicaと新Replicaのそれぞれが局所の許容範囲で送信しても、同じPartitionへの合計が上限を超える。［UCA20-5、UCA20-7 → H20-2 → L20-2］

5. LS20-5　CBの復旧試行と受付余力の観測に使う範囲が合わないと、サービスAに必要な容量が戻っても通常送信を再開できない。［UCA20-8 → H20-3 → L20-1］

## 5. 前の制御を含むモデルをLeanで確かめる

`Autoscaling.Demand` では、同じ計測期間と対象について、受け付けた初回試行、CBで止めた初回試行、受付で拒否された初回試行を別の件数とします。各要求を一度数える前提で、三つの合計を元の需要として扱います。実装で入口の需要を直接数える場合は、その値に拒否件数を足すと二重計上になります。

- 受付がゼロの期間が続くと、受付後の件数を使うAutoscalerは、最小台数より多く稼働している条件で台数を減らします。元の需要がその処理能力を超える条件で、需要を観測できるAutoscalerは台数を減らしません。
- 旧Replica群も新Replica群も、それぞれが共有DBの容量以内である一方、二つの負荷の和は容量を上回り得ます。
- 共有DBに残っている枠を一件あたりのDB処理の上限で割ると、追加で開始できる呼び出し数の上限になります。その残り枠を送信案に反映し、後続の制御でも上限を維持すれば、既存作業と新規送信に必要なDB処理の合計を抑えられます。

:::details Leanで使う命題

```lean
import Reliability.Autoscaling

#check Reliability.Autoscaling.localScaleInCanLeaveInsufficientCapacity
#check Reliability.Autoscaling.offeredDemandPreventsScaleIn
#check Reliability.Autoscaling.databaseBudgetSurvives
```

`verification` で `lake build` を実行します。Replica数、期間中の需要、Scale Inの上限、共有DBの容量と使用量を変数にしています。実測のCache hit率が回復までどう変わるか、複数の周期を経てシステムが復旧するかには、別の仮定と観測が必要です。

:::

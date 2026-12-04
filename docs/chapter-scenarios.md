# 章別の分析題材

以下のシナリオと命題を、章ごとのSTPAと形式モデルの出発点にする。成立条件、反例、対策の有効性は執筆時に確かめる。

## Circuit Breakerと共有スレッドの枯渇（第1章）

BFFは集約APIで、サービスAを呼び出して応答を待つ間もスレッドを占有する。後からBFFに届くリクエストも同じスレッドプールを使う。サービスAが遅くなったときに、CBの有無で後続のリクエストへの影響がどこまで広がるかを、第1章の主題とする。

BFFはサービスA、サービスB、サービスCにCBを一つずつ持つ。以下ではサービスA向けのCBに注目する。CLOSEDでは新規呼び出しを許可し、結果を観測してOPENへ移ると遮断する。HALF_OPENでは限られた試行を許可し、その結果から復旧を判断する。初期CBはサービスAが返した5xxをすべて失敗として数える。失敗率の閾値、観測窓、試行数の条件は、選ぶ仕様と実装に応じて明示する。

```mermaid
flowchart TB
    CB["Circuit Breaker (BFF)"]
    Dispatch["Calls to Service A (BFF)"]
    SharedPool["BFF Shared Thread Pool"]
    LaterRequests["Later requests to the BFF"]
    CB -->|"Allow or block calls and permit probes"| Dispatch
    Dispatch -->|"Call outcomes and response times"| CB
    Dispatch -.->|"Calls waiting for Service A occupy threads"| SharedPool
    SharedPool -.->|"Available threads"| LaterRequests
```

実線は制御アクションとフィードバック、破線は共有資源を通じた影響を示す。CBのProcess Modelには、完了結果に基づくサービスAの状態の見立てがある。実際にサービスAの応答待ちで占有されている枠と、CBが観測済みの結果は別の状態変数として扱う。

| 項目 | 初期案 |
|---|---|
| Loss | サービスAの障害が波及し、クライアントが集約APIの結果を許容時間内に受け取れない。 |
| Hazard | サービスAの応答待ちが共有枠を占有し、後続のリクエストが処理開始を待っている。 |
| 安全制約 | サービスAの応答待ちが、後続のリクエストが待機する間に共有枠を使い切る状態を防ぐ。 |
| UCAの候補 | サービスAの応答待ちが枠を埋める状況で、CBがサービスAへの新規送信を許可し続ける。復旧した状況での遮断継続や、HALF_OPENで許可する試行数による影響も検討する。 |

完了した呼び出しの結果で判断を更新するCBを考える。最初の結果が届く前に、CBがCLOSEDのままプールを埋めるまでサービスA向け呼び出しを許可し、その後に次のリクエストがBFFに到着する。各アクションが局所仕様に沿っていても、共有枠が枯渇する反例候補になる。小さな状態遷移モデルで、初期状態からこの状態に到達できるかを確かめる。枠が尽きる前にOPENにできる条件と、尽きた後に新規の待ちを減らせる条件も記録する。

CBの効果を示す実験では、同じ容量、要求、サービスAの応答遅延の下で、後続のクライアントの待ち時間、共有枠の占有、OPENへの遷移と回復の時点を比べる。OPENへの遷移後、先に始まった待ちは呼び出しが完了するか打ち切られるまで枠を保持する。たとえば100 RPSのうち10%が30秒滞留するなら、安定した到着を仮定すると、その待ちだけで約300枠が必要になる。

HALF_OPENで1回成功した場合に観測できるのは、その試行で処理できたという事実である。通常流量を再開できるかは、試行の範囲、他のBFF Replicaの試行数、依存先の容量にも左右される。

## 独立したRate LimitingとCBの合成（第2章）

サービスAは自身の処理能力を守るために、受付流量を制御するRate Limiterを導入する。サービスAの制御アクションはリクエストの受付・拒否で、その結果として返す `503` はBFF側のCBのフィードバックになる。第1章から引き継ぐCBは、設定した分類と失敗率に従って、サービスA向け呼び出しの許可・遮断を判断する。

```mermaid
flowchart TB
    subgraph BFF["BFF"]
        CB["Circuit Breaker"]
        Dispatch["Calls to Service A"]
    end
    subgraph A["Service A"]
        Limiter["Rate Limiter"]
        Admission["Request admission"]
    end
    CB -->|"Allow or block calls"| Dispatch
    Dispatch -->|"Call outcomes"| CB
    Limiter -->|"Admit or reject"| Admission
    Admission -->|"Admitted request count"| Limiter
    Dispatch -.->|"Requests sent to Service A"| Admission
    Admission -->|"Rejection response (503)"| Dispatch
```

- ある受付周期に、サービスAへ250件の要求が届く。サービスAは100件を正常に処理し、超過した150件を `503` で正常に拒否する。
- 次の周期の予算が補充された直後、初期CBが前の周期の完了結果を評価する。5xxをすべて失敗と数えるため、正常な拒否を含む観測上の失敗率は60%になり、50%の閾値を超える。CBがサービスA全体を遮断し、受付可能な要求まで止まる。これは遮断範囲というパラメータに関わるUCAである。
- CBが補充前にOPENになった場合も、補充後まで遮断を続ければ、受付可能な要求を止める。これは遮断時間に関わるUCAである。どちらの場合も、Rate LimiterとCBは局所仕様どおりに動作する。

検証テーマは、**両方の局所仕様を満たしたまま、サービスAに余力がありユーザーの需要もある状態で、CBがサービスA向けの通常通信を一律に止めるか**。サービスA側の受付予算とBFF側の観測窓・遮断の状態を置き、正常な拒否、予算の補充、CBの判断がどの順番で起こり得るかをモデルにする。

同じ**失敗率**が異なる状況から得られる場合も扱う。一つは実障害のため送信を続けるとBFFの共有資源が枯渇し、遮断が必要な状況。もう一つはサービスAが正常に受付を制御しており、成功可能な通信を通す必要がある状況。両方で失敗率が60%になり、各状況の安全な選択が互いに両立しないという条件を置くと、その観測値だけを使う決定的な二値制御器に限界がある。

検証する命題は、観測 `O` について `O(s₁) = O(s₂)` であり、各状態で安全なアクションの集合に共通要素がなければ、その `O` だけから決める方針は両方で安全になれない、という形にする。必要なアクションは安全制約とモデルの状態から定める。観測履歴、拒否理由、能動的な試行、追加のアクションを許す構成では、それらをモデルに加えて検証し直す。

Leanのモデルでは、受付予算、需要、最小観測件数、失敗率の閾値を変数にする。ステータス種別しか見えないCBについて、受付時の拒否と受付後の失敗が同じ観測を生むことを `sameStatuses` で示す。追加の拒否理由が応答の原因に正しく対応する条件を `Feedback.matches` に置き、同じハザードを遮断の判断から除けることを `refusalReasonPreventsHazard` で確かめる。

二つの状態の例は表と論証でも説明できる。設計を比較するときは、正常な受付拒否で返す `503` が示すもの、拒否自体のコスト、制御の目的、遮断のスコープを明示する。CBが障害判定に使う失敗、ユーザーが経験する失敗、Retryの対象になる失敗は、それぞれの制御目的に照らして定義する。

## 観測と遮断のスコープ（第3章）

サービスAを複数Replicaに広げると、一部のReplicaの受付が上限に達している状態と、サービスA全体に余力がない状態を扱える。局所制限であれば、LBが使える情報と権限によっては余力のあるReplicaに送信できる。全Replicaが共通のQuotaを使う場合、振り分け先だけを変えてもそのQuotaの容量は増えない。各ケースで、誰が何を観測し、どの範囲に制御をかけるかを記録する。

スコープの問題は同じサービスの複数エンドポイントでも起こる。あるエンドポイントがトラフィックの60%を占めてすべて失敗する場合、サービス単位のCBが健全な他のエンドポイントへの通信も遮断し得る。独立した負荷や健全性を持つものをどこまで同じ観測・制御単位に含めるかを検討する。

## Health CheckとPanic Mode（第4〜5章）

ヘルスチェックに失敗したEndpointが多数に及んだとき、異常判定を信頼し続けず、異常判定されたHostにも通信を配分するFail Open。EnvoyではPanic Threshold、AWS ELBにはRouting Fail Open等の関連機能がある。製品ごとの閾値・優先度・対象Host集合は要確認。

- 同じ60%のHealth Check失敗でも、チェックの設定ミスなら全Hostへ流す方が可用性を維持できる。一方、実際の障害ならFail Openで影響を広げる可能性がある。Panic Modeは設定ミスを識別しているわけではない。
- 異常Host除外→残存Hostへの負荷集中→残存Hostも異常化→さらに除外、という正のFeedback Loopが成立し得る。
- LBがFail Openによって通信を回復しようとしても、その手前のCBがOPENなら通信が届かない。
- Health Checkが判定し、LB/Outlier Detectionが通信先を除外し、Panic Modeが通常の除外規則を上書きする。制御機構自体の振る舞いを制御するMeta-controlとして捉えられる（物理的に別Controllerである必要はない）。
- 起動準備未完了のHostをPanic Modeが通信対象へ戻せるかは、Discovery/LBの候補集合とReadiness除外の実装に依存する。

## Retry、Adaptive Throttling、Hedging（第6〜12章）

Client-side Adaptive Throttlingは、サーバーからの拒否／成功等のFeedbackに基づいてクライアントの送信量を調整する。単なるBackoff、二値的なCB、RTT等を用いるAdaptive Concurrencyとは区別する。Retry-After等は有用な情報候補。収束や適正な流量を自動的に保証するわけではない。

- Retry×CB：CBがOPENで即時エラーを返し、それを上位がRetryすることで負荷を増やす。多層Retryによる試行数の乗算も考える。
- Retry×Rate Limit/Throttling：増やす制御と減らす制御の競合。Budgetをどこで共有するか。
- Adaptive Throttling×LB：一部Replicaの局所拒否によってサービス全体の送信を抑制してしまう可能性。
- Hedged Requests（Request Hedging）：例えばp95相当の時間を超えて未完了なら、別Replicaへの重複RPCを発行し、適切な先着応答を採用する。HTTP Request Smugglingとは別概念。追加負荷、同じ障害ドメインへの送信、先着後のCancellation、冪等性・副作用を扱う。
- Timeout×Concurrency Limit：クライアントの待機終了はサーバーの処理終了を意味しない。ローカルの枠を解放しても、サーバー側で処理が継続すればin-flightの上限は保証されない。
- 分散された各Controllerの局所Budgetが、共有リソースの全体上限になる条件を考える。

## Deadline PropagationとDeadline-aware Execution（第9章）

時間を有限の資源として扱う制御。Timeoutは待機の打ち切り、Deadline Propagationは上流から下流への時間制約の伝播、Cancellation Propagationは中止の伝播。残り時間に基づく受付・早期終了・下流呼び出し省略・予算配分は、説明的にDeadline-aware Admission Control / Request Skipping / Deadline Budgetingと呼ぶ。本書の総称候補はDeadline-aware Execution。これらの名称すべてが標準パターン名というわけではない。

例：クライアントDeadline 500ms、BFFで350ms経過、残り150ms、集約・返却に20msを予約する。サービスA、サービスB、サービスCへの並行RPCの推定所要時間がそれぞれ50ms、100ms、200msなら、サービスAとサービスBへのRPCを実行しサービスCへのRPCを省略する設計が考えられる。推定値を下回る時間で成功する場合もあるため、推定に基づく省略は確実な不可能性を意味しない。必須情報を省略するならエラーや代替処理、任意情報ならPartial Response等を検討する。

CBとの相互作用：

| イベント | 依存先の健全性への意味 |
|---|---|
| 十分なDeadlineでRPCが成功 | 正常性を支持する観測 |
| 十分なDeadlineでTimeout | 異常を示唆するがネットワーク等の原因もあり得る |
| 極端に短いDeadlineでTimeout | 依存先が異常とは限らない |
| Deadline不足により未送信 | 未観測 |
| Hedgingの別試行成功によるCancellation | 健全性の判断には不十分 |
| CBによる遮断 | 未観測 |

Scenario A：BFF内部の遅延→残Deadlineが短い→正常な下流RPCのTimeout増加→CB OPEN→十分なDeadlineが残る他のリクエストも遮断。局所的な遅延が別機能へ波及する。

Scenario B：HALF_OPEN試行に短いDeadlineのリクエストが割り当てられ、正常な下流を復旧失敗と判定する。また、試行枠確保後にRPCを省略した場合、枠の解放・再試行条件次第で復旧確認が進まなくなる。

Scenario C：Deadlineに余裕がある通信だけが下流に到達するため、CBの観測対象が選別される。CBの健全性指標とユーザー体験の成功率は別物（Selection Bias／観測対象の変化）。

検証候補：下流Deadlineが上流の制約を超えない、失効後に不要なRPCを開始しない、未送信を依存先障害として計上しない、HALF_OPENの省略が永久に復旧を妨げない条件、Retryが元のDeadlineを延長しない、Hedgingが残時間・追加通信予算を守る、任意情報が必須情報の返却を阻害しない。時間伝播時の経過時間・時計の扱い・通信遅延・返却用予算も考慮する。

設計原則候補：制御結果（成功／失敗／拒否）だけでなく、制御理由（未送信、時間予算不足、局所過負荷、明示キャンセル等）の保持・伝播が必要なのではないか。ただし、必要な区別は制御目的と追加観測コストによる。

## Partial Response、Fallback、Cache（第13〜19章）

- HTTP 200でも、サービスAは最新、サービスBは120秒前のデータ、サービスCは欠損、という状態があり得る。成功率だけでなく、鮮度・完全性・機能別の品質を扱う。縮退結果を通常の成功としてキャッシュすると、下流の復旧後も障害影響が残る可能性がある。
- Client/BFF/Serviceの多段キャッシュ。Localは各プロセス・端末内、Sharedは複数Replica等で共有するものと定義（共有範囲は明示する）。
- 3層で各TTL=60秒、下位から受け取るたびにTTLをリセットする条件では、元データの経過時間が合計で180秒近くになる場合がある。元の取得時刻・バージョンを伝播し、エンドツーエンドの鮮度契約を検討する。
- Local Cacheがなく、共有Cacheが障害になると、全Replicaが影響を受ける。安全なDB Fallbackの有無・容量に依存する。Local Cacheは縮退運転に使えるが、整合性・メモリ・更新負荷とのTrade-offがある。
- Stale-if-error、Stale-while-revalidate、Negative Caching、Invalidation、Eviction、TTL Jitter、Singleflight等は別の作用を持つ。期限切れデータを許容する場合も、鮮度上限や返却理由を定義する。
- CacheやPartial Responseは下流障害・実需要を隠し、CBやAutoscalerの観測に影響する。SingleflightもReplica内でのみ有効なら、Replica数に比例して同一Keyへの問い合わせが発生し得る。

## Autoscalingによる制御機構の連鎖障害（第20章の主要題材）

制御構造の候補では、BFFのCBがサービスA向け送信を調整し、サービスAのAutoscalerがReplica数を制御する。サービスAの各ReplicaはRate Limiterで受付を決め、Local Cacheの状態に応じて共有CacheやDBを読む。Autoscalerがどの負荷を観測するかと、Replicaを追加した直後に下流へどれだけの負荷が流れるかを明示する。

| 制御器 | 制御アクション | フィードバックと他の制御への影響 |
|---|---|---|
| BFFのCB | サービスA向け新規送信を許可・遮断する | サービスAの応答時の遅延・失敗で判断する。遮断がサービスAに届く需要を減らす。 |
| サービスAのAutoscaler | サービスAのReplica数を増減する | サービスAに届いた流量や処理負荷、拒否など、設定した指標で判断する。Replica数の変更が、受付能力とキャッシュの状態を変える。 |
| 各ReplicaのRate Limiter | 受け付ける流量を調整する | 局所の受付状況で判断する。拒否がCBの観測に加わり、拒否を数える指標ならAutoscalerにも届く。 |
| 各ReplicaのCache | 保存済みの値を使うか、下流に問い合わせるかを決める | データの存在や鮮度で判断する。下流への問い合わせがDB負荷を変え、遅延・失敗がサービスAの応答に現れる。 |

以下は、その制御構造で検証するLoss Scenarioの候補。

```mermaid
flowchart TD
    A[Temporary dependency failure] --> B[CB opens and blocks calls]
    B --> C[Autoscaler observes lower load]
    C --> D[Scale in]
    D --> E[CB resumes calls]
    E --> F[Load per replica rises and rate limiting starts]
    F --> G[Autoscaler scales out]
    G --> H[More replicas with cold caches]
    H --> I[DB traffic concentrates on a hot spot]
    I --> J[Dependency errors and latency rise again]
    J --> B
```

成立条件：CB遮断後の負荷をAutoscalerが観測すること、遮断・低負荷期間がScale Inの制約を満たすこと、復旧後に元の需要が戻ること、Replicaあたりの容量が不足すること、Rate Limitによって失われた需要や過負荷をScale Out条件が捉えること、新ReplicaのLocal Cacheが空／未整備で共有Cacheが負荷を十分吸収しないこと、特定Key/Partitionに偏りがあること、DB過負荷が再度CBに観測されること。必ず起きる現象ではない。

数値例：全体1000 RPS、10 ReplicaのLocal Cache hit率95%なら下流アクセス50 RPS。10台を追加し新Replicaのhit率0%、均等配分かつ他層で吸収されないなら、旧Replica側25 RPS＋新Replica側500 RPS＝525 RPS（10.5倍）。Scale Out自体がDB/共有Cacheへの負荷を増やす。特定PartitionのHotspotにはアクセス偏り等の条件が追加で必要。

最初の外乱が消えても内部のFeedbackによって障害が維持されるならMetastable Failureとして扱える。振動、Cascading Failure、単発の負荷増幅とは区別する。復旧のためのLiveness、一定時間での復旧（Bounded Recovery）、一定需要下の安定性、DBへの流量／in-flight上限を検証候補とする。

対策候補：Scale In条件・最小Replica数、遮断前の需要／拒否された需要の観測、Scale Velocityの制限、キャッシュを考慮したLB、Readiness、Warming、Slow Start、共有リソースに対する流量Budget、復旧時の段階的な通信再開。各対策自体が別の問題を生む可能性も扱う。第21章以降のLifecycle Controlの導入動機になる。独立した総合演習に隔離せず、累積したシステムの第20章で自然に登場させる。

## Startup Dependency CheckとLifecycle Control（第21〜25章）

必要な依存サービスが稼働していることを初期起動時に確認し、その後Readinessをtrueにする設計。Startup Dependency Check / Dependency-aware Readinessは説明的な名称。起動時だけ依存先を確認する設計と、稼働中も継続確認する設計を区別する。

- 起動時のみ確認し、以降の依存先障害はCB、Fallback、Partial Response等へ委譲する設計と、継続確認でNot Readyへ戻す設計を比較する。
- 共有依存先を継続的Readiness条件とすると全BFFが同時にNot Readyになり、関係のない機能まで停止する可能性。依存先障害中のRestartやScale Outで新ReplicaがReadyになれないこともある。
- サービスAがサービスBのReadyを待ち、サービスBがサービスAのReadyを待つと、双方が最初からNot Readyなら循環依存による起動不能が生じ得る。これはLiveness／Deadlockの題材。
- Startup Probeの失敗が再起動につながる構成では、依存先復旧待ちとコンテナの再起動を切り分ける必要がある。Kubernetesの具体的なProbe挙動は執筆時に確認する。
- Local Cacheの準備、Connection Poolの準備、Warm-upの下流負荷、Slow Startの段階的な通信配分、Ready時点での実処理能力の差を扱う。
- Panic Modeが未準備Hostへの通信を許すかは候補集合次第。ReadinessとHealth Checkを混同しない。
- Liveness/RestartによるCache消失、再起動ループ、Scale In/Shutdown時の実行中処理・接続切断・Retry誘発、Connection Draining、Rolling Update中の新旧Controller設定の混在。

設計原則候補：正常稼働状態での安全性と、その状態へ安全に到達・復旧できることは別々に保証する必要がある。

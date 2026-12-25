# 信頼性を支える制御機構の設計と合成 — 執筆計画

- 副題（仮）「STPAと形式検証で考える、制御機構の相互作用と保証の限界」
- 英題（仮）Design and Composition of Reliability Control Mechanisms
- 更新日 2026-12-03

Zenn Bookの企画・執筆用の作業文書。章構成、分析パターン、検証命題は暫定。各章のシナリオやモデルは執筆・検証の出発点とする。

- 各章の本文を組み立てるときに参照する。[各章の三節構成](./chapter-outline.md)
- 章ごとのシナリオや検証命題を詰めるときに参照する。[章別の分析題材](./chapter-scenarios.md)
- モデルの作り方、検証手法、保証とリスクの記録を確認する。[分析・形式検証と設計判断の記録](./analysis-guide.md)

## 1. 執筆動機・読者・到達目標

ソフトウェアの設計では、データやリクエストがどの処理をどの順番で通るかを追うことが多い。本書では、同じシステムを **複数の制御器が、フィードバックを受けて制御対象に働きかける構造** として学ぶ。制御器が何を観測し、対象の状態をどう見積もり、何を変え、その結果が次の観測や他の制御器の判断にどう影響するかを追う。

保護機構は、サービスやチームごとに、それぞれの目的で導入される。各機構が局所仕様どおりに働いても、ある制御アクションの結果が別の制御器に届くと、ユーザーが必要とする機能を止めることがある。そうした相互作用を発見し、観測、制御の範囲、責務、保証を見直す設計の過程を教材にする。

コーディングエージェントの発展により、リポジトリ内のコード・設定・テストで扱える課題は、AIに委譲できる範囲が広がっていく。システム全体の信頼性を考えるには、コードに明示されていない仕様、サービス間の依存、運用上の事情、事業上の要求も必要になる。どこまで改善・保証するかには、経済合理性やリスク受容の判断も伴う。AIがその範囲を分析できるようになっても、必要なコンテキストを見つけ、分析結果を評価し、判断する能力には引き続き価値がある。

主な読者はSREと、信頼性設計を担うソフトウェアエンジニア。実装・調査・運用で得てきた設計経験の一部を、一つのシステムの設計を発展させながら追体験できる構成にする。結論を読みたい読者は、分析・検証の節を読み飛ばして設計判断を追える。

読後の到達目標

- 制御器、制御対象、制御アクション、フィードバック、制御器が内部に持つ対象の見立て（Process Model）を特定する。
- 局所仕様を守る制御が合成後に引き起こすハザードを予測し、判断に足りない観測や前提を見つける。
- どの制御器やサービスに観測と制御の責務を持たせるか決める。
- 設計で守る性質、検証の範囲、成り立つための前提を示す。
- 対策の価値とコストを比較し、受容するリスクと再評価の条件を決める。

STPAは制御の相互作用を分析するために使う。形式手法は、そこで得た安全制約と設計の関係を確かめるために使う。

## 2. 本書の構成原則

| 原則 | 意味 |
|---|---|
| 一つの構成を発展させる | 同じBFFと依存サービスを使い、章ごとに制御機構を導入する。設計判断に応じた設定変更、責務の移動、置換・撤去も追う。 |
| 制御構造を説明の軸にする | 何を制御し、どんな観測で判断し、そのアクションが他の制御にどう届くかを図と本文で示す。 |
| ハザードに関係する制御を詳細化する | 全体構成から必要な範囲を切り出す。省いた機構に関係する容量、契約、外乱などは、必要に応じて境界条件に含める。 |
| 合成後にも前提を確かめる | 新しい制御の局所仕様、既存の制約の成立条件、新たなハザードを調べ、採用した設計と残るリスクを次章に引き継ぐ。 |

章の導入には、前章で見つけた問題への対処と、別のサービスが自分の責務を果たすための制御の追加がある。たとえば第2章では、サービスAが自サービスの処理能力を守る目的でRate Limiterを導入する。その拒否がBFFのCircuit Breaker（CB）にどう観測されるかが、前章の構成との接点になる。

制御構造図では制御アクションとフィードバックの矢印にそれぞれ名前を付ける。データフロー図は処理経路や仕組みの理解に、シーケンス図は具体的なLoss Scenarioや反例を追うときに使う。部末では、その時点で稼働する制御構造に、前の部までに導入した機構を灰色、今回追加した機構を青で示す。配置や責務の変更、置換・撤去は図の注記と設計判断の記録に残す。

## 3. 共通アーキテクチャ

Client AppはBFFの集約APIを呼び出す。BFFはサービスAとサービスBの情報を取得し、必要に応じてサービスCからも情報を読み取る。リクエストはBFFの同じ上限付きスレッドプールを使う。第1章では、サービスAの応答待ちが共有枠を使い切り、後からBFFを呼ぶクライアントにも待ちが波及する状態を扱う。

```mermaid
flowchart LR
    Client["Client App"] --> Aggregate
    subgraph BFF["BFF (Shared Thread Pool)"]
        Aggregate["Aggregation API"]
    end
    Aggregate -->|Required| A["Service A"]
    Aggregate -->|Required| B["Service B"]
    Aggregate -->|Optional| C["Service C"]
```

この配置図はCB導入前の構成を示す。第1章でBFFにサービスA、サービスB、サービスCへの呼び出しを制御するCBを一つずつ置く。各CBは対応するサービスの完了結果を観測し、そのサービスへの新規呼び出しを制御する。第2章のRate LimiterはサービスAに置き、自身が受け付けるリクエストを制御する。第3章ではサービスAを複数Replicaに広げ、Replicaに割り当てた受付上限とLBによる送信先の選択を扱う。

初期段階は読み取り系を中心とする。読み取りの副作用は対象モデルに応じて明示する。書き込みの冪等性、二重決済、分散トランザクションは拡張候補とする。

| 場所 | 今後扱う制御機構・構成の候補 |
|---|---|
| Client | Client Cache、Retry、Deadline、Adaptive Throttling |
| BFF入口／各サービス入口 | Service Discovery、LB、Health Check、Outlier Detection、Panic Mode、Admission Control、Rate Limit、Load Shedding、Priority |
| BFF内部 | Local/Shared Cache、Aggregation、Partial Response、Fallback、Stale-if-error |
| BFF／各サービスの下流呼び出し | CB、Retry/Budget、Adaptive Throttling、Timeout/Deadline/Cancellation Propagation、Deadline-aware Execution、Hedging、Concurrency Limit、Bulkhead |
| 各サービス・Replica | Local Cache、Local Rate Limit、共有Cache、Data Store |
| ライフサイクル／外部Controller | Autoscaler、Startup Dependency Check、Readiness、Liveness、Warm-up、Slow Start、Restart、Shutdown、Draining、Rolling Update |

制御器の配置、適用順序、観測と制御のスコープ、共有する資源を設計変数とする。たとえばCBをRetryの外側に置くか内側に置くかで、CBが受け取る観測が変わる。Service Discoveryは通信先の候補を提供する。LBの配置は分析の対象に応じて決める。

## 4. 共通の信頼性要求

| 品質特性 | 守りたいこと |
|---|---|
| Availability | 提供可能な機能を不必要に停止しない。 |
| Fault Isolation | 障害の影響範囲を局所化する。 |
| Latency | 許容される時間内に応答する。 |
| Freshness | 許容範囲の鮮度のデータを提供する。 |
| Completeness | 必要な情報が欠落しない。 |
| Resource Stability | 共有リソースを枯渇させない。 |
| Recoverability | 障害解消後に正常状態へ復帰できる。 |
| Fairness | 特定のユーザー・機能が他を過度に阻害しない。 |
| Lifecycle Safety | 起動・停止・構成変更中にも必要な性質を維持する。 |

章ごとに、ユーザーや事業にとってのLoss、そのLossにつながり得るシステムの状態（Hazard）、その状態を避けるための安全制約を具体化する。事業要求に応じて優先順位・許容範囲・前提を定める。危険な状態への到達を防ぐ性質と、望ましい状態にいずれ到達する性質を扱う。復旧時間に上限を付ける場合は、時間・進行・環境について必要な前提を示す。

## 5. 章一覧（全25章・暫定）

「はじめに」で執筆動機、共通アーキテクチャ、読み方を示し、第1章から具体例に入る。初回公開は「はじめに」と第1章の第1節。各部の章では、導入する制御が何を守るか、どの既存の制御と結びつくか、何を次の設計判断に持ち越すかを追う。

### 第I部 障害を隔離し、負荷を配分する

BFFにCircuit Breakerを導入し、依存先の障害が共有資源を通じて波及する範囲を調べる。各サービスが自分の責務に沿って制御を加えると、同じ応答や状態が制御器ごとに異なる意味を持ち、遮断や振り分けの責務を見直す必要が出てくる。

#### 第1章 障害の波及を防ぐ

導入するプラクティスはCircuit Breaker（CB）。

| 項目 | 内容 |
|---|---|
| 導入動機 | サービスAの応答待ちでBFFの共有スレッドが埋まり、後続リクエストも処理開始を待つ。 |
| 分析対象 | BFFのCBはサービスAへの新規呼び出しを許可・遮断し、完了結果からサービスAの状態を判断する。集約APIに届くリクエストは、必要とする情報にかかわらず同じスレッドプールを使う。 |
| 主な問題 | CBの有無で波及範囲が変わる。応答が来るまで障害を観測できず、OPENに移る前に枠が尽きる場合がある。HALF_OPENの試行で得られる復旧の情報にも範囲がある。 |
| 検証テーマ | 完了結果で判断するCBが局所仕様を満たしていても、サービスAの応答待ちで枠が埋まり、後続のクライアントがBFFの処理開始を待たされる状態に到達し得るか。 |
| 次章への課題 | CBの判断は、受け取った応答が何を意味するかに依存する。別の制御器が応答を変えた構成でも、同じ判断を使えるか。 |

#### 第2章 正常な拒否と障害を区別する

導入するプラクティスはServer-side Rate Limiting。

| 項目 | 内容 |
|---|---|
| 導入動機 | サービスAは自サービスの処理能力を守るために、受け付けるリクエストの流量を独自に制御する。 |
| 分析対象 | サービスA側のRate Limiterは受付を制御し、上限を超える要求を拒否する。拒否の応答がBFF側のCBに届き、CBの障害判断に使われる。 |
| 主な問題 | サービスAは容量を守り、CBは設定した失敗率に従って遮断する。サービスAに処理可能な容量があっても、BFFがサービスA向けの通常呼び出しを一律に止める場合がある。 |
| 検証テーマ | 両制御器が局所仕様を満たしたまま、提供可能な機能を止める状態に到達できるか。同じ失敗率が実障害と正常な拒否の両方から生じる場合に、何を判断できるか。 |
| 次章への課題 | 受付の制限が一部Replicaに限られるとき、どの範囲で遮断し、誰が余力のあるReplicaを選ぶか。 |

| 章 | 追加するプラクティス | 分析する制御の相互作用と検証テーマ | 次章への課題 |
|---|---|---|---|
| 3 局所的な過負荷を全体へ波及させない | Load Balancing | Replica単位のRate Limiterが拒否する一方で、別Replicaには余力がある。LBが得られる観測と振り分けの権限、サービス単位のCBの遮断範囲を照合する。サービス全体のQuotaが効く場合も比較する。 | LBが選べる候補について、誰が何を見て健全性を判断するか。 |
| 4 通信先の健全性を判断する | Service Discovery、Health Checking、Outlier Detection | Discoveryが提供する候補、Health Checkの能動的な観測、実通信からのOutlier DetectionをLBの判断につなぐ。検知遅延、誤判定、陳腐化したEndpoint情報が送信先やCBの観測をどう変えるか調べる。 | 健全な候補まで大量に除外されたときに、何を根拠に除外の判断を見直すか。 |
| 5 異常判定そのものを疑う | Panic Mode、Fail Open | Panic ModeがLBの通常の除外を緩める。誤判定からの回復、実障害への通信再開、BFF側のCBが遮断を続ける場合を比較する。 | 通信先を選び直せても残る一時的な失敗をどう扱うか。 |

### 第II部 流量・時間・並行性を制御する

既存の送信許可、受付制限、振り分けに、試行数、待機時間、同時に使う枠を制御する機構が加わる。一方の制御器にとっての終了や失敗が、別の制御器にとってどの状態を表すかを追う。

| 章 | 追加するプラクティス | 分析する制御の相互作用と検証テーマ | 次章への課題 |
|---|---|---|---|
| 6 一時的な失敗を吸収する | Retry、Backoff、Jitter、Retry Budget | Retryは失敗に応じて試行を増やす。CBの即時拒否やRate Limitの応答を再試行可能と判定すると、複数レイヤーの試行が掛け合わさる。適用順、LBの再選択、予算の共有範囲を比較する。 | 拒否から残り容量をどう見積もり、送信量を調整するか。 |
| 7 通信相手と協調して流量を制御する | Client-side Adaptive Throttling | サーバーの成功・拒否をフィードバックに、呼び出し側が送信量を抑える。Replica単位の拒否をサービス全体の過負荷と判断する場合や、Retry・CBと反応が重なる場合を調べる。 | 送信を絞った後も、すでに待っている処理が資源を持ち続ける。 |
| 8 待ち続けることをやめる | Timeout、Cancellation | 呼び出し側の待機終了と、依存先の実処理終了のずれをモデル化する。Timeoutを見てRetryが新しい試行を始めたり、CBが障害と判断したりする条件を調べる。 | 依存先と経路全体で、残り時間の認識を合わせるにはどうするか。 |
| 9 残された時間を使って処理を選択する | Deadline Propagation、Deadline-aware Execution、Cancellation Propagation | 上流から受けた時間制約に従い、下流で受付、早期終了、未送信を選ぶ。短い期限による失敗や未送信が、CBの観測やHALF_OPENの復旧試行に与える影響を調べる。 | 負荷が高いときに、同時に占有される処理枠をどう抑えるか。 |
| 10 共有リソースを保護する | Concurrency Limiting、Bulkhead | 固定容量を守る制御が、何を開始・終了として枠を取得・解放するかを決める。Cancellationの適用や確認が遅れる場合と、複数のローカル枠を合成した上限を扱う。 | 追加試行でレイテンシを改善するには、誰がその処理枠を負担するか。 |
| 11 遅いリクエストを待たない | Hedged Requests | 遅い完了の観測をもとに別の試行を送る。LBが同じ障害領域を選ぶ場合、Retryと追加予算が重なる場合、先着後のCancellationが遅れる場合を比較する。 | 限られた処理枠を、どの機能・ユーザーに優先して配るか。 |
| 12 限られた処理能力を配分する | Load Shedding、Priority | 負荷や重要度に基づく拒否が、上流のAdaptive ThrottlingやRetryに届く。どの要求を守れるか、誰が過度に阻害されるかを確かめる。 | 一部の処理を省略するとき、どの品質で応答を返せるか。 |

部末の図では、第I部までに導入した送信許可・受付制限・振り分けと、今回追加した送信量・時間・処理枠の制御を重ねる。たとえばTimeoutの結果を受けてRetryが送信を増やす一方で、元の実処理が処理枠を占有している関係を示す。

### 第III部 レスポンスの品質を制御する

応答を返せるかに加え、返した情報の完全性や鮮度、ユーザーが使える機能を扱う。縮退中の応答は、ユーザーと他の制御器にとって異なる意味を持つ。

| 章 | 追加するプラクティス | 分析する制御の相互作用と検証テーマ | 次章への課題 |
|---|---|---|---|
| 13 すべての情報を取得する必要はあるか | Partial Response | BFFが必須と任意の情報を区別し、CBの遮断や残り時間に応じて部分応答を選ぶ。HTTP 200を受け取るユーザーや運用側が、欠損を把握できる条件を調べる。 | 必須情報を取得できないときに、どんな代替なら機能を提供できるか。 |
| 14 正常ではないが利用できる状態を作る | Fallback、Graceful Degradation | 代替を選ぶ制御が、Load Sheddingや部分応答と組み合わさる。代替先への集中や、成功扱いの応答が障害を見えにくくする条件を調べる。 | 依存先への問い合わせを省くとき、返す情報と負荷にどんな条件が必要か。 |

### 第IV部 キャッシュによって負荷と鮮度を制御する

キャッシュはどのデータを返し、依存先へ問い合わせるかを変える。その結果が下流の負荷、CBが得る観測、ユーザーに届くデータの鮮度に反映される。

| 章 | 追加するプラクティス | 分析する制御の相互作用と検証テーマ | 次章への課題 |
|---|---|---|---|
| 15 依存先への通信そのものを減らす | Local Cache、Shared Cache | LocalとSharedのどちらが応答するかで、CB・Rate Limitの対象になる通信と負荷が変わる。Shared Cacheの障害時に各ReplicaがDBに問い合わせる構成と、Localで吸収できる構成を比較する。 | 複数層が個々の鮮度規則を守っても、ユーザーに古いデータが届く条件を調べる。 |
| 16 キャッシュの保証を合成する | Multi-layer Cache、TTL、Invalidation | Client、BFF、Serviceの各層がTTLや失効通知に従う。受領時にTTLを再設定する場合と元データの取得時刻を引き継ぐ場合で、全体の鮮度上限がどう変わるかを確かめる。 | 障害時にどの程度古いデータを返すことを許容するか。 |
| 17 古いデータを使って障害に耐える | Stale-if-error、Stale-while-revalidate | CBや期限到達の結果を受けて古い値を返す。可用性と鮮度の制約を照合し、縮退した応答が下流障害や実需要の観測を覆う場合を扱う。 | 縮退結果や欠損・エラー自体をキャッシュすると何が残るか。 |
| 18 障害の結果をキャッシュする | Negative Caching、Cacheability Control | エラーや欠損をキャッシュするとRetryが追加の下流負荷を生まない場合がある。復旧後も古い失敗が返り続ける条件と、キャッシュ可能性を決める責務を扱う。 | 同時に失効したキーへの問い合わせが、どの共有資源に集中するか。 |
| 19 キャッシュによる負荷集中を防ぐ | Singleflight、Request Coalescing、TTL Jitter | Replicaがそれぞれ重複問い合わせを抑えても、共有DBにHot Keyの問い合わせが集中する。RetryやHedgingの追加試行も含め、抑制が効く範囲を調べる。 | Replica数が変わると、共有資源の負荷と各制御器の判断がどう変わるか。 |

### 第V部 処理能力とライフサイクルを制御する

処理能力や稼働状態を変える制御が加わる。動いている台数、通信を受けられる台数、キャッシュが温まった台数を区別し、構成自体が変化する間の安全制約を扱う。

| 章 | 追加するプラクティス | 分析する制御の相互作用と検証テーマ | 次章への課題 |
|---|---|---|---|
| 20 需要に応じて処理能力を変化させる | Horizontal Autoscaling、Stabilization Window、Scale Velocity Limiting | CBの遮断やRate Limitの拒否が、Autoscalerから見える需要を変える。Scale In後の流量再開と、Scale Out後のCold CacheによるDB負荷が次の障害判断に戻る条件を調べる。振動、復旧性、Metastable Failureを扱う。 | Replicaの追加を、どの条件で通信を受けられる処理能力として数えるか。 |
| 21 安全に稼働状態へ到達する | Startup Dependency Check、Readiness Control | 起動時や稼働中の依存先観測によりReadyを制御する。Autoscaling、共有依存先の障害、Panic Modeの候補集合と合わせ、新規参加の阻害や循環依存を調べる。 | Readyになってから実際に十分な処理能力を出せるまで、何を制御するか。 |
| 22 新しいReplicaを安全に参加させる | Cache Warming、Slow Start | キャッシュ準備の負荷と、新ReplicaへLBが流す交通量を調整する。Readiness、Autoscaler、Rate Limiterがどの観測から容量を見積もるかを比較する。 | 一時的な遅さや依存先障害を、いつプロセス再起動の理由にするか。 |
| 23 自動復旧が障害を悪化させる | Liveness Control、Automatic Restart | 生存判定によるRestartがLocal Cacheを失わせ、起動時判定や下流負荷を変える。障害が残る間に繰り返し再起動する条件や、その影響範囲を調べる。 | 稼働中のReplicaを外すとき、残る処理と需要をどう扱うか。 |
| 24 安全にシステムから離脱する | Graceful Shutdown、Connection Draining | Autoscalerが縮小を決め、LBが新規送信を止めた後も実行中処理が残る。停止、Cancellation、Retry、枠の解放とキャッシュ消失の順序を調べる。 | 停止と起動を繰り返す間に、異なる版の制御がどう合成されるか。 |
| 25 異なる制御機構が混在する | Rolling Update | 新旧のCB・Retry・Cache・Readinessが混在する。Replicaごとの局所仕様が違っても、構成変更中にどの安全制約を維持できるかを検討する。 | 更新後の構成で、これまでの安全制約の前提が成り立つかを点検する。 |

第20章は、それまで導入した複数の制御が一つのシステムでどう影響し合うかを扱う。CBが変えた流量をAutoscalerがどの地点で観測し、Replica数の変更がキャッシュと下流の負荷をどう変え、再びCBの判断に戻るかを制御構造に表す。詳細な成立条件は第20章の分析題材に記す。[Autoscalingによる制御機構の連鎖障害](./chapter-scenarios.md#autoscalingによる制御機構の連鎖障害第20章の主要題材)

## 6. 段階的な公開・執筆管理

Living Bookでは、各章を二回に分けて公開する。初回は「はじめに」と1-1を掲載する。その次は1-2と1-3を同時に掲載する。以後は2-1、2-2と2-3、3-1、3-2と3-3の順に進める。

- 第1節は、前章までの構成でユーザーに起きる問題を具体例で示すところから始める。対応するプラクティスの動作と実装資料を示した後、節末で既存の制御と組み合わせたときに何が起きるかを問う。
- 第2節と第3節を加える更新では、合成した制御のSTPA分析とZ3Pyによる検証、実務に必要な判断を同時に届ける。読者が第2節を飛ばすためのリンクを用意する。

`books/reliability-control-composition/config.yaml` の `chapters` を掲載範囲とする。ZennのGitHub連携では、ここに記載したMarkdownが指定順に同期される。[Zenn CLIガイド](https://zenn.dev/zenn/articles/zenn-cli-guide)

| コマンド | 操作 |
| --- | --- |
| `pnpm book:stage 1-1` | 「はじめに」と1-1を掲載対象にする。 |
| `pnpm book:stage 1-3` | 1-2と1-3を同時に掲載対象に加える。 |
| `pnpm book:stage 2-1` | 第1章までと2-1を掲載対象にする。次の境界は `2-3`。 |
| `pnpm preview:release` | 現在の掲載範囲だけをZenn CLIで確認する。 |
| `pnpm preview` | 全25章を節番号順でプレビューし、原稿の編集を反映する。 |
| `pnpm preview:all` | 全原稿のスナップショットをZenn CLIで確認する。 |

掲載範囲を選ぶコマンドは `chapters` と節へのリンクを整える。後の更新へのリンクは、その節が掲載対象になった時点で表示する。Zennで公開する時点で `published: true` を設定し、連携先のブランチに更新を反映する。

各章の分析・判断は[各章の三節構成](chapter-outline.md)に沿って書く。Z3Pyの累積モデルでは、その章で追加した制御が前の章の判断をどう変えるかを実際の送信・応答または運用判断の式に入れる。各制御器の前提、保証、安全制約を区別し、前提違反とハザードを別に問い合わせる。前章までに採用した安全制約を新しい構成でも検査し、前提や責務を変えた場合は原稿に理由を記す。ケースごとの反例、対策に必要なフィードバック、モデル外の条件は[分析・形式検証ガイド](analysis-guide.md)に沿って追う。

## 7. 参考にする資料・関連する過去の議論

- Loss、Hazard、安全制約、Control Structure、UCA、Loss Scenario。[STPA Handbook](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf)
- HTTPの受付拒否と一時的な過負荷の意味。[RFC 6585 §4](https://www.rfc-editor.org/rfc/rfc6585#section-4) · [RFC 9110 §15.6.4](https://www.rfc-editor.org/rfc/rfc9110#section-15.6.4)
- 歴史的参考：安全制約をLeanの定理にする例。[Leanで安全制約を書くと、ハザード候補がビルドエラーとして見つかる](https://zenn.dev/kokeshim0chi/articles/lean-safety-constraint-build-error)
- 歴史的参考：不変条件を保ったままモデルの粒度を変え、反例を探す例。[Leanで証明した安全性が、非同期のバッチで崩れるのをTLA+で見つける](https://zenn.dev/kokeshim0chi/articles/lean-tla-async-batch-hazard)
- 歴史的参考：反例を細かいモデルに取り込み、修正後の設計を証明する例。[TLA+が見つけた経路をLeanに取り込み、直した設計を証明する](https://zenn.dev/kokeshim0chi/articles/lean-refined-model-proof)
- 歴史的参考：有限モデルの探索と有界検査の違い。[Quintのモデル検査ガイド](https://quint.sh/docs/model-checkers)
- Client-side Adaptive Throttling。[Google SRE Book の Handling Overload](https://sre.google/sre-book/handling-overload/)
- Deadline Propagationと過負荷・連鎖障害。[Google SRE Book の Addressing Cascading Failures](https://sre.google/sre-book/addressing-cascading-failures/)
- [gRPC Deadlines](https://grpc.io/docs/guides/deadlines/)
- [Envoy Panic Threshold](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/panic_threshold)
- [Amazon Builders' Library の Implementing health checks](https://aws.amazon.com/builders-library/implementing-health-checks/)
- The Tail at Scale（Dean & Barroso、Hedged Requests）
- stale-if-errorとstale-while-revalidate。[RFC 5861](https://www.rfc-editor.org/rfc/rfc5861)
- チャプター構成とローカルプレビュー。[Zenn CLIガイド](https://zenn.dev/zenn/articles/zenn-cli-guide)

## 8. 最終的な読後の状態

読者が本書にないプラクティスに出会ったとき、その制御器が何を守り、何を観測し、どの範囲に作用するかを説明できる。そのアクションが他の制御器の観測や共有資源を変えたときに、どのハザードが生じ、どの設計前提を確認し直すべきかを自分で考えられる。

安全制約と局所仕様を明示し、反例や証明でどこまで言えるかを示しながら、責務や構成を変更し、価値とコストに照らして残すリスクを決められるようにする。

# 信頼性を支える制御機構の設計と合成 — 執筆構想・議論ログ

副題（仮）：STPAと形式検証で考える、制御機構の相互作用と保証の限界  
英題（仮）：Design and Composition of Reliability Control Mechanisms  
更新日：2026-12-02  
状態：Zenn Bookの企画・執筆用の作業文書。章構成、分析パターン、検証命題は暫定。以下のシナリオは分析候補であり、実装や形式検証を完了したものではない。

## 1. 執筆動機・読者・到達目標

コーディングエージェントの発展により、アプリケーションリポジトリのコード・設定・テストに閉じたミクロな課題は、AIに委譲できる範囲が広がっていく。一方、システム全体の信頼性には、コードに明示されていない仕様、依存関係、サービス間の相互作用、運用上の事情、事業上の要求などのコンテキストが必要になる。また、どこまで改善・保証するかは、経済合理性やリスク受容を含む意思決定である。

今後のSREには、個々のプラクティスの実装だけでなく、これらを合成したシステム全体の振る舞いを理解し、設計する能力が相対的に重要になるのではないか。従来は実装・調査・運用の経験を通じて暗黙に獲得してきた能力だが、その経験機会の一部がAIに委譲される可能性がある。個別の技術書やパターン集はあっても、設計を発展させる過程を実践的に追体験する教材は十分ではないのではないか、という問題意識が出発点である（既存書籍の網羅的調査は未実施）。

AIがミクロ、人間がマクロという固定的な役割分担を主張するものではない。問題の範囲よりも、コンテキストと評価基準がどこまで明示されているかが重要。将来AIがマクロな分析を担っても、必要なコンテキストを発見・整備し、結果を評価し、価値判断を行う能力は重要である。実装知識や現場経験が不要になるわけでもない。

主な読者はジュニア〜中堅SRE、信頼性設計を担うSWE。経験豊富な読者には設計判断だけを読める構造とする。

読後に獲得したい能力：
- Abstraction：システムを制御構造として捉える。
- Context Discovery：意思決定に不足する観測情報・前提を見つける。
- Interaction Analysis：正常に動く複数の仕組みの相互作用から障害を予測する。
- Responsibility Allocation：どの制御機構が何を担うべきかを決める。
- Verification：設計の保証と限界を明示する。
- Trade-off Analysis / Risk Acceptance：対策の価値とコストを比較し、意図的に残すリスクを決める。

**本書の目的はSTPAやLeanの習得ではなく、信頼性を支える制御機構を設計・合成する能力の獲得である。**

## 2. 本書の構成原則

| 原則（本書での仮称） | 意味 |
|---|---|
| Cumulative Architecture | 一つのアーキテクチャに制御機構を積み重ねる。導入済みの機構は原則維持するが、撤去・置換・再設計も許す。 |
| Focused Analysis | 各章では対象のHazardに関連する制御構造だけを詳細化する。省略した機構も全体には存在する。 |
| Compositional Verification | 新しい機構の局所仕様だけでなく、既存の保証や前提が合成後も成立する条件を検討する。 |
| Incremental Design Decisions | 過去の保証・前提・責務・残存リスクを引き継ぎ、必要に応じて更新・撤回する。 |

新しいプラクティスは、既存の問題や残存リスクへの対策として登場させる。対策によって新しい問題が生じることもある。最終的に全機構を必ず採用する必要はない。各章で局所分析を行いながら、後半で自然に複数機構の連鎖を扱う。独立したプラクティス集と最後だけの総合演習にはしない。

分析に関係しない機構をモデルから省く場合、その影響をゼロと暗黙に仮定せず、必要に応じて境界条件・契約・外乱として表す。局所モデルで成立した証明を、理由なく全体の保証とみなさない。

## 3. 各章の三節構成

### 第1節 プラクティス（Practice）

前章までの構成と問題、導入動機、今回追加する制御機構の目的・アルゴリズム・代表的実装・配置・適用範囲を説明する。既知の読者は省略可能。

### 第2節 合成・分析・検証（Analysis & Verification）【読み飛ばし可】

累積した構成から必要な制御構造を抽出する。STPAでLoss/Hazard/Safety Constraint/UCA/Loss Scenarioを分析し、必要に応じてLean、TLA+、数理モデル、シミュレーション、負荷試験等を選択する。反例、証明、成立条件、代替設計を比較する。完全なコードはGitHubに置く。STPAやLeanの説明は必要な場面で初めて導入し、詳説は付録に回す。

### 第3節 設計上の知見と意思決定（Design Decisions）

分析の結論を実務的な設計原則に翻訳する。何が分かったか、何を採用・変更するか、責務・保証・前提・残存リスク、次章への課題を記録する。形式的な結論と経済合理性に基づく選択を区別する。

第1節と第3節だけでも、設計の変遷と結論が理解できるようにする。第3節は第2節の要約ではなく、独立した設計判断の節とする。

## 4. 共通アーキテクチャ

初期構成：Client App → BFF → Service A/B/C。BFFは複数のサービスから読み取った情報を集約する。A/Bは必須情報、Cは任意情報を提供する。初期段階では読み取り系を中心とし、書き込みの冪等性・二重決済・分散トランザクションは将来の拡張候補（読み取りにも副作用がある可能性は別途考慮）。

```mermaid
flowchart TD
    Client[Client App] --> BFF[BFF]
    BFF --> A[Service A: 必須]
    BFF --> B[Service B: 必須]
    BFF --> C[Service C: 任意]
```

発展後の構成候補（全機構の採用を保証するものではない）：

| 場所 | 制御機構・構成 |
|---|---|
| Client | Client Cache、Retry、Deadline、Adaptive Throttling |
| BFF入口／各サービス入口 | Service Discovery、LB、Health Check、Outlier Detection、Panic Mode、Admission Control、Rate Limit、Load Shedding、Priority |
| BFF内部 | Local/Shared Cache、Aggregation、Partial Response、Fallback、Stale-if-error |
| BFF／各サービスの下流呼び出し | CB、Retry/Budget、Adaptive Throttling、Timeout/Deadline/Cancellation Propagation、Deadline-aware Execution、Hedging、Concurrency Limit、Bulkhead |
| 各サービス・Replica | Local Cache、Local Rate Limit、共有Cache、Data Store |
| ライフサイクル／外部Controller | Autoscaler、Startup Dependency Check、Readiness、Liveness、Warm-up、Slow Start、Restart、Shutdown、Draining、Rolling Update |

制御機構の配置・実行順序・スコープ（リクエスト、API、サービス、Replica、テナント、全体）・共有範囲も設計変数とする。たとえばCBをRetryの外側に置くか内側に置くかで観測対象が変わる。Service Discoveryは候補を提供する仕組みであり、LBの実装形態は固定しない。

## 5. 共通の信頼性要求

| 品質特性 | 守りたいこと |
|---|---|
| Availability | 提供可能な機能を不必要に停止しない。 |
| Fault Isolation | 障害の影響範囲を局所化する。 |
| Latency | 許容される時間内に応答する。 |
| Freshness | 許容範囲の鮮度のデータを提供する。 |
| Completeness | 必要な情報が欠落しない。 |
| Resource Stability | 共有リソースを枯渇させない。 |
| Recoverability | 障害解消後に正常状態へ復帰できる。 |
| Fairness | 特定の利用者・機能が他を過度に阻害しない。 |
| Lifecycle Safety | 起動・停止・構成変更中にも必要な性質を維持する。 |

すべてを最大化・絶対保証するのではなく、事業要求に応じた優先順位・許容範囲・前提を具体化する。Safety（悪いことが起こらない）とLiveness（望ましいことがいずれ起きる）を区別する。復旧時間の上限には追加の時間・公平性・環境仮定が必要。

## 6. 最新アウトライン（全30章・暫定）

旧案の理論導入3章は廃止する。短い「はじめに」に執筆動機、共通アーキテクチャ、読み方をまとめ、第1章から具体的な題材へ入る。理論は各章の第2節または付録で必要になった時に紹介する。以下の相互作用はその章の主な焦点であり、以前の機構を削除するという意味ではない。

### 第I部 障害を隔離し、負荷を配分する

| 章 | タイトル | 追加するプラクティス | 分析・設計の焦点 |
|---|---|---|---|
| 1 | 障害の波及を防ぐ | Circuit Breaker | 過剰遮断、エラー率の限界、OPEN/CLOSED/HALF_OPEN、復旧確認、STPAとLeanの最初の題材 |
| 2 | 正常な拒否と障害を区別する | Server-side Rate Limiting | CB×429/4xx、正常な拒否と故障の区別、局所的な流量制限 |
| 3 | 局所的な過負荷を全体へ波及させない | Load Balancing | CB×Rate Limit×LB、余剰能力を活用、観測と制御のスコープ、責務の委譲 |
| 4 | 通信先の健全性を判断する | Service Discovery、Health Checking、Outlier Detection | 健全性の観測誤差・遅延、Endpoint情報の陳腐化、CBとの関係 |
| 5 | 異常判定そのものを疑う | Panic Mode、Fail Open | 健全性の誤判定、大量除外、CBによる遮断との競合、メタ制御 |

### 第II部 流量・時間・並行性を制御する

| 章 | タイトル | 追加するプラクティス | 分析・設計の焦点 |
|---|---|---|---|
| 6 | 一時的な失敗を吸収する | Retry、Backoff、Jitter、Retry Budget | CB×Rate Limit×LB×Retry、Retry Storm、多層Retry、適用順序 |
| 7 | 通信相手と協調して流量を制御する | Client-side Adaptive Throttling | Rate LimitからのFeedback、局所拒否と全体抑制、Retry/CBとの競合 |
| 8 | 待ち続けることをやめる | Timeout、Cancellation | クライアントの待機終了とサーバーの実処理終了の乖離、CB・Retry |
| 9 | 残された時間を使って処理を選択する | Deadline Propagation、Deadline-aware Execution、Cancellation Propagation | 残時間による早期終了／未送信、時間予算配分、短すぎるDeadlineとCBの誤遮断、HALF_OPENの観測 |
| 10 | 共有リソースを保護する | Concurrency Limiting、Bulkhead | RPS制限と同時処理数の違い、Timeout/Cancellation/Retry、処理枠の解放、共有資源の保証 |
| 11 | 遅いリクエストを待たない | Hedged Requests | Tail Latencyと重複負荷、Retry・LB・Deadline・Cancellation・Concurrency Limit |
| 12 | 限られた処理能力を配分する | Load Shedding、Priority | Rate Limit・Adaptive Throttling・Retry、重要機能の優先、Fairness |

### 第III部 レスポンスの品質を制御する

| 章 | タイトル | 追加するプラクティス | 分析・設計の焦点 |
|---|---|---|---|
| 13 | すべての情報を取得する必要はあるか | Partial Response | 必須／任意情報、CB・Timeout・Deadline-aware Execution・Retry、HTTP 200と実体の乖離 |
| 14 | 正常ではないが利用できる状態を作る | Fallback、Graceful Degradation | Partial Response・CB・Load Shedding、障害の隠蔽、代替経路への集中 |

### 第IV部 キャッシュによって負荷と鮮度を制御する

| 章 | タイトル | 追加するプラクティス | 分析・設計の焦点 |
|---|---|---|---|
| 15 | 依存先への通信そのものを減らす | Local Cache、Shared Cache | CB・LB・Rate Limit、共有Cache障害、Local Cacheがない場合のBlast Radius |
| 16 | キャッシュの保証を合成する | Multi-layer Cache、TTL、Invalidation | Client/BFF/Service、元データの鮮度と各層TTL、更新・失効の競合 |
| 17 | 古いデータを使って障害に耐える | Stale-if-error、Stale-while-revalidate | CB・Partial Response・Fallback・Deadline、鮮度と可用性、障害の隠蔽 |
| 18 | 障害の結果をキャッシュする | Negative Caching、Cacheability Control | Partial Responseやエラーのキャッシュ、Retry・Stale-if-error、復旧後も残る影響 |
| 19 | キャッシュによる負荷集中を防ぐ | Singleflight、Request Coalescing、TTL Jitter | Stampede・Hot Key、Retry/Hedging、分散した局所制御と共有リソース |

### 第V部 処理能力とライフサイクルを制御する

| 章 | タイトル | 追加するプラクティス | 分析・設計の焦点 |
|---|---|---|---|
| 20 | 需要に応じて処理能力を変化させる | Horizontal Autoscaling、Stabilization Window、Scale Velocity Limiting | CB・Rate Limit・Cache・DBの連鎖障害、需要の隠蔽、振動、Metastable Failure、復旧保証 |
| 21 | 安全に稼働状態へ到達する | Startup Dependency Check、Readiness Control | 起動時と継続判定の違い、CB・Cache・Autoscaling・Panic Mode、循環依存 |
| 22 | 新しいReplicaを安全に参加させる | Cache Warming、Slow Start | Readiness・Autoscaling・LB・Rate Limit、Cold Cache、Warming自体の負荷 |
| 23 | 自動復旧が障害を悪化させる | Liveness Control、Automatic Restart | 再起動ループ、Local Cache消失、StartupとAutoscaling |
| 24 | 安全にシステムから離脱する | Graceful Shutdown、Connection Draining | LB・Retry・Cancellation・Autoscaling、処理中断と資源解放、Cache消失 |
| 25 | 異なる制御機構が混在する | Rolling Update | 新旧のCB/Retry/Cache/Readiness設定の混在、構成変更中の保証 |

### 第VI部 信頼性設計の方法論を抽出する

| 章 | タイトル | 内容 |
|---|---|---|
| 26 | 制御機構の相互作用を分類する | 各章の問題を再利用可能な分析パターンへ一般化 |
| 27 | 信頼性の保証を合成する | Assume-Guarantee Reasoning、部分モデルから全体への保証、必要な観測と制御 |
| 28 | どこまで保証するべきか | 経済合理性、SLO/Error Budget、責務分担、リスク受容 |
| 29 | 設計上の前提を本番環境で検証する | Observability、Assumptionの監視、モデルと現実の乖離、再評価条件 |
| 30 | AI時代における信頼性設計 | コンテキストの獲得、AIによる分析・検証支援、人間の意思決定、育成 |

最終部の内容は実際の分析を通じて得た知見によって組み替える。理論や結論を先に固定しない。

## 7. これまでの議論で得られた具体的な分析題材

以下は執筆時の出発点となるシナリオ・仮説。実際に成立する条件、反例、対策の有効性は今後検証する。

### 7.1 Circuit Breaker：観測の限界と制御範囲（第1〜3章）

CBは通常CLOSED、遮断時OPEN、復旧試行時HALF_OPEN。制御対象は下流サーバーそのものではなく、呼び出し側の通信の実行可否。アルゴリズムの閾値（例：失敗率50%）は要求そのものではない。具体的なライブラリのデフォルト設定は執筆時に確認する。

Loss/Hazardの候補：依存先の障害が無関係なユーザーや機能へ波及する／保護機構による不要な停止。共有リソースの枯渇、提供可能な通信の過剰遮断、復旧後の一斉送信による過負荷、復旧済みなのに遮断が継続する状態を分析する。

- 250 RPSの需要に対して100 RPSを受け付け、150 RPSを429で正常に拒否するサーバーがある。429をすべて失敗として数えれば失敗率60%になり、CBがサービス全体を遮断し得る。400等のクライアント起因のエラーも同様。ただし429を常に無視すべきという結論ではない。拒否にもコストがある場合があり、CBの目的・スコープを考える必要がある。
- API Aが全通信の60%を占めてすべて失敗すると、サービス単位CBによって正常なAPI B/Cまで遮断され得る。
- 100 RPSの10%が30秒滞留すると定常状態で約300件の追加in-flightが生じる（到着率と処理時間が安定する仮定）。エラー率閾値だけでは資源枯渇を防げないことがある。
- HALF_OPENの1件成功は、全流量を処理できることを意味しない。BFF各Replicaが1件ずつ試行しても、全体の試行数はReplica数に依存する。
- 一部ReplicaがRate Limitに達しているが他Replicaに余剰能力がある場合、サービス単位のCBで問題を解決するより、LBに責務を委譲する方が合理的な場合がある。全体Quota、余剰能力なし、正しい負荷情報を得られない場合は別の判断が必要。
- Retryの可否、ユーザーから見た失敗、CBが依存先の異常として扱う失敗は、それぞれ別の概念。

**Leanの最初の題材：同一の観測に対して安全な制御が存在しない場合。**

2つのWorldを考える。Aは実障害で通信を継続すると共有資源を枯渇させるため遮断が必要。Bは正常なRate Limitによる拒否であり、成功可能な通信を維持するため許可が必要。両Worldで観測される失敗率が60%だとすると、その失敗率だけを利用する決定的な二値Controllerは両方の要求を同時には満たせない。

一般化候補：観測Oについて O(s1) = O(s2) で、各状態の安全なAction集合の共通部分が空なら、OのみからActionを選ぶ決定的なPolicyは両状態で安全になれない。これはその抽象モデルと定義した安全要求についての不可能性であり、実際のCB全般の不可能性ではない。観測履歴、能動的な試行、ランダム化、時間、追加Actionを含める場合はモデルを拡張する。

Leanの簡易スケッチ（未コンパイル）：

```lean
inductive World where
  | overload | healthyThrottling

inductive Action where
  | block | allow

-- 両世界で同じ観測値を返す単純なモデル
 def observe (_ : World) : Nat := 60

 def requiredAction : World → Action
   | .overload => .block
   | .healthyThrottling => .allow

 def Safe (policy : Nat → Action) (w : World) : Prop :=
   policy (observe w) = requiredAction w

 theorem impossible (policy : Nat → Action) :
     ¬ (∀ w, Safe policy w) := by
   intro h
   have h1 := h World.overload
   have h2 := h World.healthyThrottling
   change policy 60 = Action.block at h1
   change policy 60 = Action.allow at h2
   have bad : Action.block = Action.allow := h1.symm.trans h2
   cases bad
```

この例では人間の論理的説明でも十分である。Leanの価値は、モデルを非同期・任意のReplica数・任意の実行順序・複数の契約へ拡張し、前提を明示したまま検証を継続できるかという点にある。証明に失敗したこと自体は反例の存在を意味しない。

### 7.2 Health CheckとPanic Mode（第4〜5章）

ヘルスチェックに失敗したEndpointが多数に及んだとき、異常判定を信頼し続けず、異常判定されたHostにも通信を配分するFail Open。EnvoyではPanic Threshold、AWS ELBにはRouting Fail Open等の関連機能がある。製品ごとの閾値・優先度・対象Host集合は要確認。

- 同じ60%のHealth Check失敗でも、チェックの設定ミスなら全Hostへ流す方が可用性を維持できる。一方、実際の障害ならFail Openで影響を広げる可能性がある。Panic Modeは設定ミスを識別しているわけではない。
- 異常Host除外→残存Hostへの負荷集中→残存Hostも異常化→さらに除外、という正のFeedback Loopが成立し得る。
- LBがFail Openによって通信を回復しようとしても、その手前のCBがOPENなら通信が届かない。
- Health Checkが判定し、LB/Outlier Detectionが通信先を除外し、Panic Modeが通常の除外規則を上書きする。制御機構自体の振る舞いを制御するMeta-controlとして捉えられる（物理的に別Controllerである必要はない）。
- 起動準備未完了のHostをPanic Modeが通信対象へ戻せるかは、Discovery/LBの候補集合とReadiness除外の実装に依存する。

### 7.3 Retry、Adaptive Throttling、Hedging（第6〜12章）

Client-side Adaptive Throttlingは、サーバーからの拒否／成功等のFeedbackに基づいてクライアントの送信量を調整する。単なるBackoff、二値的なCB、RTT等を用いるAdaptive Concurrencyとは区別する。Retry-After等は有用な情報候補。収束や適正な流量を自動的に保証するわけではない。

- Retry×CB：CBがOPENで即時エラーを返し、それを上位がRetryすることで負荷を増やす。多層Retryによる試行数の乗算も考える。
- Retry×Rate Limit/Throttling：増やす制御と減らす制御の競合。Budgetをどこで共有するか。
- Adaptive Throttling×LB：一部Replicaの局所拒否によってサービス全体の送信を抑制してしまう可能性。
- Hedged Requests（Request Hedging）：例えばp95相当の時間を超えて未完了なら、別Replicaへの重複RPCを発行し、適切な先着応答を採用する。HTTP Request Smugglingとは別概念。追加負荷、同じ障害ドメインへの送信、先着後のCancellation、冪等性・副作用を扱う。
- Timeout×Concurrency Limit：クライアントの待機終了はサーバーの処理終了を意味しない。ローカルの枠を解放しても、サーバー側で処理が継続すればin-flightの上限は保証されない。
- 分散された各Controllerの局所Budgetが、共有リソースの全体上限になる条件を考える。

### 7.4 Deadline PropagationとDeadline-aware Execution（第9章）

時間を有限の資源として扱う制御。Timeoutは待機の打ち切り、Deadline Propagationは上流から下流への時間制約の伝播、Cancellation Propagationは中止の伝播。残り時間に基づく受付・早期終了・下流呼び出し省略・予算配分は、説明的にDeadline-aware Admission Control / Request Skipping / Deadline Budgetingと呼ぶ。本書の総称候補はDeadline-aware Execution。これらの名称すべてが標準パターン名というわけではない。

例：クライアントDeadline 500ms、BFFで350ms経過、残り150ms、集約・返却に20msを予約する。並行RPC A/B/Cの推定時間50/100/200msなら、A/Bを実行しCを省略する設計が考えられる。推定値を下回る時間で成功する場合もあるため、推定に基づく省略は確実な不可能性を意味しない。必須情報を省略するならエラーや代替処理、任意情報ならPartial Response等を検討する。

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

### 7.5 Partial Response、Fallback、Cache（第13〜19章）

- HTTP 200でも、Aは最新、Bは120秒前のデータ、Cは欠損、という状態があり得る。成功率だけでなく、鮮度・完全性・機能別の品質を扱う。縮退結果を通常の成功としてキャッシュすると、下流の復旧後も障害影響が残る可能性がある。
- Client/BFF/Serviceの多段キャッシュ。Localは各プロセス・端末内、Sharedは複数Replica等で共有するものと定義（共有範囲は明示する）。
- 3層で各TTL=60秒、下位から受け取るたびにTTLをリセットする条件では、元データの経過時間が合計で180秒近くになる場合がある。元の取得時刻・バージョンを伝播し、エンドツーエンドの鮮度契約を検討する。
- Local Cacheがなく、共有Cacheが障害になると、全Replicaが影響を受ける。安全なDB Fallbackの有無・容量に依存する。Local Cacheは縮退運転に使えるが、整合性・メモリ・更新負荷とのTrade-offがある。
- Stale-if-error、Stale-while-revalidate、Negative Caching、Invalidation、Eviction、TTL Jitter、Singleflight等は別の作用を持つ。期限切れデータを許容する場合も、鮮度上限や返却理由を定義する。
- CacheやPartial Responseは下流障害・実需要を隠し、CBやAutoscalerの観測に影響する。SingleflightもReplica内でのみ有効なら、Replica数に比例して同一Keyへの問い合わせが発生し得る。

### 7.6 Autoscalingによる制御機構の連鎖障害（第20章の主要題材）

ユーザー提案の中核シナリオ：CBで負荷が下がる→Autoscaleが逆に働く→Rate Limit→再度Autoscale→Local Cacheがない状態でDBアクセスが増える→Hotspot。

```mermaid
flowchart TD
    A[一時的な依存先障害] --> B[CB OPEN / 通信遮断]
    B --> C[Autoscalerが観測する負荷が減少]
    C --> D[Scale In]
    D --> E[CBが通信を再開]
    E --> F[Replicaあたり負荷増加・Rate Limit]
    F --> G[AutoscalerがScale Out]
    G --> H[Cold CacheのReplica増加]
    H --> I[DBへのアクセス集中・Hotspot]
    I --> J[依存サービスのエラー・遅延が再増加]
    J --> B
```

成立条件：CB遮断後の負荷をAutoscalerが観測すること、遮断・低負荷期間がScale Inの制約を満たすこと、復旧後に元の需要が戻ること、Replicaあたりの容量が不足すること、Rate Limitによって失われた需要や過負荷をScale Out条件が捉えること、新ReplicaのLocal Cacheが空／未整備で共有Cacheが負荷を十分吸収しないこと、特定Key/Partitionに偏りがあること、DB過負荷が再度CBに観測されること。必ず起きる現象ではない。

数値例：全体1000 RPS、10 ReplicaのLocal Cache hit率95%なら下流アクセス50 RPS。10台を追加し新Replicaのhit率0%、均等配分かつ他層で吸収されないなら、旧Replica側25 RPS＋新Replica側500 RPS＝525 RPS（10.5倍）。Scale Out自体がDB/共有Cacheへの負荷を増やす。特定PartitionのHotspotにはアクセス偏り等の条件が追加で必要。

最初の外乱が消えても内部のFeedbackによって障害が維持されるならMetastable Failureとして扱える。振動、Cascading Failure、単発の負荷増幅とは区別する。復旧のためのLiveness、一定時間での復旧（Bounded Recovery）、一定需要下の安定性、DBへの流量／in-flight上限を検証候補とする。

対策候補：Scale In条件・最小Replica数、遮断前の需要／拒否された需要の観測、Scale Velocityの制限、キャッシュを考慮したLB、Readiness、Warming、Slow Start、共有リソースに対する流量Budget、復旧時の段階的な通信再開。各対策自体が別の問題を生む可能性も扱う。第21章以降のLifecycle Controlの導入動機になる。独立した総合演習に隔離せず、累積したシステムの第20章で自然に登場させる。

### 7.7 Startup Dependency CheckとLifecycle Control（第21〜25章）

必要な依存サービスが稼働していることを初期起動時に確認し、その後Readinessをtrueにする設計。Startup Dependency Check / Dependency-aware Readinessは説明的な名称。起動時だけ依存先を確認する設計と、稼働中も継続確認する設計を区別する。

- 起動時のみ確認し、以降の依存先障害はCB、Fallback、Partial Response等へ委譲する設計と、継続確認でNot Readyへ戻す設計を比較する。
- 共有依存先を継続的Readiness条件とすると全BFFが同時にNot Readyになり、関係のない機能まで停止する可能性。依存先障害中のRestartやScale Outで新ReplicaがReadyになれないこともある。
- AがBのReadyを待ち、BがAのReadyを待つと、双方が最初からNot Readyなら循環依存による起動不能が生じ得る。これはLiveness／Deadlockの題材。
- Startup Probeの失敗が再起動につながる構成では、依存先復旧待ちとコンテナの再起動を切り分ける必要がある。Kubernetesの具体的なProbe挙動は執筆時に確認する。
- Local Cacheの準備、Connection Poolの準備、Warm-upの下流負荷、Slow Startの段階的な通信配分、Ready時点での実処理能力の差を扱う。
- Panic Modeが未準備Hostへの通信を許すかは候補集合次第。ReadinessとHealth Checkを混同しない。
- Liveness/RestartによるCache消失、再起動ループ、Scale In/Shutdown時の実行中処理・接続切断・Retry誘発、Connection Draining、Rolling Update中の新旧Controller設定の混在。

設計原則候補：正常稼働状態での安全性と、その状態へ安全に到達・復旧できることは別々に保証する必要がある。

## 8. 分析・形式検証の設計

### 8.1 三つのモデル

| モデル | 役割 |
|---|---|
| Architecture Model | 各章で累積する全体構成。制御機構の配置、スコープ、契約、共有資源を保持する。 |
| Analysis Model | 特定のHazardに関係する制御構造を切り出す。省略部分の影響を必要に応じて境界条件にする。 |
| Formal Model | State、Transition、Observation、Action、Invariant、Assumption/Guarantee等で検証したい性質を表現する。 |

制御ループは処理フローそのものではない。Controller、Controlled Process、Control Action、Feedback、Process ModelをHazardに応じてモデル化する。複数Controllerが同一Dispatcherを並行に制御する場合があり、必ずしも直列の制御階層にならない。Observer、Actuator、Environment、Reliability Contract等を分析上分離する構造（Reliability Control Loop Pattern、仮称）も検討する。

共通Leanモデルの初期スケッチ（未コンパイル・時間や並行性は未表現）：

```lean
structure ControlLoop (State Observation Memory Action : Type) where
  observe : State → Observation
  decide : Memory → Observation → Action
  update : Memory → Observation → Action → Memory
  step : State → Action → State → Prop
```

この定義で全部を扱えると仮定しない。非決定性、並行イベント、時間、共有状態、制御の適用遅延、複数の観測履歴等は必要に応じて拡張する。Leanのモジュール化自体が証明の合成を保証するわけではない。

### 8.2 分析手法の選択

STPAはLoss/Hazardと制御の相互作用・不適切な制御・Loss Scenarioの発見に利用する。Leanは形式モデルでの条件付き保証、不可能性、任意の規模・スケジュールに関する証明等に利用する。TLA+/モデル検査は並行処理や状態遷移の探索・反例発見に利用できる。必要に応じて数理モデル・制御理論・シミュレーション・負荷試験で閾値や動的振る舞いを調べる。Observabilityは前提が現実で成立するかの評価に利用する。

STPAを適用することやLeanで証明することを目的にしない。人間の論理的説明で十分なケースもある。手法選択の基準自体を読者に伝える。Separation Logic等の適用可能性は共有状態・干渉・資源分離の性質次第であり、一般にそのまま制御ループの合成を証明できるとは仮定しない。

## 9. 設計判断・保証・リスクの管理

各章末に以下の台帳を更新する。変更理由と初出章、現在の状態を追跡できるようにする。

| 項目 | 内容 |
|---|---|
| Architecture | 採用・変更・撤去した構成 |
| Assumptions | 設計・証明に必要な前提、適用範囲、確認方法 |
| Guarantees | 検証された性質と検証手法、前提 |
| Responsibilities | 制御機構・サービス・チームごとの責務 |
| Design Principles | 今回得られた一般化可能な知見 |
| Residual Risks | 意図的に受容したリスク、受容理由・条件・再評価条件 |
| Open Problems | 未解決／未検証の問題と次章への接続 |

保証の状態：Proven / Conditionally Proven / Refuted / Unverified。リスクの意思決定：Mitigate / Accept / Defer等。両者を別の軸にする（反例のある性質を意識的に受容することと、未検証のまま受容することは異なる）。

改善方法を区別する：
- 追加FeedbackやControl Actionを導入して保証を強める。
- 要求水準自体を緩和する（理想の制約と受容した制約の違いを記録）。
- 明示的な環境仮定／他Controllerの契約の下でのみ保証する。
- 実装の動作や環境を制約して保証を成立させる。
- コストや影響を評価し、残存リスクを意識的に受容する。

都合の悪い現実のシナリオをモデルから削除して証明を成立させない。仮定が空虚なものになっていないか、実際に維持できるか、Observabilityで監視できるかを確認する。形式検証は経済合理性を自動的に判断するものではない。頻度・影響・実装・運用コスト等の追加情報が必要。

必須制約、許容範囲を持つ制約、最適化目標という区別（本書の仮の整理）も検討する。受容したリスクの所有者は個々のControllerではなくシステム／サービスとして明示する。SLO/Error Budgetは判断の材料だが、すべてのLossを許容できるわけではない。

各章で確認すること：新Controllerの局所保証、既存保証の維持、前提の破壊、新Hazard、残存リスクの増減。過去の判断の撤回を失敗ではなく設計の学習として扱う。

## 10. 相互作用の分析パターン候補（非標準の暫定分類）

| 仮称 | 内容 | 例 |
|---|---|---|
| Observation Ambiguity | 異なる状態が同じ観測になる | CB、Panic Mode |
| Observation Masking | 他の制御が観測情報を隠す | CB/CacheとAutoscaling、Partial Response |
| Insufficient Control Authority | 必要なActionを選べない | 二値的CB |
| Control Scope Mismatch | 観測・制御・資源のスコープがずれる | CB、LB、Rate Limit |
| Temporal Mismatch | 観測・判断・適用が時間的にずれる | Deadline、Cancellation、Autoscaling |
| Controller Interference | 互いの効果を打ち消す | RetryとThrottling、CBとPanic Mode |
| Positive Feedback | 問題を自己増幅する | Retry Storm、Cold Cache、Health Check除外 |
| Local–Global Mismatch | 局所保証が全体保証にならない | ReplicaごとのBudget、多段TTL |
| Assumption Violation | 他機構が設計上の前提を壊す | CBとAutoscaler |
| Lifecycle Dependency | 起動・復旧・停止条件が互いを阻害する | Startup Dependency Check |
| Meta-control Conflict | 制御の判断を上書きする機構が競合する | Panic Mode、CB |
| Feedback Semantics Mismatch（追加候補） | 制御結果の理由が失われ、別機構が誤解する | Deadline不足、429、Cancellation |

分類同士は重複し得る。必要に応じて統合・分割する。執筆開始時に固定せず、具体例から一般化する。

## 11. 段階的な公開・執筆管理

Living Bookとして少しずつ公開する。全30章を最初に完成させない。最初は「はじめに」と第1章（Circuit Breaker）だけでよい。次の公開は1章ずつ増やしていく。実際の検証に応じて変更する。

1章1節＝Zennの1チャプターの方針。特に証明などの部分を読み飛ばしやすいように設計する。

Lean等のコードはGitHubに配置。各章の状態をタグ等で再現できるようにし、前章のコードや定理を不用意に上書きしない。共通定義、Controller、Properties、Chaptersを分ける案：

```text
Reliability/
├── Core/          # State, ControlLoop, Observation, Contract
├── Controllers/   # CircuitBreaker, RateLimiter, LB, Retry, Cache, Autoscaler ...
├── Properties/    # Availability, FaultIsolation, Freshness, Recoverability ...
└── Chapters/      # Ch01, Ch02, Ch03 ...
```

既存証明が維持されたか、モデル変更で前提が変わったかを確認できる形にする。モデルやコードの実装は未着手。上記はリポジトリ構成案。

### 今後の未決事項

- 第1章の具体的なBFFの仕様、Loss/Hazard、安全制約、CBの実装設定を決める。
- 同一観測の不可能性証明の具体的なモデルを作り、Leanでコンパイル・検証する。
- 章単位のArchitecture Modelと保証・リスク台帳の実際の記録フォーマットを決める。
- STPA・Lean・TLA+・シミュレーションの使い分けと共通モデルの妥当性を検討する。
- 各章でどの対策を採用し、何を経済合理性により受容するかを決定する（先に結論を固定しない）。
- Autoscalingの連鎖障害について具体的な成立条件・数値モデル・復旧性の検証方法を決める。
- 類似書籍・既存研究・実装仕様の調査、引用検証、Zennの最新制約の確認。

## 12. 参考にする資料・関連する過去の議論

以下は今まで話題に上った資料・次回の調査起点。個々の引用文や最新仕様はこの文書で再検証していない。

- Google SRE Book: Handling Overload（Client-side Adaptive Throttling） https://sre.google/sre-book/handling-overload/
- Google SRE Book: Addressing Cascading Failures（Deadline Propagation、過負荷・連鎖障害） https://sre.google/sre-book/addressing-cascading-failures/
- gRPC Deadlines https://grpc.io/docs/guides/deadlines/
- Envoy Panic Threshold https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/panic_threshold
- Amazon Builders' Library: Implementing health checks https://aws.amazon.com/builders-library/implementing-health-checks/
- The Tail at Scale（Dean & Barroso、Hedged Requests）
- RFC 5861（stale-if-error / stale-while-revalidate） https://www.rfc-editor.org/rfc/rfc5861
- STPA Handbook（Loss/Hazard、安全制約、Control Structure、UCA、Loss Scenario）
- Leanと安全制約に関する議論の起点 https://zenn.dev/kokeshim0chi/articles/lean-safety-constraint-build-error
- Zenn CLIガイド（チャプター数等） https://zenn.dev/zenn/articles/zenn-cli-guide

## 13. 最終的な読後の状態

読者が本書にない新しいプラクティスに出会っても、何を守るか、何を観測するか、どの範囲で制御できるか、どんな前提が必要か、既存の制御とどう干渉するか、誰に責務を委ねるか、いくらのコストでどこまで保証するか、何を受容するかを自分で考えられるようになること。

**信頼性を支える仕組みを知っていることから、それらを組み合わせたシステムの信頼性を設計できることへ。**

完成した設計だけを見せるのではなく、問題を発見し、対策を試し、保証の限界を知り、時には対策を見送り、設計を発展させる過程そのものを教材とする。

---
title: "1-2 合成・分析・検証 — フィードバックが届く前の枯渇"
---

:::message
この節では、STAMPに基づく分析手法であるSTPAを使い、Circuit Breakerに求められる制御と安全制約を整理します。Leanによる形式検証で、モデル上の振る舞いを確かめます。

分析と検証は専門的な内容です。実務に必要な制御や安全制約だけを把握したい方は、この節を飛ばして第3節へ進んでください。

[1-3 設計判断へ進む](./01-circuit-breaker-decisions)
:::

## 1. 分析の目的を定める

BFFの集約APIにはサービスAとサービスBの情報が必要です。BFFにはサービスA、サービスB、サービスCに一つずつCBがあり、集約APIへのリクエストは同じスレッドプールを使います。この節では、サービスBとサービスCが健全な状態で、サービスAの応答待ちがBFFの枠を占有したときに、後続のクライアントにどう波及するかを扱います。

### 損失

| ID | ユーザーにとっての損失 |
| --- | --- |
| L1-1 | クライアントが、集約APIの結果を許容時間内に受け取れない。 |
| L1-2 | ユーザーが、サービスAの情報を必要とする機能を、必要な情報がそろう状況で利用できない。 |

### ハザードとシステムの安全制約

| ID   | ハザード                                                                                           | 安全制約                                                        |
| ---- | ---------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| H1-1 | 後続のリクエストが待機しており、サービスAへの呼び出しがBFFの共有枠をすべて占有している。［L1-1］                                           | SC1-1　後続のリクエストが待機する間、サービスAへの呼び出しでBFFの共有枠が埋まる状態を防ぐ。          |
| H1-2 | サービスAが通常の要求を処理でき、BFFとサービスBにもサービスAの情報を必要とするリクエストに応答する余裕があるとき、BFFがサービスAへの通常呼び出しを一律に遮断している。［L1-2］ | SC1-2　サービスAの情報を必要とするリクエストを処理できるとき、サービスAへの通常呼び出しの不要な一律遮断を防ぐ。 |

たとえばH1-1がユーザーの許容時間まで続くと、L1-1につながります。ハザードの記述には、その時点でシステムがどんな状態にあるかを置きます。

## 2. 制御構造を描く

完了結果を観測する初期CBでは、応答が遅れている間に共有枠が埋まり、その後で遮断が始まることがあります。次のミニスライドでその順序を追います。

```html-embed
<style>
.cb-deck{box-sizing:border-box;max-width:100%;padding:1rem;border:1px solid #94a3b8;border-radius:.7rem;background:#fff;color:#1f2937;font:14px/1.5 system-ui,sans-serif}
.cb-deck input{accent-color:#2563eb}
.cb-deck .select{display:flex;align-items:center;gap:.35rem;flex-wrap:wrap}
.cb-deck .select label,.cb-deck .step label{cursor:pointer;border:1px solid #64748b;border-radius:.4rem;padding:.3rem .65rem}
.cb-deck input:checked+label{background:#1d4ed8;color:#fff;border-color:#1d4ed8}
.cb-deck .pages{flex-basis:100%;min-width:0}
.cb-deck .page{display:none;min-height:185px;padding:.8rem 0}
#cb-delay-1:checked~.pages .s1,#cb-delay-2:checked~.pages .s2,#cb-delay-3:checked~.pages .s3{display:block}
.cb-deck .flow{display:grid;grid-template-columns:1fr auto 1fr auto 1fr;align-items:center;gap:.7rem}
.cb-deck .node{padding:.8rem;border:1px solid #64748b;border-radius:.55rem;text-align:center;background:#f1f5f9}
.cb-deck .arrow,.cb-deck .feedback{text-align:center;font-weight:600}
.cb-deck .feedback{margin-top:.8rem}
.cb-deck .note{margin:.8rem 0 0}
.cb-deck .step{display:flex;align-items:center;justify-content:space-between;margin-top:.8rem}
.cb-deck .state{font-weight:700}
html[data-theme="dark"] .cb-deck{background:#111827;color:#e5e7eb}
html[data-theme="dark"] .cb-deck .node{background:#1f2937;border-color:#94a3b8}
@media(prefers-color-scheme:dark){.cb-deck{background:#111827;color:#e5e7eb}.cb-deck .node{background:#1f2937;border-color:#94a3b8}}
@media(max-width:480px){.cb-deck .flow{grid-template-columns:1fr}.cb-deck .arrow{padding:.1rem}}
</style>
<div class="cb-deck">
  <div class="select">
    <input id="cb-delay-1" name="cb-delay-slides" type="radio" checked><label for="cb-delay-1">1. Request</label>
    <input id="cb-delay-2" name="cb-delay-slides" type="radio"><label for="cb-delay-2">2. Waiting</label>
    <input id="cb-delay-3" name="cb-delay-slides" type="radio"><label for="cb-delay-3">3. Result</label>
    <div class="pages">
      <section class="page s1">
        <p class="state">Closed Circuit</p>
        <div class="flow"><div class="node">BFF Circuit Breaker</div><div class="arrow">Allow →</div><div class="node">Shared Thread Pool</div><div class="arrow">Call →</div><div class="node">Service A</div></div>
        <p class="note">The CB allows a normal call, which occupies a shared pool slot while it runs.</p>
        <div class="step"><span>1 / 3</span><label for="cb-delay-2">Next →</label></div>
      </section>
      <section class="page s2">
        <p class="state">Closed Circuit</p>
        <div class="flow"><div class="node">BFF Circuit Breaker<br>No completed result yet</div><div class="arrow">Waiting Call →</div><div class="node">Shared Thread Pool<br>Occupied slot</div><div class="arrow">← Slow response</div><div class="node">Service A</div></div>
        <div class="feedback">Completion result: not received</div>
        <p class="note">Without completed-call feedback, the CB can keep allowing calls as the pool fills.</p>
        <div class="step"><label for="cb-delay-1">← Previous</label><span>2 / 3</span><label for="cb-delay-3">Next →</label></div>
      </section>
      <section class="page s3">
        <p class="state">Open Circuit</p>
        <div class="flow"><div class="node">BFF Circuit Breaker</div><div class="arrow">← HTTP 5xx Feedback</div><div class="node">Shared Thread Pool</div><div class="arrow">← Completed</div><div class="node">Service A Call</div></div>
        <div class="feedback">New normal call → Blocked</div>
        <p class="note">After the failure completes, the CB can open; later requests may already be waiting for shared pool capacity.</p>
        <div class="step"><label for="cb-delay-2">← Previous</label><span>3 / 3</span></div>
      </section>
    </div>
  </div>
</div>
```

| 構成要素 | この章での役割 |
| --- | --- |
| 制御器 | BFF内のCircuit Breaker（CB）。完了した呼び出しの結果をもとに、サービスAへの次の呼び出しを制御する。 |
| 制御対象 | BFFからサービスAへの呼び出しの開始。通常の呼び出しと復旧試行がある。 |
| フィードバック | 完了した呼び出しのHTTPステータスや結果。初期のCBはサービスAが返した5xxをすべて失敗として数える。 |
| プロセスモデル | CBの内部にあるCLOSED・OPEN・HALF_OPENの状態、観測済みの結果、復旧試行の状況。 |
| 共有資源 | サービスAの応答を待つ処理と、後続のリクエストの処理には同じスレッドプールを使う。実際の空き枠と、CBが観測済みの結果は別の情報である。 |

この節では、通常の呼び出しを遮断するという制御アクションと、復旧試行を1件許可するという制御アクションを調べます。前者はOPENの間継続し、提供されていない間は通常呼び出しを通せます。後者は1件の開始可否を決める離散的なアクションです。

## 3. 不適切な制御アクション（UCA）を特定する

STPA Handbookの4つのガイドワードを、各制御アクションに当てます。各UCAには、制御器、ガイドワード、対象アクション、危険になる文脈、対応するハザードを記します。文脈には、CBの見立てを生んだ理由に先立って、実際のシステムの状態を書きます。継続時間のガイドワードは、継続するアクションに適用します。[STPA Handbook、pp. 36–41](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=36)

「提供する」には、提供自体が危険になる文脈のほか、パラメータが不適切、制御の量や方向が不適切、すでに提供したアクションを繰り返す、適用する速さが不適切といった観点があります。制御アクションが指定できる値に応じて検討します。たとえば第2章では、遮断する対象範囲をパラメータとして扱います。[STPA Handbook、pp. 38–39](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=38)

### CA1-1　CBがサービスAへの通常の呼び出しを遮断する

| ガイドワード           | UCAと対応するハザード                                                                                               |
| ---------------- | ---------------------------------------------------------------------------------------------------------- |
| 提供しない            | UCA1-1　サービスAの応答待ちで共有枠の残りが少なく、後続のリクエストが到着し得るとき、CBが通常呼び出しの遮断を提供しない。［H1-1］                                    |
| 提供する             | UCA1-2　サービスAは正常に通常の要求を処理でき、集約APIのほかの依存先とBFFにも余裕があるとき、CBがOPENになり、サービスAへの通常呼び出しを一律に遮断する。［H1-2］               |
| 早すぎる・遅すぎる・順序が違う  | UCA1-3　サービスAの応答を待つ呼び出しが共有枠を使い切った後に、CBが遮断を開始する。［H1-1］                                                       |
| 早く止めすぎる・長く適用しすぎる | UCA1-4　サービスAの応答がまだ滞留し、送信を再開すると共有枠が尽きるとき、CBが遮断を早く解除する。［H1-1］ UCA1-5　通常の要求を受け付けてよい条件がそろった後も、CBが遮断を続ける。［H1-2］ |

### CA1-2　CBがサービスAへの復旧試行を1件許可する

| ガイドワード | UCAと対応するハザード |
| --- | --- |
| 提供しない | UCA1-6　サービスAが復旧し、サービスAへの呼び出しを必要とするリクエストが届き、安全に試行する枠もあるときに、CBが復旧試行を許可しない。この構成で解除判断には試行の結果が必要なため、通常呼び出しの遮断が続き得る。［H1-2］ |
| 提供する | UCA1-7　サービスAへの呼び出しが引き続き滞留しているときに、CBが後続のリクエストを処理する最後の枠を使う復旧試行を許可する。［H1-1］ |
| 早すぎる・遅すぎる・順序が違う | UCA1-8　先の試行がまだサービスAを待っており、次の試行が共有枠を使い切るとき、CBが先の試行の完了を待たずに次の試行を許可する。［H1-1］ |
| 早く止めすぎる・長く適用しすぎる | 該当なし。このアクションの単位は1件の開始許可。試行による枠の占有と次の試行開始の順序は、上のUCAで扱う。 |

これらから、たとえば、CBは共有枠を使い切る前に遮断を有効にする［UCA1-1、UCA1-3］、復旧条件がそろうまで遮断を維持し、そろったら解除する［UCA1-2、UCA1-4、UCA1-5］、復旧試行のための枠と同時試行数を管理する［UCA1-6〜UCA1-8］という制御器の制約を導けます。その制約を満たすだけの観測があるかは、次の段階で確かめます。

## 4. Loss Scenarioを特定する

Handbookに従い、UCAが選ばれる理由と、適切に選ばれたアクションが実行されなかったり効かなかったりする理由を調べます。同じハザードでも、原因によって必要な対策が変わります。[STPA Handbook、pp. 43–50](https://psas.scripts.mit.edu/home/get_file4.php?name=STPA_Handbook.pdf#page=43)

### UCAが発生する経路

1. LS1-1　完了した結果が届く前に枠が埋まる。 実際にはサービスAの処理が滞留している。BFFのCBへのフィードバックは完了した呼び出しに限られるため、CBはCLOSEDのまま通常呼び出しを通す。最初の5xxが返るまでに共有枠が埋まり、後続のリクエストがBFFで待たされる。［UCA1-1、UCA1-3 → H1-1 → L1-1］
2. LS1-2　以前の失敗を、復旧後の状態の判断に使う。 サービスAは新しい要求を処理できる状態に戻ったが、障害中に発行した呼び出しの5xxやタイムアウトが遅れて届く。CBはその失敗をサービスAが現在も異常だという証拠として扱い、OPENになって通常呼び出しを遮断する。［UCA1-2 → H1-2 → L1-2］
3. LS1-3　少数の試行成功を、通常流量を処理できる証拠と扱う。 サービスAは復旧試行の負荷なら処理できる。CBがその成功から通常流量も処理できると見積もって遮断を解除し、再びサービスAの応答待ちで枠が埋まる。［UCA1-4 → H1-1 → L1-1］
4. LS1-4　復旧試行の開始条件に、呼び出しの成功を要求する。CBが「サービスAへの新しい呼び出しが成功したら復旧試行を始める」という方針を取ったとする。OPENで新規呼び出しを遮断し、遮断前の呼び出しがすべて終わると、新しい結果を得るには先に復旧試行を送る必要がある。サービスAが復旧し、試行枠があり、サービスAへの呼び出しを必要とするリクエストが届いても、CBは成功を待ち続け、集約APIに必要なサービスAへの呼び出しは遮断されたままになる。［UCA1-6、UCA1-5 → H1-2 → L1-2］
5. LS1-5　完了前の試行を、空いている試行枠として扱う。 CBが試行枠の使用数を完了済みの結果だけから見積もると、実行中の試行を把握できない場合がある。次の試行を許可し、後続のリクエストに必要な残りの枠まで占有する。［UCA1-7、UCA1-8 → H1-1 → L1-1］

### 制御アクションが意図どおりに実行されない経路

6. LS1-6　遮断の判断が共有される前に送信が始まる。 CBは枠が尽きる前に遮断を指示する。ディスパッチャが新しい制御状態を適用するまで遅延があり、その間に古い許可状態でサービスAへの送信が始まる。残りの共有枠が埋まり、後続のリクエストが待たされる。［CA1-1 → H1-1 → L1-1］

## 5. Loss ScenarioをLeanで確かめる

Leanでは、BFFの共有スレッドの容量、需要、復旧試行数、CBの判定に必要な観測件数と失敗率の閾値を変数にします。集計窓の結果がCBに届くことと、OPENの待機時間が経過することは、それぞれイベントとして表します。サービスAへの呼び出しごとにBFFの枠を一つ使い、サービスBとサービスCの呼び出しは比較する間に枠を占有し続けないとします。

たとえば、共有枠が2枠あり、最初の失敗が届いた時点で観測件数と失敗率がともに閾値を満たす場合、次のような経路をたどります。

| 起きたこと | CBあり | CBなし |
| --- | --- | --- |
| サービスAの応答待ちで2枠が埋まり、次のリクエストが届く。 | 最初の失敗を観測する前なので待つ。 | 同じように待つ。 |
| サービスAへの呼び出しが1件失敗し、1枠が空く。 | 完了結果を観測してOPENになる。 | 新しい呼び出しを送れる。 |
| 待機していたリクエストの処理を始め、さらに次のリクエストが届く。 | 先のリクエストに早くエラーを返し、1枠が空いている。 | 新しいサービスAの応答待ちが枠を埋め、さらに後続が待つ。 |

クライアントがタイムアウトするには、この待ちがクライアント側の待機期限まで続く必要があります。モデルでは、その前の状態として後続のリクエストが処理枠を得られないことを確認します。

| Loss Scenario | Leanで確認したこと |
| --- | --- |
| LS1-1 | 完了結果の観測前に、CBの有無にかかわらず共有枠が埋まり、後続が待つ。 |
| LS1-2 | 復旧後に以前の失敗を受け取り、処理できる要求を遮断する。 |
| LS1-3 | 処理能力が十分に戻る前に復旧試行が成功し、通常送信の再開後に共有枠が埋まる。 |
| LS1-4 | 試行を始める前に新しい成功を要求すると、待機時間が過ぎて要求が来ても遮断が続く。 |
| LS1-5 | 実行中の試行を枠に数えない条件で、複数の試行が同時に共有枠を占有する。 |
| LS1-6 | 遮断の決定と適用が別々に進む条件で、決定後の送信が空いた枠を使う。 |

完了結果だけを待つ場合には、CBがCLOSEDのときに通常送信を通すという仕様を守っていても、枯渇しうります。送信時点の実際の占有数を使い、サービスAへの新規送信に使わない枠を確保すれば、空き枠のある状態からその送信で最後の枠が埋まるのを防げます。この性質には、観測した枠の確認と取得が同じ判断で行われることが必要です。

各経路と対策は `verification/Reliability/CircuitBreaker.lean` に置いています。`verification` で `lake build` を実行すると、OPENを適用した後の遮断、実行中の復旧試行を数える場合の上限、待機時間が過ぎた後に届く要求から復旧試行を始められる条件も検査できます。サービスAの結果を評価しても、サービスBとサービスCを含む他のサービス向けCBの状態が変わらないことも確認します。

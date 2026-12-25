---
title: "はじめに"
---

## 本書の目的

コーディングエージェントの発展により、個々のアプリケーションやリポジトリに閉じた信頼性の課題は、AIが解決してくれることが多くなりました。また、彼らは私たちよりも遥かにベストプラクティスに詳しく、またそれを私たちのプログラムに適用する方法にも詳しいです。

しかし、もし、独立した正しい機能同士の相互作用によって、システム全体が不安定になるとしたらどうでしょうか？今はまだAIエージェントへのコンテキストの与え方のプラクティスは発展途上で、異なるレイヤー（インフラとアプリケーション）や、異なるサービス間の制御装置の相互作用を正しくAIが扱うことは難しいです。

少なくともAIがそれらを上手く扱うようになるまでの間、私たちには、システム全体を対象とした設計能力が求められると考えています。

本書では、単純なWebサービスを段階的に複雑化させながら、以下の能力を養うことを目指します。

- システムを制御構造として捉える能力
- 制御機構の相互作用による障害を予測する能力
- 制御機構間の責務を適切に割り当てる能力
- 設計によって保証できる性質と、その限界を理解する能力
- 経済合理性に基づいて残存リスクを受容する能力

本書では、特に各章の2節目でGoogleのSREでも使われているSTAMP/STPAを用いて、各プラクティスを整理します。また、その整理の証明にはLeanを用います。これはどちらかというと、本書を読むAI向けの記述となっており、人間は2節目を飛ばして3節目から読んでも問題ない作りを意識しています。

## 制御機構の相互作用とは？
### 喜劇のような障害例

あるサービスは非常に熱心に信頼性のための機能を拡充させました。オートスケール、レートリミット、サーキットブレイカー、ローカルキャッシュなどです。

あるとき、ネットワーク異常により、一時的にサーバーへのリクエストが失敗し始めました。その結果、クライアントサイドで連鎖障害を防ぐために実装されているサーキットブレイカーがオープンしました。サーキットブレイカーは、エラー率が一定以上高くなると、そのサーバーへのアクセスをする前に早期に諦めるための機能です。

サーキットブレイカーがオープンしたことによって、サーバーへのリクエストはなくなり、サーバーサイドのCPU使用率も一気に低くなりました。CPU使用率を見て動作するオートスケーラーによって、サーバー台数が急激に減りました。

ネットワーク障害が復旧して、サーキットブレイカーもクローズしました。一気にリクエストがサーバーまで届いた結果、オートスケールによって普段より台数が少なくなっていたサーバー側でレートリミットが機能し始め、またエラー率が上がります。

サーバーのCPU使用率が非常に高くなったため、オートスケーラーがサーバー台数を増やし始めました。そして増えたサーバーに、クライアントから一気にトラフィックがルーティングされるようになりました。サーバーはメモリ上にローカルキャッシュを持つように設計されていましたが、起動直後はそのキャッシュの暖気が終わっていません。

その結果、DBへのクエリが増えて、一時的にDBが過負荷になり、サーバー全体でまたエラーが増え始めました。そして、またクライアントのサーキットブレイカーがオープンし、サーバーのCPU使用率が下がり、オートスケーラーがサーバー台数を減らすのです。

### この喜劇は誰のせいか？

この例ではサーバーサイドとクライアントサイドがそれぞれ独立した信頼性のための機能を持っていました。サーバーサイドはオートスケーラーやレートリミットやローカルキャッシュで、クライアントサイドはサーキットブレイカーです。

実際のシステムにおいては、この2つのシステムは別のチームによって開発されていることもあります。また、API仕様書などに、これらの機能について詳細に書いてないこともあるでしょう。

つまり、この障害は双方にとって、「知らないことを知らない（Unknown Unknowns）」ために発生した障害だったかもしれません。そして、この喜劇を防ぐのは誰にとっても難しいでしょう。

## 制御の構造を描く

私たちは日頃、シーケンス図やフロー図を使って、どのクライアントからリクエストが届き、その後どんな処理が行われるかを描きながら設計します。コンポーネント図に、コンポーネント間の大まかなデータの流れを書き込むこともあります。こうした図から処理の順序やデータの経路を読み取り、あるリクエストをきっかけにシステムの動作が時間とともにどう進むかを捉えています。

しかし、処理の流れを追うだけでは、自律的に働く制御同士の相互作用は見えにくくなります。ある制御機構がそれまでに得た情報で判断し、応答や流量を変えると、その変化を別の制御機構がフィードバックとして受け取り、次の判断を変えることがあるからです。

本書では、制御機構と、その制御機構が内部に持つ対象の見立てを手がかりに、システムを考えます。STPAでは、この見立てをプロセスモデルと呼びます。制御機構がどんなフィードバックを受けて見立てを更新し、どんな制御アクションを選び、その結果が他の制御機構にどう届くかを追うことに慣れるのが目標です。

次のミニスライドでは、制御アクション、制御対象、フィードバック、プロセスモデルの関係を段階的に示します。

```html-embed
<style>
.stpa-deck{box-sizing:border-box;max-width:100%;padding:1rem;border:1px solid #94a3b8;border-radius:.7rem;background:#fff;color:#1f2937;font:14px/1.5 system-ui,sans-serif}
.stpa-deck input{accent-color:#2563eb}
.stpa-deck .select{display:flex;align-items:center;gap:.35rem;flex-wrap:wrap}
.stpa-deck .select label,.stpa-deck .step label{cursor:pointer;border:1px solid #64748b;border-radius:.4rem;padding:.3rem .65rem}
.stpa-deck input:checked+label{background:#1d4ed8;color:#fff;border-color:#1d4ed8}
.stpa-deck .pages{flex-basis:100%;min-width:0}
.stpa-deck .page{display:none;min-height:175px;padding:.8rem 0}
#stpa-intro-1:checked~.pages .s1,#stpa-intro-2:checked~.pages .s2,#stpa-intro-3:checked~.pages .s3{display:block}
.stpa-deck .flow{display:grid;grid-template-columns:1fr auto 1fr;align-items:center;gap:.7rem}
.stpa-deck .node{padding:.8rem;border:1px solid #64748b;border-radius:.55rem;text-align:center;background:#f1f5f9}
.stpa-deck .arrow,.stpa-deck .feedback{text-align:center;font-weight:600}
.stpa-deck .feedback{margin-top:.8rem}
.stpa-deck .note{margin:.8rem 0 0}
.stpa-deck .step{display:flex;align-items:center;justify-content:space-between;margin-top:.8rem}
html[data-theme="dark"] .stpa-deck{background:#111827;color:#e5e7eb}
html[data-theme="dark"] .stpa-deck .node{background:#1f2937;border-color:#94a3b8}
@media(prefers-color-scheme:dark){.stpa-deck{background:#111827;color:#e5e7eb}.stpa-deck .node{background:#1f2937;border-color:#94a3b8}}
@media(max-width:480px){.stpa-deck .flow{grid-template-columns:1fr}.stpa-deck .arrow{padding:.1rem}}
</style>
<div class="stpa-deck">
  <div class="select">
    <input id="stpa-intro-1" name="stpa-intro-slides" type="radio" checked><label for="stpa-intro-1">1. Action</label>
    <input id="stpa-intro-2" name="stpa-intro-slides" type="radio"><label for="stpa-intro-2">2. Feedback</label>
    <input id="stpa-intro-3" name="stpa-intro-slides" type="radio"><label for="stpa-intro-3">3. Update</label>
    <div class="pages">
      <section class="page s1">
        <div class="flow"><div class="node">Controller<br>Process Model</div><div class="arrow">Control Action →</div><div class="node">Controlled Process</div></div>
        <p class="note">The control action is applied to the controlled process.</p>
        <div class="step"><span>1 / 3</span><label for="stpa-intro-2">Next →</label></div>
      </section>
      <section class="page s2">
        <div class="flow"><div class="node">Controller<br>Process Model</div><div class="arrow">Control Action →</div><div class="node">Controlled Process</div></div>
        <div class="feedback">← Feedback: observed result</div>
        <p class="note">Feedback returns information about the controlled process.</p>
        <div class="step"><label for="stpa-intro-1">← Previous</label><span>2 / 3</span><label for="stpa-intro-3">Next →</label></div>
      </section>
      <section class="page s3">
        <div class="flow"><div class="node">Controller<br>Updated Process Model</div><div class="arrow">Next Control Action →</div><div class="node">Controlled Process</div></div>
        <div class="feedback">← Feedback updates the Process Model</div>
        <p class="note">The controller's model can differ from the process's actual state.</p>
        <div class="step"><label for="stpa-intro-2">← Previous</label><span>3 / 3</span></div>
      </section>
    </div>
  </div>
</div>
```

制御機構を中心としたモデル化は、シーケンス図やフロー図などとは全く異なる視点をもたらしてくれます。この視点に慣れるためには経験上、訓練が必要です。本書で紹介する具体例がその役に立つことを祈っています。

## 題材にするBFF

クライアントはBFFの集約APIを呼び出します。BFFはサービスAとサービスBから必須の情報を取得し、必要に応じてサービスCからも情報を取得します。集約APIへのリクエストは同じ上限付きのスレッドプールを使います。

```mermaid
flowchart LR
    Client[Client] -->|Request| API[BFF Aggregate API]
    API -->|Uses| Pool[Shared Thread Pool]
    Pool -->|Required information| A[Service A]
    Pool -->|Required information| B[Service B]
    Pool -.->|Optional information| C[Service C]
```

第1章では、サービスAの応答待ちが共有枠を使い切り、後からBFFを呼んだクライアントまでタイムアウトし得る状況を扱います。後の章では同じ構成に制御を加え、守れる性質と、新たに生まれる問題を見ていきます。

## 読み方

本書は、信頼性の設計を担うソフトウェアエンジニアやSREを読者と想定しています。

各章は、三つのチャプターに分かれます。目次の「1-2」は第1章の第2節を表します。各章はまず第1節を公開し、次の更新で第2節と第3節を公開します。最初の節で制御機構がどこに入り、何をするかを説明します。次の節で、STPAの分析と、小さなモデルによる反例や証明を扱います。最後の節では、観測や責務をどう設計し、どんなリスクを受け入れるかを考えます。

2節目のSTPAによる分析とLeanを用いた形式検証は主に読者にAIを想定しています。人間の皆さんは、その2節から得られた結論が整理されている3節目を直接読むことを推奨します。もちろんSTPAや形式検証に興味のある方は2節も読んでみてください。

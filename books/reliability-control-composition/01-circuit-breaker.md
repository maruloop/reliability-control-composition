---
title: "1-1 Circuit Breaker — 障害の波及を防ぐ"
---

## サービスAの遅延が後続のリクエストに波及する

マイクロサービスを使ってユーザーに一つの機能を提供するとき、複数のサービスから情報を集めることがあります。本書では、クライアントからリクエストを受け付け、後段のサービスから取得した情報を返すBFF（Backend for Frontend）を題材にします。

```mermaid
flowchart TD
    Client["Client"] --> BFF["BFF (Aggregation API)"]
    BFF -->|"Required"| ServiceA["Service A"]
    BFF -->|"Required"| ServiceB["Service B"]
    BFF -->|"Optional"| ServiceC["Service C"]
```

BFFには集約APIが一つあります。各リクエストはサービスAとサービスBの情報を必要とし、サービスCの情報は必要に応じて取得します。すべてのリクエストは同じ上限付きのスレッドプールを使います。

サービスAがすぐにエラーを返せば、BFFはサービスAの情報を必要とするリクエストにエラーを返し、スレッドを解放できます。サービスAの応答が遅い場合、BFFは応答を待つ間もスレッドを占有します。その待ちで共有プールが埋まると、後からBFFに届いたリクエストも空きスレッドを待ちます。その間にクライアント側の待機期限に達することがあります。

```mermaid
flowchart TD
    Fault["Service A failure"]
    Delay["Service A responses slow down"]
    Waiting["More threads wait for responses"]
    Pool["BFF thread pool fills up"]
    Impact["Later requests wait for a BFF thread"]
    Timeout["Clients may time out"]

    Fault --> Delay --> Waiting --> Pool --> Impact --> Timeout
```

障害の影響範囲（blast radius）を考えるときは、サービスAの応答待ちがどこまで波及するかを見ます。この構成では、BFFに後から届いたリクエストまで処理開始を待ち、その間もクライアントが応答を待つことになります。

## Circuit Breakerで新しい呼び出しを遮断する

BFFには、サービスA、サービスB、サービスCに対してCircuit Breaker（CB）を一つずつ置きます。それぞれのCBは対応するサービスへの呼び出しの完了結果をフィードバックとして受け取り、そのサービスへの次の呼び出しを許可するか、送信前に遮断するかを決めます。

```mermaid
flowchart LR
    Client["Client"] --> API
    subgraph BFF["BFF (Shared Thread Pool)"]
        API["Aggregation API"]
        API -->|"Required"| CBA["Circuit Breaker A"]
        API -->|"Required"| CBB["Circuit Breaker B"]
        API -->|"Optional"| CBC["Circuit Breaker C"]
    end
    CBA --> ServiceA["Service A"]
    CBB --> ServiceB["Service B"]
    CBC --> ServiceC["Service C"]
```

以下では、サービスAへの呼び出しを制御するCBに注目します。サービスAへの呼び出しを遮断したとき、BFFはサービスAの応答を待たずに、その情報を必要とするリクエストにエラーを返せます。このように処理を続けず早い段階で失敗を返すことを、Fail Fastと呼びます。

すでにサービスAの応答を待っている呼び出しは、完了するか打ち切られるまでスレッドを使います。スレッドが空いた後にCBが新規呼び出しを遮断できれば、BFFは次のリクエストに早くエラーを返せます。空いたスレッドが新たな応答待ちで埋まるのを防ぐことができます。

## Circuit Breakerの状態遷移

電気回路のブレーカーは、過電流が流れると回路を開いて電流を遮断します。図の左のように、接点が閉じて電流の通り道がつながった状態が閉路（CLOSED）です。閉路では回路に通電します。図の右のように、接点を開くと開路（OPEN）になり、電流は遮断されます。

![閉路では接点がつながり負荷に通電する。開路では接点が離れ電流が遮断される。](/images/reliability-control-composition/circuit-breaker-open-closed.png)

ソフトウェアのCBでも、CLOSEDでは通信を通し、OPENでは通信を遮断します。一定時間後に復旧を確かめるため、一部の通信を試せるHALF_OPENという状態があります。

| 状態 | 振る舞い |
| --- | --- |
| CLOSED（閉路） | 新しい呼び出しを許可し、完了結果を記録する。失敗の集計が条件を満たすとOPENに移る。 |
| OPEN（開路） | 新しい通常の呼び出しを遮断する。設定した待機時間が過ぎると、復旧試行が可能になる。 |
| HALF_OPEN | 限られた呼び出しを復旧試行として許可する。その結果から、通常の送信を再開するか、遮断を続けるかを決める。 |

```mermaid
stateDiagram-v2
    [*] --> CLOSED
    CLOSED --> OPEN: Failure threshold reached
    OPEN --> HALF_OPEN: Probe after wait
    HALF_OPEN --> CLOSED: Probe succeeds
    HALF_OPEN --> OPEN: Probe fails
```

OPENの間にも、遮断前に始まった呼び出しの結果が届くことがあります。復旧を確かめるため、HALF_OPENではサービスAに改めて呼び出しを送り、その結果を観測します。遷移の条件や試行数は、実装と設定によって決まります。

## 何をもって障害と判断するのか

障害の判断に、連続した失敗回数を使う実装もあれば、直近の呼び出しの失敗率を使う実装もあります。本書では、完了結果を集計して失敗率で判断するCBを考えます。

| 設定項目 | 設定例 |
| --- | --- |
| 観測期間 | 直近10秒間に完了した呼び出し |
| 最低観測件数 | 20件 |
| 失敗率の閾値 | 50%以上でOPEN |
| OPENの待機時間 | 10秒 |
| HALF_OPENでの試行 | 1件 |

この設定例では、直近10秒間に成功または失敗と分類した呼び出しが100件あり、失敗が60件なら、失敗率は60%です。最低観測件数と失敗率の条件を満たすため、CBはOPENに移ります。

失敗率を計算するには、どの完了結果を失敗と扱うかも決めます。本書の初期のCBは、サービスAが返したHTTP 5xxをすべて失敗として数えます。

| 呼び出しの結果 | CBでの扱いの例 |
| --- | --- |
| HTTP 200 | 成功 |
| HTTP 5xx（500番台） | 失敗 |
| 接続拒否（Connection refused） | 失敗 |
| タイムアウト（Timeout） | 失敗 |
| HTTP 400 | 集計対象外 |

分母は成功と失敗に分類した件数の合計です。たとえば不正な入力にHTTP 400を返すと、ユーザーは要求した結果を得られませんが、サービスAは入力を検証して想定どおりに応答しています。CBの失敗率は、サービスAへの送信を続けてよいかを判断するための指標です。

## 代表的な実装

Resilience4jでは、観測窓を件数または時間で設定し、HALF_OPENで許可する試行数を指定できます。[Resilience4j — CircuitBreaker](https://resilience4j.readme.io/docs/circuitbreaker)

## Circuit Breakerを導入すれば信頼性は向上するのか

CBがサービスAへの呼び出しの完了結果を観測し、BFFで次の送信を遮断する。この制御で後続のクライアントの待ちを抑え、サービスAが処理できるときは呼び出しを許可できるかを考えます。

- Circuit Breakerが遮断を判断する前（完了した呼び出しの失敗率が50%に達する前）に、BFFの共有スレッドプールが埋まるとしたら、どの時点でサービスAへの新しい呼び出しを止める必要があるでしょうか。
- サービスAの障害中に始まった呼び出しの5xx応答が復旧後に届いたとき、Circuit Breakerは処理できるリクエストまで遮断してしまわないでしょうか。
- HALF_OPENで1件が成功したとき、サービスAに通常の流量を戻してよいでしょうか。

第2節では、CBをBFFの一つの制御器として捉え、観測した結果と実際の状態がずれると、どの制御アクションが問題を起こすかを調べます。<!-- zenn-pending: [1-2 合成・分析・検証へ進む](./01-circuit-breaker-analysis) -->

実務に必要な制御と安全制約は、第3節の設計判断にまとめます。<!-- zenn-pending: [1-3 設計判断へ進む](./01-circuit-breaker-decisions) -->

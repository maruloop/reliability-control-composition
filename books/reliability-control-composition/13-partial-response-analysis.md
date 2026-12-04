---
title: "13-2 合成・分析・検証 — 部分応答の意味を制御する"
---

:::message
この節ではSTPAでPartial Response Controllerと、前章までのDeadline・CBを合成します。Leanで「必須情報を欠いた応答は部分応答として安全ではない」という中心条件を確認します。分析を飛ばす場合は[13-3 設計判断](./13-partial-response-decisions)へ進んでください。
:::

## 1. 損失、ハザード、安全制約

| ID | 内容 |
| --- | --- |
| L13-1 | ユーザーが必須のサービスAまたはサービスBの情報を欠いたまま、完全な応答だと判断する。 |
| L13-2 | 任意のサービスCの遅延で、サービスAとサービスBだけで提供できる機能まで止まる。 |
| H13-1 | 必須情報が欠けた応答を完全応答として返す。［L13-1］ |
| H13-2 | 任意情報の失敗を理由に必須情報の提供を遅らせる。［L13-2］ |
| SC13-1 | 必須情報の欠損は部分応答として返さず、明示的なエラーにする。 |
| SC13-2 | 任意情報の欠損は理由を表示しても、必須情報の期限を延長しない。 |

## 2. 制御構造

Partial Response Controllerは、サービスAとサービスB・Cの結果、各結果の必須性、残り時間を観測する。制御対象は応答の完全性と返却時点である。プロセスモデルは「必須結果がそろったか」「Cは未完了か」「欠損理由はtimeoutか拒否か」を保持する。CBのOPENは未送信を意味し、サービスCの障害そのものとは数えない。

制御対象は集約応答の完全性、プロセスモデルは必須結果・任意結果・欠損理由、フィードバックは各サービスの完了結果とDeadlineです。

## 3. 不適切な制御アクションを特定する

### CA13-1　必須性と結果に応じて応答を選ぶ

| ガイドワード | 危険になる文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | A・Bが成功しCだけが期限不足なのに部分応答を返さず、機能を停止する | H13-2／LS13-2 |
| 提供する | AまたはBが欠けたまま完全応答を返す | H13-1／LS13-1 |
| 早すぎる・遅すぎる・順序違い | Cを待ち続け返却予約を超える、またはCのtimeout確定前に欠損とする | H13-2／LS13-2 |
| 早く止めすぎる・長く適用しすぎる | 復旧後もdegradedを返し続ける | H13-1／LS13-6 |

### CA13-2　欠損理由と必須性を表示する

| ガイドワード | 危険になる文脈を含むUCA | 対応H／LS |
|---|---|---|
| 提供しない | 欠損サービスが表示されず完全応答と誤認する | H13-1／LS13-3 |
| 提供する | Cの欠損をAの欠損として表示する | H13-1／LS13-4 |
| 早すぎる・遅すぎる・順序違い | CB OPENによる未送信を実障害と確定する | H13-2／LS13-5 |
| 早く止めすぎる・長く適用しすぎる | 復旧後も古い理由コードを返す | H13-1／LS13-6 |

## 4. Loss Scenario

LS13-1ではサービスCの200 ms遅延を、BFFが必須依存先の失敗と同じ分類にする。CBが開き、サービスCへの再試行が止まるが、Partial Response Controllerは欠損理由を持たないため完全応答を返してしまう。LS13-2では、サービスCの応答を待つ実装が返却予約20 msを消費し、サービスBの結果がそろっていても期限を超える。LS13-3では、サービスCの空データを「成功」と記録し、下流キャッシュが空の完全応答を保存する。LS13-4では、任意フィールドの欠損をクライアントが再試行し続け、Rate LimiterとCBに新たな負荷を加える。

## Leanで必須性を確認する

LS13-5ではCB OPENによる未送信をCの実障害と同じ理由にし、LS13-6では任意Cの空データを完全成功としてCacheへ保存します。どちらもH13-1/H13-2からL13-1/L13-2へ追跡できます。

このモデルは返却理由、期限、キャッシュを含まない。したがって「必須情報がある場合の分類」が保証範囲であり、キャッシュの無効化とクライアントの再試行は後段の検証課題として残る。

```lean
namespace PartialResponse

inductive Field where | a | b | c

def required : Field → Bool
  | .a => true
  | .b => true
  | .c => false

def SafePartial (present : Field → Bool) : Prop :=
  ∀ field, required field = true → present field = true

theorem missingRequiredBlocksPartial (present : Field → Bool) (field : Field)
    (mandatory : required field = true) (absent : present field = false) :
    ¬ SafePartial present := by
  intro safe
  have presentRequired := safe field mandatory
  rw [absent] at presentRequired
  cases presentRequired

theorem optionalMayBeAbsent (present : Field → Bool)
    (aPresent : present .a = true) (bPresent : present .b = true) :
    SafePartial present := by
  intro field mandatory
  cases field
  · exact aPresent
  · exact bPresent
  · cases mandatory

end PartialResponse
```

## 前章までの制御を含めたLean検証

サービスCの結果が間に合わない場合にも、サービスAとサービスBがそろっている条件でだけ成功を返します。応答の種類と、必須情報の有無は別々の値です。この性質をキャッシュやFallbackを加えた集約結果にも適用します。

:::details Leanで命題を確認する

```lean
import Reliability

#check Reliability.ResponseControl.replyRequiresAB
#check Reliability.System.replyKeepsRequiredServices
```

`verification` で `lake build` を実行すると、前章から引き継いだ性質と合わせて検査できます。

:::

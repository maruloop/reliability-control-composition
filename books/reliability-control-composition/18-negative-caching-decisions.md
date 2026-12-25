---
title: "18-3 設計判断 — Negative Cacheを短く、理由別に観測する"
---

## 検証結果

Z3Pyでは、保存理由と時刻が正確で、作成後の無効化が観測済みという条件を置きます。

- negative entryは指定TTLを超えると有効ではない。
- 404をCBの処理失敗に数えると、正常な不存在で遮断が起こり得る。
- 無効化が届かない場合、TTL短縮だけが残存時間を制限する。

## 今回の設計判断

通常TTLが5秒より長い場合、Negative CacheのTTLを5秒とし、作成イベントでは対象Keyを明示的に無効化します。404は正常な不存在としてCBから除外し、negative hit、origin 404、origin 5xxを別メトリクスにします。認可エラーをnegative entryに保存せず、ユーザーごとのKey境界を守ります。

### 残る課題

| 条件 | 制約と後の話題 |
| --- | --- |
| 同じKeyのmissが同時に来る | Request Coalescingで一つのorigin取得にまとめる。 |
| 無効化イベントが遅れる | 受信時刻とバージョンを伝播する。 |
| negative hitが多く需要が見えない | hitとoriginの指標を分離する。 |

## 次章へ

TTLと無効化だけでは、同時に到着したmissの重複取得を防げません。最後に、Key単位で一つのin-flight取得を共有するRequest Coalescingを加えます。[19-1 同時取得をまとめる](./19-request-coalescing)

採用条件は、通常TTLが5秒より長い場合に404だけを5秒保存し、作成イベントでKeyを無効化し、503や認可エラーをNegative Cacheへ入れないことです。

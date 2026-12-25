---
title: "15-3 設計判断 — Cacheのhitを健全性と混同しない"
---

## 検証結果

Z3Pyでは、取得時刻・世代・無効化状態の観測が正確で、受付上限が共有される条件を置きます。

- 認可境界と世代が一致し、元の取得時刻からTTL以内の値だけをhitとする。
- Cache hitは下流の現在状態を観測しない。
- Cache Store障害時に全missを送ると下流上限を超え得る。共有上限を適用したmiss数はその上限以内になる。

## 今回の設計判断

Keyにユーザー、機能、認可スコープを含め、Cache Controllerが期限を検査します。hit率、miss率、下流到達数、Fallback数を分けて観測します。Cache Store障害時は無制限にmissを下流へ流さず、サービスCのRate Limiterと連携します。

### 残る課題

| 条件 | 制約と後の話題 |
| --- | --- |
| BFF ReplicaごとにCacheがある | 多段Cacheの鮮度を第16章で扱う。 |
| TTLを超えた値でも機能を継続したい | Stale-if-errorの条件を第17章で扱う。 |
| 存在しない結果を何度も取得する | Negative Cachingを第18章で扱う。 |

## 次章へ

単一CacheではReplica間でhit率と鮮度がそろいません。次章ではClient、BFF、サービスの複数層を合成し、TTLを受け渡すときの累積鮮度を検討します。[16-1 多段Cacheを合成する](./16-multi-layer-cache)

採用条件は、Keyにユーザー・機能・認可スコープを含め、origin時刻がTTL内であることです。hit、miss、origin失敗は別メトリクスとし、Cache hitをサービスCの健全性証明にしません。

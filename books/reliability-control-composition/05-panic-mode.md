---
title: "5-1 Panic Mode — 異常判定そのものを疑う"
---

## Panic Mode / Fail Open

Panic ModeはHealth Checkが候補を減らしすぎたとき、異常判定されたEndpointを候補へ戻して到達性を保つ制御です。Envoyの [panic threshold](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/panic_threshold) は、候補割合を条件に通常の除外を上書きします。Fail Openは健全性を証明しないため、同時実行上限とAdmission予算を別に守ります。
選べる設定はPanic Threshold、復帰Probe回数、候補へ戻す範囲、解除条件です。3台中2台が同じProbe認証ミスで除外された場合は候補を戻せますが、実要求も全Replicaで接続不能ならFail Openが待機と503を増やします。BFFのCBがOPENなら候補復帰しても物理送信は起きません。

### 具体例

3台中2台がHealth Check失敗になったとします。Panic Threshold 50%なら異常Replicaを候補へ戻せます。設定ミスなら可用性を回復しますが、サービスA全体の実障害ならFail Openが503と負荷を増やします。さらにBFFのCBがOPENならPanic Modeの送信は届きません。

実装では、候補割合を計算し、戻す前に限定Probeを行います。Probeが失敗し続ける実障害ではFail Openを長く維持せず、Admission拒否率と処理時間が上限を越えたら候補を再び縮小します。

## 既存制御との接点

BFFの集約APIはサービスAとサービスBを必須とし、サービスCは任意です。Panic Modeが候補を戻しても、BFFのCBがOPENなら物理的な下流送信は発生しません。通常のAdmission拒否は503と理由を返し、CBの障害観測とは分けます。

### 残る問い

候補復帰のEligibility、実障害との区別、CBとの相互作用を[5-2 合成・分析・検証](./05-panic-mode-analysis)で分析します。判断は[5-3 設計判断](./05-panic-mode-decisions)にまとめます。

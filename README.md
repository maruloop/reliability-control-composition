# reliability-control-composition


てすとてすと。

## 形式検証

第2節のZ3Pyコードを第1章から順に実行し、制御器の前提・保証・安全制約を累積して検査します。Pythonと依存関係は `verification/pyproject.toml` と `verification/uv.lock` で管理します。

```sh
mise exec -- uv run --project verification python verification/run_chapters.py --chapter 20
mise exec -- uv run --project verification python verification/run_chapters.py
```

`--chapter 20` は第1章から第20章まで、引数なしは全25章を実行します。SATは問い合わせの条件を満たす割当て、UNSATはその条件を満たす割当てがないことを示し、モデル外の安全性は保証しません。

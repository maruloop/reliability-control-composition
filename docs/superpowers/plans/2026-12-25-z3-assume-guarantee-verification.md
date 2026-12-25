# Z3 Assume-Guarantee Verification Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Lean formal verification workflow with executable Z3Py checks that show whether each new reliability control breaks assumptions established by earlier controls across all 25 chapters.

**Architecture:** Keep each chapter's executable Z3Py verification stage in its `*-analysis.md` page. The runner passes a shared immutable `Composition` through the chapter code blocks in order. Each block adds the new controller behavior, shares Z3 symbols at connected interfaces, checks every registered prior contract, then carries the adopted mitigation into the next chapter. `--chapter NN` executes the prerequisite pages through NN; no chapter is modeled in isolation.

**Tech Stack:** Python `>=3.11` (mise-managed CPython 3.13.11 in this workspace), Z3Py (`z3-solver`), mise-managed `uv`, Zenn Markdown, Git worktrees.

**Spec:** [docs/superpowers/specs/2026-12-25-z3-assume-guarantee-verification-design.md](../specs/2026-12-25-z3-assume-guarantee-verification-design.md)

## Global Constraints

- Use `Service A`, `Service B`, and `Service C` in diagrams; every diagram label is English.
- Keep each chapter's three-section structure and the required `:::message` at the start of section 2.
- State controller, controlled process, control action, feedback, process model, and control algorithm before encoding the interaction.
- Treat numerical capacities, rates, sample counts, durations, thresholds, and budgets as symbolic variables except in clearly labeled illustrative examples.
- Model each controller's Assumption, Guarantee, and Safety Constraint. Recheck all prior assumptions after composing the new controller.
- Check assumption satisfiability; report `sat` counterexamples separately from actual Hazard queries; describe `unsat` only within the encoded assumptions and transition model.
- Check safety invariants through initial-state and inductive-step queries. State the depth for bounded event traces; do not claim unbounded liveness without explicit progress/fairness assumptions.
- Keep the Python blocks in each chapter page executable and use the same blocks for single-chapter and all-chapter runs.
- Use `uv` and a committed lockfile for reproducible Python dependencies.
- Commit titles begin with `NO-ISSUE` and every AI-authored commit has the `Co-authored-by: Codex <noreply@lycorp.co.jp>` trailer.
- Push the `z3-assume-guarantee` branch to `origin` in chapter-sized fast-forward updates only after all chapter examples pass the complete run.

---

### Task 1: Add the Z3Py environment, composition helpers, and chapter runner

**Files:**
- Create: `verification/pyproject.toml`
- Create: `verification/uv.lock`
- Create: `verification/z3_model/__init__.py`
- Create: `verification/z3_model/contracts.py`
- Create: `verification/z3_model/components.py`
- Create: `verification/z3_model/system.py`
- Create: `verification/run_chapters.py`
- Modify: `verification/.gitignore`

**Interfaces:**
- `contracts.py` exposes helpers that build and check `Assumption -> Guarantee` and safety queries, test assumption satisfiability, compare expected Z3 statuses, and print a model for a SAT counterexample.
- `components.py` exposes reusable symbolic relations for the established controller families: Circuit Breaker, Rate Limiter, Load Balancer, traffic controls, response/cache controls, and replica lifecycle.
- `system.py` exposes an immutable `Composition`. `extend(stage, constraints, state_updates)` adds a transition from the prior symbolic state to the new state; contract predicates read the current named state fields. It also rechecks every registered assumption, guarantee, and safety constraint.
- `run_chapters.py` accepts optional `--chapter NN`; without it, it requires and runs exactly one Python code fence from every chapter 01 through 25 in order. It injects `session` into each block's namespace and carries the returned composition to the next block. A single chapter run executes the prerequisite blocks 01 through NN to build that cumulative transition context.

- [x] Define a Python project in `verification/pyproject.toml` with `z3-solver` as a dependency and Python `>=3.11`; create `uv.lock` using `uv lock --project verification`.
- [x] Implement reusable contract-query helpers with explicit expected-status checks. A SAT query must expose the model assignment; an UNSAT query must state the assumptions it was checked under.
- [x] Implement the Markdown runner so it loads the 25 named analysis files, extracts only fenced `python` blocks, fails on a missing or duplicate canonical block, sets the repository root on `sys.path`, and runs each block with a chapter-specific namespace.
- [x] Run `uv sync --project verification` and `uv run --project verification python verification/run_chapters.py --help`; confirm the locked dependency installs and CLI usage is printed. Smoke-test assumption, guarantee, safety, base, and inductive-step queries.

### Task 2: Convert chapters 01–12 into executable composition checks

**Files:**
- Modify: `books/reliability-control-composition/01-circuit-breaker-analysis.md`
- Modify: `books/reliability-control-composition/02-rate-limiting-analysis.md`
- Modify: `books/reliability-control-composition/03-load-balancing-analysis.md`
- Modify: `books/reliability-control-composition/04-health-checking-analysis.md`
- Modify: `books/reliability-control-composition/05-panic-mode-analysis.md`
- Modify: `books/reliability-control-composition/06-retry-analysis.md`
- Modify: `books/reliability-control-composition/07-adaptive-throttling-analysis.md`
- Modify: `books/reliability-control-composition/08-timeout-cancellation-analysis.md`
- Modify: `books/reliability-control-composition/09-deadline-propagation-analysis.md`
- Modify: `books/reliability-control-composition/10-concurrency-limiting-analysis.md`
- Modify: `books/reliability-control-composition/11-hedged-requests-analysis.md`
- Modify: `books/reliability-control-composition/12-load-shedding-analysis.md`

**Interfaces:**
- Each page has one canonical Python code fence that imports the shared symbolic relations and performs that chapter's before/after composition queries.
- The runner command for a page is `uv run --project verification python verification/run_chapters.py --chapter NN`.

- [ ] Rewrite chapter 01 to model CB feedback, shared BFF capacity, delayed completion, OPEN gating, and recovery probes. Query for the capacity-exhaustion counterexample separately from the protected-send guarantee.
- [ ] Rewrite chapter 02 to distinguish normal Rate Limiter refusal from execution failure. Query whether status-only feedback breaks the CB assumption, then verify the reason-aware feedback conditions and actual failures separately.
- [ ] Rewrite chapter 03 to compose chapter 02's refusal classification with replica eligibility, per-replica budget, and shared quota. Check local refusal, stale candidates, global CB blocking, and quota exhaustion as separate cases.
- [ ] Rewrite chapters 04–05 to check stale health observations, expiry/removal ordering, Panic Mode candidate inclusion, and the CB's independent veto.
- [ ] Rewrite chapters 06–07 to check multiplicative retry layers, idempotency assumptions, epoch freshness, adaptive limits, and a shared attempt budget.
- [ ] Rewrite chapters 08–09 to model timeout versus confirmed cancellation, outstanding execution, deadline propagation, and the remaining budget available to a new send or recovery probe.
- [ ] Rewrite chapters 10–12 to compose concurrency permits, confirmed release, hedge/retry attempt budgets, and priority reservations against shared capacity.
- [ ] For each completed page, run the single-chapter command and update the result table with the observed solver status, model assumptions, and any SAT assignment.

### Task 3: Convert chapters 13–19 into executable response and cache checks

**Files:**
- Modify: `books/reliability-control-composition/13-partial-response-analysis.md`
- Modify: `books/reliability-control-composition/14-fallback-analysis.md`
- Modify: `books/reliability-control-composition/15-cache-analysis.md`
- Modify: `books/reliability-control-composition/16-multi-layer-cache-analysis.md`
- Modify: `books/reliability-control-composition/17-stale-cache-analysis.md`
- Modify: `books/reliability-control-composition/18-negative-caching-analysis.md`
- Modify: `books/reliability-control-composition/19-request-coalescing-analysis.md`

**Interfaces:**
- Each page uses shared response/cache relations from `verification/z3_model/components.py` and calls the same `contracts.py` query helpers.

- [ ] Rewrite chapter 13 to prove that required fields cannot be absent from a successful partial response while optional fields may be absent; check inherited Deadline and CB contracts in the composed response.
- [ ] Rewrite chapter 14 to distinguish failure-triggered fallback from healthy responses and check freshness using the origin's stored time and a symbolic maximum age.
- [ ] Rewrite chapters 15–18 to model positive-cache expiration, multi-layer age accumulation, stale-if-error conditions, and shorter negative-cache TTLs without resetting source age.
- [ ] Rewrite chapter 19 to model coalescing key/scope, waiter cancellation, and whether a shared leader request remains required by other users.
- [ ] For each completed page, run its single-chapter command and update the solver-result table from the fresh command output.

### Task 4: Convert chapters 20–25 into executable scaling and lifecycle checks

**Files:**
- Modify: `books/reliability-control-composition/20-autoscaling-analysis.md`
- Modify: `books/reliability-control-composition/21-readiness-analysis.md`
- Modify: `books/reliability-control-composition/22-slow-start-analysis.md`
- Modify: `books/reliability-control-composition/23-liveness-analysis.md`
- Modify: `books/reliability-control-composition/24-connection-draining-analysis.md`
- Modify: `books/reliability-control-composition/25-rolling-update-analysis.md`

**Interfaces:**
- Each page composes its lifecycle controller with the prior traffic, response, and cache contracts through `verification/z3_model/components.py`.

- [ ] Rewrite chapter 20 to distinguish latent demand from post-CB admitted load, verify the Autoscaler's demand assumption before and after CB composition, and separately check replica capacity and shared database quota.
- [ ] Rewrite chapters 21–22 to check readiness conditions, startup dependency feedback, scale-in protection, and gradual new-replica traffic against shared capacity.
- [ ] Rewrite chapter 23 with an explicit liveness/fairness or bounded-progress assumption and keep its claim separate from safety invariants.
- [ ] Rewrite chapters 24–25 to check draining deadlines, confirmed in-flight completion, retry overlap, generation-specific refusal semantics, and old/new replica compatibility.
- [ ] For each completed page, run its single-chapter command and update the solver-result table using the fresh output.

### Task 5: Update the book-wide Z3 guidance and remove the Lean workflow

**Files:**
- Modify: `AGENTS.md`
- Modify: `README.md`
- Modify: `docs/chapter-outline.md`
- Modify: `docs/analysis-guide.md`
- Modify: `docs/book-plan.md`
- Modify: `docs/chapter-scenarios.md`
- Modify: `books/reliability-control-composition/introduction.md`
- Modify: `books/reliability-control-composition/*-decisions.md` where they describe Lean results
- Delete after replacement: `verification/lakefile.toml`
- Delete after replacement: `verification/lean-toolchain`
- Delete after replacement: `verification/lake-manifest.json`
- Delete after replacement: `verification/Reliability.lean`
- Delete after replacement: `verification/Reliability/*.lean`

- [ ] Replace Lean/Lake instructions in the authoring rules, chapter outline, analysis guide, chapter plan, scenario notes, introduction, README, and affected decision pages with the Z3Py contract workflow and precise SAT/UNSAT interpretation.
- [ ] Preserve external Lean articles only as historical references; remove claims that Lean is the active verification method.
- [ ] Confirm every prior Lean property and module reference maps to a Z3 query before deleting any Lean file; then remove the obsolete Lean source and Lake configuration from `verification/`.
- [ ] Search the repository for `lake build`, Lean code fences, and active Lean verification wording. Review each remaining match and keep only clearly labeled historical citations.

### Task 6: Run the complete verification, review the changes, and push chapter by chapter

**Files:**
- Review: all files changed in Tasks 1–5
- Commit: one common verification/documentation change, then one commit per chapter

- [ ] Run all 25 chapter examples with `uv run --project verification python verification/run_chapters.py`; require 25 chapters to execute and every expected SAT/UNSAT result to match.
- [ ] Run `git diff --check`, confirm no unconverted Lean code blocks or active Lean instructions remain, and review that diagrams and chapter links still follow `AGENTS.md`.
- [ ] Confirm the worktree contains only this approved migration and the current branch is `z3-assume-guarantee` based on `origin/main`.
- [ ] Commit shared tooling and guidance with a `NO-ISSUE` title and the Codex co-author trailer. Commit each chapter's analysis and any chapter-specific decision wording in its own `NO-ISSUE` commit with the same trailer.
- [ ] After the full run and diff review pass, push the feature branch to `origin` in fast-forward steps through the chapter commits, one chapter at a time. Never push to `main` or force-update a ref.

---

## Handoff

Implementation is inline in this workspace as selected by the user. The migration remains on `z3-assume-guarantee`; do not publish a Zenn release or merge the branch as part of this plan.

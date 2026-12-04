import Reliability.LoadBalancing

namespace Reliability.Composition

structure DispatchInput where
  rule : CircuitBreaker.TripRule
  workers : Nat
  sharedQuota : Nat
  outcomes : RateLimit.Outcomes
  breaker : CircuitBreaker.State

structure Plan where
  replicas : List LoadBalancing.Replica
  primary : Nat
  limit : Nat
  extraBudget : Nat
  retries : Nat := 0
  hedges : Nat := 0

def Plan.extra (plan : Plan) : Nat :=
  min plan.extraBudget (plan.retries + plan.hedges)

def Plan.demand (plan : Plan) : Nat :=
  min plan.limit (plan.primary + plan.extra)

def Plan.restrict (plan : Plan) (limit : Nat) : Plan :=
  { plan with limit := min plan.limit limit }

def Plan.filter (plan : Plan) (eligible : LoadBalancing.Replica → Bool) : Plan :=
  { plan with replicas := plan.replicas.filter eligible }

theorem Plan.demandWithinLimit (plan : Plan) : plan.demand ≤ plan.limit :=
  Nat.min_le_left _ _

theorem Plan.demandWithinAttemptBudget (plan : Plan) :
    plan.demand ≤ plan.primary + plan.extraBudget :=
  Nat.le_trans (Nat.min_le_right _ _) (Nat.add_le_add_left (Nat.min_le_left _ _) _)

theorem Plan.restrictWithin (plan : Plan) (limit : Nat) :
    (plan.restrict limit).demand ≤ limit :=
  Nat.le_trans (plan.restrict limit).demandWithinLimit (Nat.min_le_right _ _)

theorem Plan.restrictDoesNotIncreaseLimit (plan : Plan) (limit : Nat) :
    (plan.restrict limit).limit ≤ plan.limit := Nat.min_le_left _ _

def dispatch (input : DispatchInput) (plan : Plan) : CircuitBreaker.State :=
  if plan.demand = 0 then input.breaker
  else LoadBalancing.dispatch input.rule input.workers plan.demand plan.replicas
    input.sharedQuota input.outcomes input.breaker

def sent (input : DispatchInput) (plan : Plan) : Nat :=
  (dispatch input plan).waiting - input.breaker.waiting

theorem sendRequiresBudget (input : DispatchInput) (plan : Plan)
    (noDemand : plan.demand = 0) : dispatch input plan = input.breaker := by
  simp [dispatch, noDemand]

theorem preservesSharedQuota (input : DispatchInput) (plan : Plan)
    (empty : input.sharedQuota = 0) : dispatch input plan = input.breaker := by
  unfold dispatch
  split
  · rfl
  · rw [empty]
    exact LoadBalancing.sharedQuotaStopsDispatch input.rule input.workers plan.demand plan.replicas
      input.outcomes input.breaker

theorem preservesOpenBreaker (input : DispatchInput) (plan : Plan)
    (modeOpen : input.breaker.gate.mode = .open)
    (appliedOpen : input.breaker.gate.dispatchMode = .open) :
    (dispatch input plan).waiting = input.breaker.waiting := by
  unfold dispatch
  split
  · rfl
  · exact LoadBalancing.preservesOpenDispatch input.rule input.workers plan.demand plan.replicas
      input.sharedQuota input.outcomes input.breaker modeOpen appliedOpen

theorem stillSendsAfterNormalRefusals (input : DispatchInput) (plan : Plan)
    (replica : LoadBalancing.Replica) (picked : LoadBalancing.pick plan.replicas input.sharedQuota = some replica)
    (healthy : input.outcomes.executionFailures = 0)
    (closed : input.breaker.gate.dispatchMode = .closed) (requested : 0 < plan.demand)
    (queued : 0 < input.breaker.queued) (available : CircuitBreaker.occupied input.breaker < input.workers) :
    input.breaker.waiting < (dispatch input plan).waiting := by
  have noFailure : input.outcomes = ⟨input.outcomes.successes, 0, input.outcomes.normalRefusals⟩ := by
    cases outcomes : input.outcomes
    simpa [outcomes] using healthy
  simp only [dispatch, Nat.ne_of_gt requested, ite_false]
  rw [noFailure]
  exact LoadBalancing.normalRefusalsStillPermitDispatch input.rule input.workers plan.demand
    plan.replicas input.sharedQuota replica input.breaker input.outcomes.successes
    input.outcomes.normalRefusals picked closed requested queued available

theorem sentBounds (input : DispatchInput) (plan : Plan) :
    sent input plan ≤ plan.demand ∧ sent input plan ≤ input.sharedQuota := by
  unfold sent dispatch
  split
  · simp
  · unfold LoadBalancing.dispatch LoadBalancing.dispatchWithFeedback
    split
    · simp
    · unfold RateLimit.dispatchWithFeedback CircuitBreaker.dispatch
      have unchanged : (CircuitBreaker.evaluate input.rule CircuitBreaker.adopted
          input.outcomes.withReasons.samples input.breaker).waiting = input.breaker.waiting := rfl
      dsimp only
      split
      · simp only [unchanged, Nat.add_sub_cancel_left]
        exact ⟨Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _),
          Nat.le_trans (Nat.min_le_left _ _) (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _))⟩
      · simp [unchanged]

theorem sentWithin (input : DispatchInput) (plan : Plan) : sent input plan ≤ plan.demand :=
  (sentBounds input plan).1

theorem sentWithinQuota (input : DispatchInput) (plan : Plan) : sent input plan ≤ input.sharedQuota :=
  (sentBounds input plan).2

theorem sentWithinChosenReplica (input : DispatchInput) (plan : Plan) (replica : LoadBalancing.Replica)
    (picked : LoadBalancing.pick plan.replicas input.sharedQuota = some replica) :
    sent input plan ≤ replica.remaining := by
  unfold sent dispatch
  split
  · simp
  · unfold LoadBalancing.dispatch LoadBalancing.dispatchWithFeedback
    rw [picked]
    unfold RateLimit.dispatchWithFeedback CircuitBreaker.dispatch
    have unchanged : (CircuitBreaker.evaluate input.rule CircuitBreaker.adopted
        input.outcomes.withReasons.samples input.breaker).waiting = input.breaker.waiting := rfl
    dsimp only
    split
    · simp only [unchanged, Nat.add_sub_cancel_left]
      exact Nat.le_trans (Nat.min_le_left _ _)
        (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _))
    · simp [unchanged]

def remaining (capacity used : Nat) : Nat := capacity - used

theorem preservesCapacity (input : DispatchInput) (plan : Plan) (capacity used : Nat)
    (fits : used ≤ capacity) :
    used + sent input (plan.restrict (remaining capacity used)) ≤ capacity := by
  have issued := sentWithin input (plan.restrict (remaining capacity used))
  have limited := plan.restrictWithin (remaining capacity used)
  unfold remaining at *
  omega

end Reliability.Composition

import Reliability.CircuitBreaker

namespace Reliability.RateLimit

open CircuitBreaker (TripRule Samples Gate)

structure Outcomes where
  successes : Nat
  executionFailures : Nat
  normalRefusals : Nat

def Outcomes.admitted (outcomes : Outcomes) : Nat :=
  outcomes.successes + outcomes.executionFailures

def admit (budget demand executionFailures : Nat) : Outcomes :=
  let admitted := min demand budget
  let failures := min executionFailures admitted
  ⟨admitted - failures, failures, demand - admitted⟩

def respectsBudget (budget demand : Nat) (outcomes : Outcomes) : Prop :=
  outcomes.admitted = min demand budget ∧ outcomes.normalRefusals = demand - outcomes.admitted

theorem admissionRespectsBudget (budget demand executionFailures : Nat) :
    respectsBudget budget demand (admit budget demand executionFailures) := by
  simp [respectsBudget, admit, Outcomes.admitted, Nat.sub_add_cancel (Nat.min_le_right _ _)]

structure Feedback where
  successes : Nat
  serverErrors : Nat
  verifiedRefusals : Nat

def Feedback.samples (feedback : Feedback) : Samples :=
  ⟨feedback.successes, feedback.serverErrors - feedback.verifiedRefusals⟩

def Feedback.matches (feedback : Feedback) (outcomes : Outcomes) : Prop :=
  feedback.successes = outcomes.successes ∧
    feedback.serverErrors = outcomes.executionFailures + outcomes.normalRefusals ∧
    feedback.verifiedRefusals = outcomes.normalRefusals

def Outcomes.statusOnly (outcomes : Outcomes) : Feedback :=
  ⟨outcomes.successes, outcomes.executionFailures + outcomes.normalRefusals, 0⟩

def Outcomes.withReasons (outcomes : Outcomes) : Feedback :=
  ⟨outcomes.successes, outcomes.executionFailures + outcomes.normalRefusals, outcomes.normalRefusals⟩

theorem verifiedReasonsMatch (outcomes : Outcomes) :
    outcomes.withReasons.matches outcomes := by
  simp [Outcomes.withReasons, Feedback.matches]

theorem truthfulReasonsPreserveFailures (outcomes : Outcomes) (feedback : Feedback)
    (trusted : feedback.matches outcomes) :
    feedback.samples = ⟨outcomes.successes, outcomes.executionFailures⟩ := by
  simp [Feedback.samples, trusted.1, trusted.2.1, trusted.2.2]

theorem sameStatuses (successes errors : Nat) :
    (Outcomes.mk successes 0 errors).statusOnly =
      (Outcomes.mk successes errors 0).statusOnly := by
  simp [Outcomes.statusOnly]

inductive Action where
  | allow
  | block

theorem noStatusOnlyDecision (successes errors : Nat) (decideAction : Feedback → Action) :
    ¬ (decideAction (Outcomes.mk successes 0 errors).statusOnly = .allow ∧
       decideAction (Outcomes.mk successes errors 0).statusOnly = .block) := by
  rw [sameStatuses]
  intro ⟨allows, blocks⟩
  cases allows.symm.trans blocks

def dispatchWithFeedback (rule : TripRule) (workers demand : Nat) (feedback : Feedback)
    (state : CircuitBreaker.State) : CircuitBreaker.State :=
  CircuitBreaker.dispatch workers
    (CircuitBreaker.evaluate rule CircuitBreaker.adopted feedback.samples state) demand

def composedDispatch (rule : TripRule) (workers demand : Nat) (outcomes : Outcomes)
    (state : CircuitBreaker.State) : CircuitBreaker.State :=
  dispatchWithFeedback rule workers demand outcomes.withReasons state

theorem identifiedRefusalsStillPermitDispatch (rule : TripRule) (workers demand : Nat)
    (state : CircuitBreaker.State) (successes refusals : Nat)
    (closed : state.gate.dispatchMode = .closed) (requested : 0 < demand)
    (queued : 0 < state.queued) (freeWorker : CircuitBreaker.occupied state < workers) :
    state.waiting < (composedDispatch rule workers demand ⟨successes, 0, refusals⟩ state).waiting := by
  have free : 0 < workers - CircuitBreaker.occupied state := by omega
  have samples := truthfulReasonsPreserveFailures ⟨successes, 0, refusals⟩ _
    (verifiedReasonsMatch ⟨successes, 0, refusals⟩)
  simp [composedDispatch, dispatchWithFeedback, CircuitBreaker.evaluate, CircuitBreaker.evaluateGate,
    samples, CircuitBreaker.noTripWithoutFailures, CircuitBreaker.dispatch, closed,
    Nat.lt_min, requested, queued, free]

theorem composedOpenDispatchKeepsOccupancy (rule : TripRule) (workers demand : Nat)
    (state : CircuitBreaker.State) (outcomes : Outcomes)
    (openMode : state.gate.mode = .open) (applied : state.gate.dispatchMode = .open) :
    (composedDispatch rule workers demand outcomes state).waiting = state.waiting := by
  simpa [composedDispatch, dispatchWithFeedback, CircuitBreaker.evaluate, CircuitBreaker.evaluateGate,
    openMode] using CircuitBreaker.openDispatchKeepsOccupancy workers demand state applied

structure Cycle where
  gate : Gate := {}
  remaining : Nat := 0

def afterAdmission (budget : Nat) (outcomes : Outcomes) : Cycle :=
  { remaining := budget - outcomes.admitted }

def refill (budget : Nat) (cycle : Cycle) : Cycle :=
  { cycle with remaining := budget }

def observe (rule : TripRule) (feedback : Feedback) (cycle : Cycle) : Cycle :=
  { cycle with gate := CircuitBreaker.evaluateGate rule CircuitBreaker.adopted feedback.samples cycle.gate }

def overbroadBlock (cycle : Cycle) (demand : Nat) : Prop :=
  cycle.gate.dispatchMode = .open ∧ 0 < cycle.remaining ∧ 0 < demand

theorem closedBreakerFollowsRule (rule : TripRule) (feedback : Feedback) (cycle : Cycle)
    (closed : cycle.gate.mode = .closed) (applied : cycle.gate.dispatchMode = .closed) :
    (observe rule feedback cycle).gate.dispatchMode = .open ↔ rule.met feedback.samples := by
  by_cases trips : rule.met feedback.samples
  <;> simp [observe, CircuitBreaker.evaluateGate, CircuitBreaker.adopted, CircuitBreaker.setMode,
    closed, applied, trips]

theorem refusalWindowTrips (rule : TripRule) (budget offered : Nat)
    (overload : budget < offered) (enoughSamples : rule.minimumSamples ≤ offered)
    (thresholdReached : offered * rule.numerator ≤ (offered - budget) * rule.denominator) :
    rule.met (admit budget offered 0).statusOnly.samples := by
  have total : budget + (offered - budget) = offered := by omega
  simp [TripRule.met, admit, Outcomes.statusOnly, Feedback.samples,
    Nat.min_eq_right (Nat.le_of_lt overload), total, enoughSamples, thresholdReached]

theorem independentControlsReachHazard (rule : TripRule) (budget offered nextDemand : Nat)
    (positiveBudget : 0 < budget) (overload : budget < offered) (requested : 0 < nextDemand)
    (enoughSamples : rule.minimumSamples ≤ offered)
    (thresholdReached : offered * rule.numerator ≤ (offered - budget) * rule.denominator) :
    let outcomes := admit budget offered 0
    let replenished := refill budget (afterAdmission budget outcomes)
    let evaluated := observe rule outcomes.statusOnly replenished
    respectsBudget budget offered outcomes ∧
      (evaluated.gate.dispatchMode = .open ↔ rule.met outcomes.statusOnly.samples) ∧
      overbroadBlock evaluated nextDemand := by
  let outcomes := admit budget offered 0
  let replenished := refill budget (afterAdmission budget outcomes)
  have conforms := closedBreakerFollowsRule rule outcomes.statusOnly replenished rfl rfl
  have trips := refusalWindowTrips rule budget offered overload enoughSamples thresholdReached
  exact ⟨admissionRespectsBudget budget offered 0, conforms, conforms.mpr trips, positiveBudget, requested⟩

theorem refusalReasonPreventsHazard (rule : TripRule) (cycle : Cycle) (nextDemand : Nat)
    (outcomes : Outcomes) (feedback : Feedback)
    (trusted : feedback.matches outcomes) (healthyWindow : outcomes.executionFailures = 0)
    (closed : cycle.gate.dispatchMode = .closed) :
    ¬ overbroadBlock (observe rule feedback cycle) nextDemand := by
  simp [overbroadBlock, observe, CircuitBreaker.evaluateGate,
    truthfulReasonsPreserveFailures outcomes feedback trusted, healthyWindow,
    CircuitBreaker.noTripWithoutFailures, closed]

theorem verifiedReasonsPreventSameHazard (rule : TripRule) (budget offered nextDemand : Nat) :
    let outcomes := admit budget offered 0
    let replenished := refill budget (afterAdmission budget outcomes)
    ¬ overbroadBlock (observe rule outcomes.withReasons replenished) nextDemand := by
  apply refusalReasonPreventsHazard rule _ nextDemand (admit budget offered 0) _
    (verifiedReasonsMatch _)
  · simp [admit]
  · rfl

theorem actualFailuresStillTrip (rule : TripRule) (cycle : Cycle)
    (outcomes : Outcomes) (feedback : Feedback)
    (trusted : feedback.matches outcomes) (closed : cycle.gate.mode = .closed)
    (applied : cycle.gate.dispatchMode = .closed)
    (trips : rule.met ⟨outcomes.successes, outcomes.executionFailures⟩) :
    (observe rule feedback cycle).gate.dispatchMode = .open :=
  (closedBreakerFollowsRule rule feedback cycle closed applied).mpr
    ((truthfulReasonsPreserveFailures outcomes feedback trusted).symm ▸ trips)

theorem ls2_1 (rule : TripRule) (budget offered nextDemand : Nat)
    (positiveBudget : 0 < budget) (overload : budget < offered) (requested : 0 < nextDemand)
    (enoughSamples : rule.minimumSamples ≤ offered)
    (thresholdReached : offered * rule.numerator ≤ (offered - budget) * rule.denominator) :
    let outcomes := admit budget offered 0
    overbroadBlock (observe rule outcomes.statusOnly (refill budget (afterAdmission budget outcomes)))
      nextDemand :=
  (independentControlsReachHazard rule budget offered nextDemand positiveBudget overload requested
    enoughSamples thresholdReached).2.2

theorem ls2_2 (rule : TripRule) (budget offered nextDemand : Nat)
    (positiveBudget : 0 < budget) (overload : budget < offered) (requested : 0 < nextDemand)
    (enoughSamples : rule.minimumSamples ≤ offered)
    (thresholdReached : offered * rule.numerator ≤ (offered - budget) * rule.denominator) :
    let outcomes := admit budget offered 0
    overbroadBlock (refill budget (observe rule outcomes.statusOnly (afterAdmission budget outcomes)))
      nextDemand :=
  ls2_1 rule budget offered nextDemand positiveBudget overload requested enoughSamples thresholdReached

theorem ls2_3 (rule : TripRule) (budget offered nextDemand : Nat)
    (positiveBudget : 0 < budget) (overload : budget < offered) (requested : 0 < nextDemand)
    (enoughSamples : rule.minimumSamples ≤ offered)
    (thresholdReached : offered * rule.numerator ≤ (offered - budget) * rule.denominator)
    (fits : nextDemand ≤ budget) :
    let outcomes := admit budget offered 0
    let next := observe rule outcomes.statusOnly (refill budget (afterAdmission budget outcomes))
    overbroadBlock next nextDemand ∧ nextDemand ≤ next.remaining :=
  ⟨ls2_1 rule budget offered nextDemand positiveBudget overload requested enoughSamples thresholdReached,
    fits⟩

structure Admission where
  capacity : Nat
  processing : Nat
  budget : Nat := 0
  observedBudget : Nat := 0
  refusalPrepared : Bool := false
  refusalApplied : Bool := false
  rejected : Nat := 0

inductive AdmissionEvent where
  | capChanges (capacity : Nat)
  | completed
  | budgetRefills (budget : Nat)
  | observeBudget
  | decideRefusal
  | applyRefusal
  | arrives

def admissionStep (state : Admission) : AdmissionEvent → Admission
  | .capChanges capacity => { state with capacity }
  | .completed => { state with processing := state.processing - 1 }
  | .budgetRefills budget => { state with budget }
  | .observeBudget => { state with observedBudget := state.budget }
  | .decideRefusal => { state with refusalPrepared := state.observedBudget == 0 }
  | .applyRefusal => { state with refusalApplied := state.refusalPrepared }
  | .arrives =>
    if state.refusalApplied then
      { state with rejected := state.rejected + 1 }
    else
      { state with processing := state.processing + 1, budget := state.budget - 1 }

def admissionRun (state : Admission) (events : List AdmissionEvent) : Admission :=
  events.foldl admissionStep state

def overcommitted (state : Admission) : Prop :=
  state.capacity < state.processing

def unauthorizedRefusal (before after : Admission) : Prop :=
  0 < before.budget ∧ before.processing < before.capacity ∧ before.rejected < after.rejected

def capacityDrops (processing budget : Nat) : Admission :=
  admissionRun { capacity := processing + budget, processing, budget }
    [.observeBudget, .capChanges processing, .decideRefusal, .applyRefusal, .arrives]

theorem ls2_4 (processing budget : Nat) (positiveBudget : 0 < budget) :
    (capacityDrops processing budget).processing ≤ processing + budget ∧
      overcommitted (capacityDrops processing budget) := by
  have budgetNotZero : budget ≠ 0 := by omega
  have allows : processing + 1 ≤ processing + budget := by omega
  simp [capacityDrops, admissionRun, admissionStep, overcommitted, budgetNotZero, allows]

def exhausted (capacity : Nat) : Admission :=
  { capacity, processing := capacity }

theorem ls2_5_overadmission (capacity cachedBudget : Nat) (stale : 0 < cachedBudget) :
    overcommitted (admissionRun { exhausted capacity with observedBudget := cachedBudget }
      [.decideRefusal, .applyRefusal, .arrives]) := by
  have cachedNotZero : cachedBudget ≠ 0 := by omega
  simp [overcommitted, admissionRun, admissionStep, exhausted, cachedNotZero]

def beforeUnnecessaryRefusal (capacity budget : Nat) : Admission :=
  admissionRun (exhausted capacity)
    [.observeBudget, .completed, .budgetRefills budget, .decideRefusal, .applyRefusal]

theorem ls2_5_unnecessaryRefusal (capacity budget : Nat)
    (positiveCapacity : 0 < capacity) (positiveBudget : 0 < budget) :
    let before := beforeUnnecessaryRefusal capacity budget
    unauthorizedRefusal before (admissionStep before .arrives) := by
  have available : capacity - 1 < capacity := by omega
  simp [beforeUnnecessaryRefusal, admissionRun, admissionStep, exhausted,
    unauthorizedRefusal, positiveBudget, available]

theorem ls2_6 (capacity : Nat) :
    overcommitted (admissionRun (exhausted capacity) [.arrives, .decideRefusal, .applyRefusal]) := by
  simp [overcommitted, admissionRun, admissionStep, exhausted]

theorem ls2_7 (capacity : Nat) :
    overcommitted (admissionRun (exhausted capacity) [.decideRefusal, .arrives, .applyRefusal]) := by
  simp [overcommitted, admissionRun, admissionStep, exhausted]

theorem appliedRefusalPreventsOvercommitment (capacity : Nat) :
    ¬ overcommitted (admissionRun (exhausted capacity) [.decideRefusal, .applyRefusal, .arrives]) := by
  simp [overcommitted, admissionRun, admissionStep, exhausted]

def admitAtomically (state : Admission) : Admission :=
  if state.budget > 0 then
    { state with processing := state.processing + 1, budget := state.budget - 1 }
  else
    { state with rejected := state.rejected + 1 }

theorem atomicAdmissionPreservesCapacity (state : Admission)
    (fits : state.processing + state.budget ≤ state.capacity) :
    (admitAtomically state).processing + (admitAtomically state).budget ≤ state.capacity := by
  unfold admitAtomically
  split
  · change state.processing + 1 + (state.budget - 1) ≤ state.capacity
    omega
  · exact fits

end Reliability.RateLimit

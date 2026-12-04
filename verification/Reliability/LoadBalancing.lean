import Reliability.RateLimit

namespace Reliability.LoadBalancing

open CircuitBreaker (TripRule)

structure Replica where
  id : Nat
  ready : Bool
  remaining : Nat
  deriving DecidableEq, Repr

def eligible (replica : Replica) : Bool :=
  replica.ready && decide (0 < replica.remaining)

def pick (replicas : List Replica) (sharedQuota : Nat) : Option Replica :=
  if sharedQuota = 0 then none else replicas.find? eligible

def dispatchWithFeedback (rule : TripRule) (workers demand : Nat) (replicas : List Replica)
    (sharedQuota : Nat) (feedback : RateLimit.Feedback) (state : CircuitBreaker.State) :
    CircuitBreaker.State :=
  match pick replicas sharedQuota with
  | none => state
  | some replica =>
    let allowed := min demand (min replica.remaining sharedQuota)
    RateLimit.dispatchWithFeedback rule workers allowed feedback state

def dispatch (rule : TripRule) (workers demand : Nat) (replicas : List Replica) (sharedQuota : Nat)
    (outcomes : RateLimit.Outcomes) (state : CircuitBreaker.State) : CircuitBreaker.State :=
  dispatchWithFeedback rule workers demand replicas sharedQuota outcomes.withReasons state

theorem sharedQuotaStopsDispatch (rule : TripRule) (workers demand : Nat)
    (replicas : List Replica) (outcomes : RateLimit.Outcomes) (state : CircuitBreaker.State) :
    dispatch rule workers demand replicas 0 outcomes state = state := by
  simp [dispatch, dispatchWithFeedback, pick]

theorem pickedReplicaIsEligible (replicas : List Replica) (sharedQuota : Nat) (replica : Replica)
    (picked : pick replicas sharedQuota = some replica) : eligible replica = true := by
  unfold pick at picked
  split at picked
  · contradiction
  · exact List.find?_some picked

theorem preservesOpenDispatch (rule : TripRule) (workers demand : Nat) (replicas : List Replica)
    (sharedQuota : Nat) (outcomes : RateLimit.Outcomes) (state : CircuitBreaker.State)
    (openMode : state.gate.mode = .open) (applied : state.gate.dispatchMode = .open) :
    (dispatch rule workers demand replicas sharedQuota outcomes state).waiting = state.waiting := by
  unfold dispatch dispatchWithFeedback
  split
  · rfl
  · exact RateLimit.composedOpenDispatchKeepsOccupancy rule workers _ state outcomes openMode applied

theorem normalRefusalsStillPermitDispatch (rule : TripRule) (workers demand : Nat)
    (replicas : List Replica) (sharedQuota : Nat) (replica : Replica)
    (state : CircuitBreaker.State) (successes refusals : Nat)
    (picked : pick replicas sharedQuota = some replica) (closed : state.gate.dispatchMode = .closed)
    (requested : 0 < demand) (queued : 0 < state.queued) (freeWorker : CircuitBreaker.occupied state < workers) :
    state.waiting < (dispatch rule workers demand replicas sharedQuota ⟨successes, 0, refusals⟩ state).waiting := by
  have eligible := pickedReplicaIsEligible replicas sharedQuota replica picked
  have room : 0 < replica.remaining := by
    simpa [LoadBalancing.eligible] using (Bool.and_eq_true_iff.mp eligible).2
  have quotaPositive : 0 < sharedQuota := by
    by_cases empty : sharedQuota = 0
    · simp [pick, empty] at picked
    · omega
  have allowed : 0 < min demand (min replica.remaining sharedQuota) :=
    Nat.lt_min.mpr ⟨requested, Nat.lt_min.mpr ⟨room, quotaPositive⟩⟩
  simp only [dispatch, dispatchWithFeedback, picked]
  exact RateLimit.identifiedRefusalsStillPermitDispatch rule workers _ state successes refusals
    closed allowed queued freeWorker

theorem findsSpareReplica (full spare : Replica) (sharedQuota : Nat)
    (fullBudget : full.remaining = 0) (eligibleSpare : eligible spare = true)
    (positiveQuota : 0 < sharedQuota) :
    pick [full, spare] sharedQuota = some spare := by
  have ineligible : eligible full = false := by simp [eligible, fullBudget]
  simp [pick, Nat.ne_of_gt positiveQuota, ineligible, eligibleSpare]

theorem ls3_1 (rule : TripRule) (workers demand sharedQuota successes refusals : Nat)
    (full spare : Replica) (state : CircuitBreaker.State)
    (fullBudget : full.remaining = 0) (eligibleSpare : eligible spare = true)
    (positiveQuota : 0 < sharedQuota) (tripped : rule.met ⟨successes, refusals⟩)
    (closed : state.gate.mode = .closed) (applied : state.gate.dispatchMode = .closed)
    (requested : 0 < demand) (queued : 0 < state.queued)
    (freeWorker : CircuitBreaker.occupied state < workers) :
    let outcomes : RateLimit.Outcomes := ⟨successes, 0, refusals⟩
    pick [full, spare] sharedQuota = some spare ∧
    (dispatchWithFeedback rule workers demand [full, spare] sharedQuota outcomes.statusOnly state).waiting =
      state.waiting ∧
    state.waiting < (dispatch rule workers demand [full, spare] sharedQuota outcomes state).waiting := by
  have picked := findsSpareReplica full spare sharedQuota fullBudget eligibleSpare positiveQuota
  refine ⟨picked, ?_, normalRefusalsStillPermitDispatch rule workers demand [full, spare] sharedQuota
    spare state successes refusals picked applied requested queued freeWorker⟩
  simp [dispatchWithFeedback, picked, RateLimit.dispatchWithFeedback, RateLimit.Outcomes.statusOnly,
    RateLimit.Feedback.samples, CircuitBreaker.evaluate, CircuitBreaker.evaluateGate, CircuitBreaker.adopted,
    CircuitBreaker.setMode, CircuitBreaker.dispatch, closed, tripped]

theorem ls3_2 (full spare : Replica) (sharedQuota : Nat) (fullBudget : full.remaining = 0)
    (eligibleSpare : eligible spare = true) (positiveQuota : 0 < sharedQuota) :
    pick [full, { spare with ready := false }] sharedQuota = none ∧
    pick [full, spare] sharedQuota = some spare := by
  exact ⟨by simp [pick, Nat.ne_of_gt positiveQuota, eligible, fullBudget],
    findsSpareReplica full spare sharedQuota fullBudget eligibleSpare positiveQuota⟩

theorem ls3_3 (full spare : Replica) (sharedQuota : Nat) (fullBudget : full.remaining = 0)
    (eligibleSpare : eligible spare = true) (positiveQuota : 0 < sharedQuota) :
    pick [full, spare] sharedQuota = some spare ∧ pick [full, spare] 0 = none :=
  ⟨findsSpareReplica full spare sharedQuota fullBudget eligibleSpare positiveQuota, rfl⟩

end Reliability.LoadBalancing

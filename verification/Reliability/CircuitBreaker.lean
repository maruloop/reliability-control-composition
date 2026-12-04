import Std

namespace Reliability.CircuitBreaker

inductive Service where
  | a
  | b
  | c
  deriving DecidableEq, Repr

inductive Mode where
  | closed
  | open
  | halfOpen
  deriving DecidableEq, Repr

structure Samples where
  successes : Nat
  failures : Nat
  deriving DecidableEq, Repr

structure TripRule where
  minimumSamples : Nat
  numerator : Nat
  denominator : Nat
  positiveMinimum : 0 < minimumSamples
  positiveNumerator : 0 < numerator
  validThreshold : numerator ≤ denominator

def TripRule.met (rule : TripRule) (samples : Samples) : Prop :=
  let total := samples.successes + samples.failures
  rule.minimumSamples ≤ total ∧ total * rule.numerator ≤ samples.failures * rule.denominator

instance (rule : TripRule) (samples : Samples) : Decidable (rule.met samples) := by
  unfold TripRule.met
  infer_instance

theorem noTripWithoutFailures (rule : TripRule) (successes : Nat) :
    ¬ rule.met ⟨successes, 0⟩ := by
  intro met
  simp only [TripRule.met, Nat.add_zero, Nat.zero_mul] at met
  have positive : 0 < successes := Nat.lt_of_lt_of_le rule.positiveMinimum met.1
  exact Nat.not_le_of_gt (Nat.mul_pos positive rule.positiveNumerator) met.2

structure Policy where
  enabled : Bool := true
  applyImmediately : Bool := true
  requirePriorSuccess : Bool := false
  countRunningProbes : Bool := true

def adopted : Policy := {}
def withoutBreaker : Policy := { enabled := false }

structure Gate where
  mode : Mode := .closed
  dispatchMode : Mode := .closed
  waitElapsed : Bool := false
  freshSuccess : Bool := false

def setMode (policy : Policy) (gate : Gate) (mode : Mode) : Gate :=
  { gate with mode, dispatchMode := if policy.applyImmediately then mode else gate.dispatchMode }

def evaluateGate (rule : TripRule) (policy : Policy) (samples : Samples) (gate : Gate) : Gate :=
  if policy.enabled = true ∧ gate.mode = .closed ∧ rule.met samples then
    setMode policy { gate with waitElapsed := false, freshSuccess := false } .open
  else
    gate

abbrev Breakers := Service → Gate

def evaluateFor (rule : TripRule) (samples : Samples) (breakers : Breakers)
    (service : Service) : Breakers :=
  fun target => if target = service then evaluateGate rule adopted samples (breakers target)
    else breakers target

theorem otherServiceKeepsItsBreaker (rule : TripRule) (samples : Samples) (breakers : Breakers)
    (service other : Service) (different : other ≠ service) :
    evaluateFor rule samples breakers service other = breakers other := by
  simp [evaluateFor, different]

-- This state projects the shared pool and the gate for the service being analyzed.
structure State where
  waiting : Nat := 0
  queued : Nat := 0
  fastRejections : Nat := 0
  gate : Gate := {}
  runningProbes : Nat := 0
  serviceCapacity : Nat := 0

structure Limits where
  workers : Nat
  probes : Nat

def occupied (state : State) : Nat :=
  state.waiting + state.runningProbes

def dispatch (workers : Nat) (state : State) (demand : Nat) : State :=
  let assigned := min demand (min state.queued (workers - occupied state))
  if state.gate.dispatchMode = .closed then
    { state with queued := state.queued - assigned, waiting := state.waiting + assigned }
  else
    { state with queued := state.queued - assigned, fastRejections := state.fastRejections + assigned }

def evaluate (rule : TripRule) (policy : Policy) (samples : Samples) (state : State) : State :=
  { state with gate := evaluateGate rule policy samples state.gate }

def availableProbeSlots (limit : Nat) (policy : Policy) (state : State) : Nat :=
  if policy.countRunningProbes then limit - state.runningProbes else limit

def startProbes (limits : Limits) (policy : Policy) (state : State) (demand : Nat) : State :=
  let started := min demand (min state.queued
    (min (limits.workers - occupied state) (availableProbeSlots limits.probes policy state)))
  if state.gate.mode ≠ .closed ∧ state.gate.waitElapsed = true ∧
      (policy.requirePriorSuccess = false ∨ state.gate.freshSuccess = true) ∧ 0 < started then
    { state with
      queued := state.queued - started
      runningProbes := state.runningProbes + started
      gate := setMode policy state.gate .halfOpen }
  else
    state

inductive Event where
  | arrive (count : Nat)
  | dispatch (count : Nat)
  | complete (count : Nat)
  | observe (samples : Samples)
  | applyDecision
  | waitEnds
  | startProbes (count : Nat)
  | confirmProbeSuccess (count : Nat)
  | setServiceCapacity (capacity : Nat)

def step (rule : TripRule) (limits : Limits) (policy : Policy) (state : State) : Event → State
  | .arrive count => { state with queued := state.queued + count }
  | .dispatch count => dispatch limits.workers state count
  | .complete count => { state with waiting := state.waiting - count }
  | .observe samples => evaluate rule policy samples state
  | .applyDecision => { state with gate := { state.gate with dispatchMode := state.gate.mode } }
  | .waitEnds => { state with gate := { state.gate with waitElapsed := true } }
  | .startProbes count => startProbes limits policy state count
  | .confirmProbeSuccess count =>
    if 0 < count ∧ count ≤ state.runningProbes ∧ count ≤ state.serviceCapacity then
      { state with
        runningProbes := state.runningProbes - count
        gate := setMode policy { state.gate with freshSuccess := true } .closed }
    else
      state
  | .setServiceCapacity capacity => { state with serviceCapacity := capacity }

def run (rule : TripRule) (limits : Limits) (policy : Policy) (initial : State)
    (events : List Event) : State :=
  events.foldl (step rule limits policy) initial

theorem run_append (rule : TripRule) (limits : Limits) (policy : Policy) (initial : State)
    (before after : List Event) :
    run rule limits policy initial (before ++ after) =
      run rule limits policy (run rule limits policy initial before) after := by
  simp only [run, List.foldl_append]

def callerQueuedAtCapacity (workers : Nat) (state : State) : Prop :=
  0 < state.queued ∧ workers ≤ occupied state

def unnecessaryBlock (workers : Nat) (state : State) : Prop :=
  state.gate.dispatchMode = .open ∧ 0 < state.queued ∧
    occupied state < workers ∧ workers ≤ state.serviceCapacity

def sc1_1 (workers : Nat) (state : State) : Prop :=
  ¬ callerQueuedAtCapacity workers state

def sc1_2 (workers : Nat) (state : State) : Prop :=
  ¬ unnecessaryBlock workers state

def beforeFeedback (workers pending : Nat) : List Event :=
  [.arrive (workers + pending), .dispatch workers]

theorem poolFillsBeforeFeedback (rule : TripRule) (limits : Limits) (policy : Policy)
    (pending : Nat) :
    run rule limits policy {} (beforeFeedback limits.workers pending) =
      { waiting := limits.workers, queued := pending } := by
  simp [run, beforeFeedback, step, dispatch, occupied, Nat.min_eq_right (Nat.le_add_right _ _)]

theorem ls1_1 (rule : TripRule) (limits : Limits) (policy : Policy) (pending : Nat)
    (requested : 0 < pending) :
    callerQueuedAtCapacity limits.workers
      (run rule limits policy {} (beforeFeedback limits.workers pending)) := by
  simp [poolFillsBeforeFeedback, callerQueuedAtCapacity, occupied, requested]

theorem sc1_1_counterexample (rule : TripRule) (limits : Limits) (pending : Nat)
    (requested : 0 < pending) :
    ¬ sc1_1 limits.workers (run rule limits adopted {} (beforeFeedback limits.workers pending)) :=
  fun safe => safe (ls1_1 rule limits adopted pending requested)

def afterFeedback (rule : TripRule) (limits : Limits) (policy : Policy)
    (samples : Samples) (completed nextDemand : Nat) : State :=
  run rule limits policy {} (beforeFeedback limits.workers completed ++
    [.complete completed, .observe samples, .dispatch completed, .arrive nextDemand])

theorem adoptedFreesWorkers (rule : TripRule) (limits : Limits) (samples : Samples)
    (completed nextDemand : Nat) (existing : completed ≤ limits.workers)
    (trip : rule.met samples) :
    (afterFeedback rule limits adopted samples completed nextDemand).fastRejections = completed ∧
    (afterFeedback rule limits adopted samples completed nextDemand).waiting =
      limits.workers - completed := by
  have freed : limits.workers - (limits.workers - completed) = completed := by omega
  simp only [afterFeedback, run_append, poolFillsBeforeFeedback]
  simp [run, step, adopted,
    evaluate, evaluateGate, setMode, dispatch, occupied, trip, freed]

theorem withoutBreakerFillsWorkers (rule : TripRule) (limits : Limits) (samples : Samples)
    (completed nextDemand : Nat) (existing : completed ≤ limits.workers)
    (requested : 0 < nextDemand) :
    callerQueuedAtCapacity limits.workers
      (afterFeedback rule limits withoutBreaker samples completed nextDemand) := by
  have freed : limits.workers - (limits.workers - completed) = completed := by omega
  simp only [afterFeedback, run_append, poolFillsBeforeFeedback]
  simp [run, step, withoutBreaker,
    evaluate, evaluateGate, dispatch, occupied, callerQueuedAtCapacity, requested, freed, existing]

def staleFailure (rule : TripRule) (limits : Limits) (samples : Samples)
    (completed nextDemand : Nat) : State :=
  run rule limits adopted {} (beforeFeedback limits.workers nextDemand ++
    [.setServiceCapacity limits.workers, .complete completed, .observe samples])

theorem ls1_2 (rule : TripRule) (limits : Limits) (samples : Samples)
    (completed nextDemand : Nat) (requested : 0 < nextDemand)
    (existing : 0 < completed) (workers : 0 < limits.workers) (trip : rule.met samples) :
    unnecessaryBlock limits.workers (staleFailure rule limits samples completed nextDemand) := by
  have available : limits.workers - completed < limits.workers := by omega
  simp only [staleFailure, run_append, poolFillsBeforeFeedback]
  simp [run, step, evaluate, evaluateGate,
    adopted, setMode, unnecessaryBlock, occupied, trip, requested, available]

theorem sc1_2_counterexample (rule : TripRule) (limits : Limits) (samples : Samples)
    (completed nextDemand : Nat) (requested : 0 < nextDemand)
    (existing : 0 < completed) (workers : 0 < limits.workers) (trip : rule.met samples) :
    ¬ sc1_2 limits.workers (staleFailure rule limits samples completed nextDemand) :=
  fun safe => safe (ls1_2 rule limits samples completed nextDemand requested existing workers trip)

def probeAfterOpen (rule : TripRule) (limits : Limits) (policy : Policy)
    (samples : Samples) (available demand : Nat) : State :=
  run rule limits policy {}
    [.observe samples, .setServiceCapacity available, .waitEnds, .arrive demand, .startProbes demand]

theorem ls1_3 (rule : TripRule) (limits : Limits) (samples : Samples)
    (available trial nextDemand : Nat) (trip : rule.met samples)
    (nonemptyTrial : 0 < trial) (canProcessTrial : trial ≤ available)
    (cannotProcessNormal : available < limits.workers) (probeBudget : trial ≤ limits.probes)
    (requested : 0 < nextDemand) :
    callerQueuedAtCapacity limits.workers
      (run rule limits adopted (probeAfterOpen rule limits adopted samples available trial)
        [.confirmProbeSuccess trial, .arrive (limits.workers + nextDemand), .dispatch limits.workers]) := by
  have fitsPool : trial ≤ limits.workers := by omega
  have fitsBoth : trial ≤ min limits.workers limits.probes := Nat.le_min.mpr ⟨fitsPool, probeBudget⟩
  simp [probeAfterOpen, run, step, startProbes, availableProbeSlots, evaluate, evaluateGate, adopted,
    setMode, trip, Nat.min_eq_left fitsBoth, nonemptyTrial, canProcessTrial, dispatch,
    callerQueuedAtCapacity, occupied, Nat.min_eq_right (Nat.le_add_right _ _), requested]

theorem ls1_4 (rule : TripRule) (limits : Limits) (samples : Samples) (demand : Nat)
    (trip : rule.met samples) (requested : 0 < demand) (workers : 0 < limits.workers) :
    unnecessaryBlock limits.workers
      (probeAfterOpen rule limits { requirePriorSuccess := true } samples limits.workers demand) := by
  simp [probeAfterOpen, run, step, startProbes, evaluate, evaluateGate, setMode, trip,
    unnecessaryBlock, occupied, requested, workers]

theorem ls1_5 (rule : TripRule) (limits : Limits) (samples : Samples)
    (first second nextDemand : Nat) (trip : rule.met samples)
    (firstPositive : 0 < first) (secondPositive : 0 < second)
    (fillsPool : first + second = limits.workers)
    (firstFits : first ≤ limits.probes) (secondFits : second ≤ limits.probes)
    (requested : 0 < nextDemand) :
    callerQueuedAtCapacity limits.workers
      (run rule limits { countRunningProbes := false }
        (probeAfterOpen rule limits { countRunningProbes := false } samples 0 first)
        [.arrive second, .startProbes second, .arrive nextDemand]) := by
  have firstFitsPool : first ≤ limits.workers := by omega
  have freeAfterFirst : limits.workers - first = second := by omega
  have firstFitsBoth : first ≤ min limits.workers limits.probes :=
    Nat.le_min.mpr ⟨firstFitsPool, firstFits⟩
  simp [probeAfterOpen, run, step, startProbes, availableProbeSlots, evaluate, evaluateGate, setMode,
    trip, Nat.min_eq_left firstFitsBoth, firstPositive, freeAfterFirst, Nat.min_eq_left secondFits,
    secondPositive, callerQueuedAtCapacity, occupied, fillsPool, requested]

theorem ls1_6 (rule : TripRule) (limits : Limits) (samples : Samples)
    (completed nextDemand : Nat) (trip : rule.met samples)
    (completedSome : 0 < completed) (existing : completed ≤ limits.workers)
    (requested : 0 < nextDemand) :
    let next := afterFeedback rule limits { applyImmediately := false } samples completed nextDemand
    next.gate.mode = .open ∧ next.gate.dispatchMode = .closed ∧
      limits.workers - completed < next.waiting ∧ callerQueuedAtCapacity limits.workers next := by
  have freed : limits.workers - (limits.workers - completed) = completed := by omega
  have refilled : limits.workers - completed < limits.workers := by omega
  simp only [afterFeedback, run_append, poolFillsBeforeFeedback]
  simp [run, step, evaluate, evaluateGate, setMode, dispatch, occupied, callerQueuedAtCapacity,
    trip, requested, freed, existing, refilled]

theorem openDispatchKeepsOccupancy (workers demand : Nat) (state : State)
    (openMode : state.gate.dispatchMode = .open) :
    (dispatch workers state demand).waiting = state.waiting := by
  simp [dispatch, openMode]

theorem pendingProbesBound (limits : Limits) (state : State) (demand : Nat)
    (withinLimit : state.runningProbes ≤ limits.probes) :
    (startProbes limits adopted state demand).runningProbes ≤ limits.probes := by
  simp only [startProbes]
  split
  · simp only [availableProbeSlots, adopted, ite_true]
    have fits : min demand (min state.queued
          (min (limits.workers - occupied state) (limits.probes - state.runningProbes))) ≤
        limits.probes - state.runningProbes :=
      Nat.le_trans (Nat.min_le_right _ _) (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _))
    omega
  · exact withinLimit

theorem noSuccessNeededForFirstProbe (limits : Limits) (state : State) (demand : Nat)
    (openMode : state.gate.mode = .open) (elapsed : state.gate.waitElapsed = true)
    (requested : 0 < demand) (queued : 0 < state.queued)
    (available : occupied state < limits.workers) (probeBudget : state.runningProbes < limits.probes) :
    state.runningProbes < (startProbes limits adopted state demand).runningProbes := by
  have workersLeft : 0 < limits.workers - occupied state := by omega
  have probesLeft : 0 < limits.probes - state.runningProbes := by omega
  simp [startProbes, availableProbeSlots, adopted, openMode, elapsed, requested, queued,
    workersLeft, probesLeft, Nat.lt_min]

def dispatchWithReserve (workers reserve : Nat) (state : State) (demand : Nat) : State :=
  dispatch (workers - reserve) state demand

theorem occupancyFeedbackPreventsSaturation (workers reserve demand : Nat) (state : State)
    (positiveReserve : 0 < reserve) (safeBefore : occupied state < workers) :
    occupied (dispatchWithReserve workers reserve state demand) < workers := by
  simp only [dispatchWithReserve, dispatch]
  split
  · have fits : min demand (min state.queued (workers - reserve - occupied state)) ≤
        workers - reserve - occupied state :=
      Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
    simp only [occupied] at fits safeBefore ⊢
    omega
  · exact safeBefore

end Reliability.CircuitBreaker

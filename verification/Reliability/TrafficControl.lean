import Reliability.Composition

namespace Reliability.TrafficControl

open Composition (Plan DispatchInput)
open LoadBalancing (Replica)

structure Endpoint where
  replica : Replica
  registered : Bool
  probePassed : Bool
  excludedUntil : Nat
  failureDomain : Nat

def Endpoint.available (endpoint : Endpoint) : Bool :=
  endpoint.registered && endpoint.replica.ready

def Endpoint.healthy (endpoint : Endpoint) (now : Nat) : Bool :=
  endpoint.available && endpoint.probePassed && decide (endpoint.excludedUntil ≤ now)

structure PanicThreshold where
  numerator : Nat
  denominator : Nat

def panic (endpoints : List Endpoint) (now : Nat) (threshold : PanicThreshold) : Bool :=
  let readyCount := (endpoints.filter Endpoint.available).length
  let healthyCount := (endpoints.filter (fun endpoint => endpoint.healthy now)).length
  decide (0 < readyCount ∧ healthyCount * threshold.denominator < readyCount * threshold.numerator)

def eligibleEndpoints (endpoints : List Endpoint) (now : Nat) (panicActive : Bool) : List Endpoint :=
  endpoints.filter (fun endpoint => endpoint.available && (endpoint.healthy now || panicActive))

theorem entryMustStillBeRegistered (endpoints : List Endpoint) (now : Nat)
    (panicActive : Bool) (endpoint : Endpoint)
    (candidate : endpoint ∈ eligibleEndpoints endpoints now panicActive) :
    endpoint.registered = true := by
  have membership := (List.mem_filter.mp candidate).2
  simp only [Endpoint.available, Bool.and_eq_true] at membership
  exact membership.1.1

theorem staleProbeCanHideRecovery (endpoint : Endpoint) (now : Nat)
    (ready : endpoint.available = true) (outdated : endpoint.probePassed = false)
    (expired : endpoint.excludedUntil ≤ now) :
    endpoint.healthy now = false ∧ ({ endpoint with probePassed := true } : Endpoint).healthy now = true := by
  have active : endpoint.registered = true ∧ endpoint.replica.ready = true := by
    simpa [Endpoint.available] using ready
  simp [Endpoint.healthy, Endpoint.available, active.1, active.2, outdated, expired]

theorem panicCanOverrideProbe (endpoint : Endpoint) (now : Nat)
    (registeredAndReady : endpoint.available = true) (unhealthy : endpoint.healthy now = false) :
    eligibleEndpoints [endpoint] now false = [] ∧ eligibleEndpoints [endpoint] now true = [endpoint] := by
  simp [eligibleEndpoints, registeredAndReady, unhealthy]

structure Retry where
  requested : Nat
  retryable : Bool
  replayable : Bool
  failedAt : Nat
  backoff : Nat
  jitter : Nat
  attemptId : Nat
  confirmationId : Nat
  completed : Bool

def Retry.afterBackoff (retry : Retry) (now : Nat) : Nat :=
  if retry.retryable = true ∧ retry.replayable = true ∧ retry.failedAt + retry.backoff + retry.jitter ≤ now
  then retry.requested else 0

def Retry.confirmed (retry : Retry) : Bool :=
  retry.completed && decide (retry.attemptId = retry.confirmationId)

def Retry.authorized (retry : Retry) (now : Nat) : Nat :=
  if retry.confirmed then retry.afterBackoff now else 0

theorem independentRetryLayersMultiplyAttempts (clientLimit bffLimit globalLimit clientDemand bffDemand : Nat)
    (clientUsesLimit : clientLimit ≤ clientDemand) (bffUsesLimit : bffLimit ≤ bffDemand)
    (excess : globalLimit < clientLimit * bffLimit) :
    let clientAttempts := min clientLimit clientDemand
    let bffAttempts := min bffLimit bffDemand
    clientAttempts ≤ clientLimit ∧ bffAttempts ≤ bffLimit ∧ globalLimit < clientAttempts * bffAttempts := by
  simp [Nat.min_eq_left clientUsesLimit, Nat.min_eq_left bffUsesLimit, excess]

theorem pendingExecutionRejectsRetryWhenFeedbackIsSound (retry : Retry) (now : Nat)
    (running : Bool) (stillRunning : running = true)
    (sound : retry.confirmed = true → running = false) :
    retry.authorized now = 0 := by
  unfold Retry.authorized
  split
  · rename_i confirmed
    cases stillRunning.symm.trans (sound confirmed)
  · rfl

structure Throttle where
  previous : Nat
  currentEpoch : Nat
  observedEpoch : Nat
  observedCapacity : Nat
  increase : Nat

def Throttle.limit (throttle : Throttle) : Nat :=
  if throttle.currentEpoch = throttle.observedEpoch
  then min throttle.observedCapacity (throttle.previous + throttle.increase)
  else throttle.previous

theorem ignoresOldThrottleFeedback (throttle : Throttle)
    (stale : throttle.currentEpoch ≠ throttle.observedEpoch) :
    throttle.limit = throttle.previous := by
  simp [Throttle.limit, stale]

structure Deadline where
  remaining : Nat
  expectedCost : Nat
  reserve : Nat

def Deadline.allows (deadline : Deadline) : Bool :=
  decide (deadline.expectedCost + deadline.reserve ≤ deadline.remaining)

theorem staleDeadlineCanAllowUnsafeSend (old actual : Deadline)
    (expected : old.expectedCost + old.reserve ≤ old.remaining)
    (exceeds : actual.remaining < actual.expectedCost + actual.reserve) :
    old.allows = true ∧ actual.allows = false := by
  simp [Deadline.allows, expected, Nat.not_le_of_gt exceeds]

structure Permits where
  bffCapacity : Nat
  bffUsed : Nat
  serviceCapacity : Nat
  serviceUsed : Nat

def Permits.headroom (permits : Permits) : Nat :=
  min (permits.bffCapacity - permits.bffUsed) (permits.serviceCapacity - permits.serviceUsed)

structure Hedge where
  requested : Nat
  safeRead : Bool
  primaryAt : Nat
  delay : Nat
  primaryDomain : Nat

inductive Priority where
  | critical
  | normal
  | optional

structure Admission where
  capacity : Nat
  criticalReserve : Nat
  normalReserve : Nat
  criticalUsed : Nat
  normalUsed : Nat
  optionalUsed : Nat

def Admission.occupied (admission : Admission) : Nat :=
  admission.criticalUsed + admission.normalUsed + admission.optionalUsed

def Admission.reserveForOthers (admission : Admission) : Priority → Nat
  | .critical => admission.normalReserve - admission.normalUsed
  | .normal => admission.criticalReserve - admission.criticalUsed
  | .optional =>
    (admission.criticalReserve - admission.criticalUsed) + (admission.normalReserve - admission.normalUsed)

def Admission.headroom (admission : Admission) (priority : Priority) : Nat :=
  admission.capacity - (admission.occupied + admission.reserveForOthers priority)

structure Input where
  endpoints : List Endpoint
  now : Nat
  threshold : PanicThreshold
  primary : Nat
  limit : Nat
  extraBudget : Nat
  retry : Retry
  throttle : Throttle
  deadline : Deadline
  permits : Permits
  hedge : Hedge
  admission : Admission
  priority : Priority

def afterHealthChecking (input : Input) : Plan :=
  { replicas := (eligibleEndpoints input.endpoints input.now false).map Endpoint.replica
    primary := input.primary
    limit := input.limit
    extraBudget := input.extraBudget }

def afterPanicMode (input : Input) : Plan :=
  let panicActive := panic input.endpoints input.now input.threshold
  { afterHealthChecking input with
    replicas := (eligibleEndpoints input.endpoints input.now panicActive).map Endpoint.replica }

def afterRetry (input : Input) : Plan :=
  { afterPanicMode input with retries := input.retry.afterBackoff input.now }

def afterThrottling (input : Input) : Plan :=
  (afterRetry input).restrict input.throttle.limit

def afterCancellation (input : Input) : Plan :=
  { afterThrottling input with retries := input.retry.authorized input.now }

def afterDeadline (input : Input) : Plan :=
  let previous := afterCancellation input
  previous.restrict (if input.deadline.allows then previous.limit else 0)

def afterConcurrencyLimiting (input : Input) : Plan :=
  (afterDeadline input).restrict input.permits.headroom

def afterHedging (input : Input) : Plan :=
  let previous := afterConcurrencyLimiting input
  let eligible := eligibleEndpoints input.endpoints input.now (panic input.endpoints input.now input.threshold)
  let alternate := eligible.filter (fun endpoint =>
    decide (endpoint.failureDomain ≠ input.hedge.primaryDomain) && LoadBalancing.eligible endpoint.replica)
  if input.hedge.safeRead = true ∧ input.hedge.primaryAt + input.hedge.delay ≤ input.now ∧
      alternate ≠ [] then
    { previous with replicas := alternate.map Endpoint.replica, hedges := input.hedge.requested }
  else
    previous

def plan (input : Input) : Plan :=
  (afterHedging input).restrict (input.admission.headroom input.priority)

theorem planUsesConfirmedRetryCount (input : Input) :
    (plan input).retries = input.retry.authorized input.now := by
  simp only [plan, Plan.restrict, afterHedging]
  split <;> rfl

theorem planKeepsAttemptBudget (input : Input) :
    (plan input).demand ≤ input.primary + input.extraBudget := by
  have sameBudget : (plan input).primary + (plan input).extraBudget =
      input.primary + input.extraBudget := by
    simp only [plan, Plan.restrict, afterHedging]
    split <;> rfl
  rw [← sameBudget]
  exact (plan input).demandWithinAttemptBudget

theorem afterHedgingLimit (input : Input) : (afterHedging input).limit = (afterConcurrencyLimiting input).limit := by
  simp only [afterHedging]
  split <;> rfl

theorem deadlineRetainsVeto (input : Input) (late : input.deadline.allows = false) :
    (plan input).limit = 0 := by
  have restricted : (afterDeadline input).limit = 0 := by
    simp [afterDeadline, late, Plan.restrict]
  simp [plan, Plan.restrict, afterHedgingLimit, afterConcurrencyLimiting, restricted]

theorem limitWithinPermits (input : Input) : (plan input).limit ≤ input.permits.headroom := by
  have retained := (afterHedging input).restrictDoesNotIncreaseLimit (input.admission.headroom input.priority)
  rw [afterHedgingLimit] at retained
  exact Nat.le_trans retained (Nat.min_le_right _ _)

theorem limitWithinAdmission (input : Input) : (plan input).limit ≤ input.admission.headroom input.priority :=
  Nat.min_le_right _ _

theorem planRespectsPermits (input : Input) (dispatchInput : DispatchInput)
    (bffFits : input.permits.bffUsed ≤ input.permits.bffCapacity)
    (serviceFits : input.permits.serviceUsed ≤ input.permits.serviceCapacity) :
    input.permits.bffUsed + Composition.sent dispatchInput (plan input) ≤ input.permits.bffCapacity ∧
      input.permits.serviceUsed + Composition.sent dispatchInput (plan input) ≤ input.permits.serviceCapacity := by
  have demand := Composition.sentWithin dispatchInput (plan input)
  have capped := (plan input).demandWithinLimit
  have retained := limitWithinPermits input
  have bffBound : input.permits.headroom ≤ input.permits.bffCapacity - input.permits.bffUsed := Nat.min_le_left _ _
  have serviceBound : input.permits.headroom ≤ input.permits.serviceCapacity - input.permits.serviceUsed :=
    Nat.min_le_right _ _
  omega

theorem protectsOtherPriorities (input : Input) (dispatchInput : DispatchInput)
    (fits : input.admission.occupied + input.admission.reserveForOthers input.priority ≤
      input.admission.capacity) :
    input.admission.occupied + input.admission.reserveForOthers input.priority +
      Composition.sent dispatchInput (plan input) ≤ input.admission.capacity := by
  have bounded := Composition.sentWithin dispatchInput (plan input)
  have limited := (afterHedging input).restrictWithin (input.admission.headroom input.priority)
  change (plan input).demand ≤ input.admission.headroom input.priority at limited
  unfold Admission.headroom at limited
  omega

end Reliability.TrafficControl

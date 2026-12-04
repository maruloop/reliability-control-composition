import Reliability.TrafficControl
import Reliability.ResponseControl
import Reliability.Autoscaling
import Reliability.ReplicaLifecycle

namespace Reliability.System

structure Input where
  service : CircuitBreaker.Service
  transport : Composition.DispatchInput
  traffic : TrafficControl.Input
  response : ResponseControl.Input
  scaling : Autoscaling.Input
  lifecycle : ReplicaLifecycle.Input

def afterResponseControl (input : Input) : Composition.Plan :=
  let previous := TrafficControl.plan input.traffic
  if input.service = .c then ResponseControl.plan input.response previous else previous

def afterAutoscaling (input : Input) : Composition.Plan :=
  Autoscaling.plan input.scaling (afterResponseControl input)

def plan (input : Input) : Composition.Plan :=
  ReplicaLifecycle.plan input.lifecycle (afterAutoscaling input)

def dispatch (input : Input) : CircuitBreaker.State :=
  Composition.dispatch input.transport (plan input)

def sent (input : Input) : Nat :=
  Composition.sent input.transport (plan input)

structure Result where
  dispatch : CircuitBreaker.State
  reply : ResponseControl.Reply
  desiredReplicas : Nat

def execute (input : Input) : Result :=
  ⟨dispatch input, ResponseControl.reply input.response, Autoscaling.desiredReplicas input.scaling⟩

theorem preservesOpenBreaker (input : Input) (mode : input.transport.breaker.gate.mode = .open)
    (applied : input.transport.breaker.gate.dispatchMode = .open) :
    (dispatch input).waiting = input.transport.breaker.waiting :=
  Composition.preservesOpenBreaker input.transport (plan input) mode applied

theorem preservesSharedQuota (input : Input) (empty : input.transport.sharedQuota = 0) :
    dispatch input = input.transport.breaker :=
  Composition.preservesSharedQuota input.transport (plan input) empty

theorem sentWithinSharedQuota (input : Input) : sent input ≤ input.transport.sharedQuota :=
  Composition.sentWithinQuota input.transport (plan input)

theorem stillSendsAfterNormalRefusals (input : Input) (replica : LoadBalancing.Replica)
    (picked : LoadBalancing.pick (plan input).replicas input.transport.sharedQuota = some replica)
    (healthy : input.transport.outcomes.executionFailures = 0)
    (closed : input.transport.breaker.gate.dispatchMode = .closed)
    (requested : 0 < (plan input).demand) (queued : 0 < input.transport.breaker.queued)
    (free : CircuitBreaker.occupied input.transport.breaker < input.transport.workers) :
    input.transport.breaker.waiting < (dispatch input).waiting :=
  Composition.stillSendsAfterNormalRefusals input.transport (plan input) replica picked
    healthy closed requested queued free

theorem optionalCacheHitStopsNewSend (input : Input) (optional : input.service = .c)
    (fresh : ResponseControl.freshCache input.response = true) :
    dispatch input = input.transport.breaker := by
  have zero : (afterResponseControl input).limit = 0 := by
    simpa [afterResponseControl, optional] using
      ResponseControl.freshHitSendsZero input.response (TrafficControl.plan input.traffic) fresh
  have scalingPreserves := Autoscaling.planDoesNotIncreaseLimit input.scaling (afterResponseControl input)
  have lifecyclePreserves := ReplicaLifecycle.planDoesNotIncreaseLimit input.lifecycle (afterAutoscaling input)
  have demandBound := (plan input).demandWithinLimit
  change (afterAutoscaling input).limit ≤ (afterResponseControl input).limit at scalingPreserves
  change (plan input).limit ≤ (afterAutoscaling input).limit at lifecyclePreserves
  apply Composition.sendRequiresBudget
  omega

theorem retainsDatabaseCapacity (input : Input)
    (fits : input.scaling.database.used ≤ input.scaling.database.capacity) :
    input.scaling.database.used + sent input * input.scaling.database.queriesPerStart ≤
      input.scaling.database.capacity :=
  Autoscaling.databaseBudgetSurvives input.scaling (afterResponseControl input) (plan input)
    (ReplicaLifecycle.planDoesNotIncreaseLimit input.lifecycle (afterAutoscaling input)) fits input.transport

theorem laterControllersRespectTrafficLimit (input : Input) :
    (plan input).limit ≤ (TrafficControl.plan input.traffic).limit := by
  have responsePreserves : (afterResponseControl input).limit ≤ (TrafficControl.plan input.traffic).limit := by
    unfold afterResponseControl
    split
    · exact ResponseControl.planDoesNotIncreaseLimit _ _
    · exact Nat.le_refl _
  exact Nat.le_trans (ReplicaLifecycle.planDoesNotIncreaseLimit input.lifecycle (afterAutoscaling input))
    (Nat.le_trans (Autoscaling.planDoesNotIncreaseLimit input.scaling (afterResponseControl input)) responsePreserves)

theorem deadlineStillStopsNewSend (input : Input) (late : input.traffic.deadline.allows = false) :
    dispatch input = input.transport.breaker := by
  have zero := TrafficControl.deadlineRetainsVeto input.traffic late
  have retained := laterControllersRespectTrafficLimit input
  have demand := (plan input).demandWithinLimit
  apply Composition.sendRequiresBudget
  omega

theorem retainsConcurrencyAndPriority (input : Input)
    (bffFits : input.traffic.permits.bffUsed ≤ input.traffic.permits.bffCapacity)
    (serviceFits : input.traffic.permits.serviceUsed ≤ input.traffic.permits.serviceCapacity)
    (reserveFits : input.traffic.admission.occupied +
      input.traffic.admission.reserveForOthers input.traffic.priority ≤ input.traffic.admission.capacity) :
    input.traffic.permits.bffUsed + sent input ≤ input.traffic.permits.bffCapacity ∧
    input.traffic.permits.serviceUsed + sent input ≤ input.traffic.permits.serviceCapacity ∧
    input.traffic.admission.occupied + input.traffic.admission.reserveForOthers input.traffic.priority +
      sent input ≤ input.traffic.admission.capacity := by
  have demand := Composition.sentWithin input.transport (plan input)
  have planBound := (plan input).demandWithinLimit
  have prior := laterControllersRespectTrafficLimit input
  have permits := TrafficControl.limitWithinPermits input.traffic
  have reserve := TrafficControl.limitWithinAdmission input.traffic
  dsimp only [TrafficControl.Admission.headroom] at reserve
  have bff := Nat.le_trans permits (Nat.min_le_left
    (input.traffic.permits.bffCapacity - input.traffic.permits.bffUsed)
    (input.traffic.permits.serviceCapacity - input.traffic.permits.serviceUsed))
  have service := Nat.le_trans permits (Nat.min_le_right
    (input.traffic.permits.bffCapacity - input.traffic.permits.bffUsed)
    (input.traffic.permits.serviceCapacity - input.traffic.permits.serviceUsed))
  unfold sent
  omega

theorem selectedReplicaComesFromAuthorizedCandidates (input : Input) (replica : LoadBalancing.Replica)
    (picked : LoadBalancing.pick (plan input).replicas input.transport.sharedQuota = some replica) :
    ∃ prior ∈ (afterAutoscaling input).replicas,
      ReplicaLifecycle.eligible input.lifecycle prior = true ∧
        ReplicaLifecycle.capCold input.lifecycle prior = replica := by
  apply ReplicaLifecycle.candidateCameFromPreviousPlan
  unfold LoadBalancing.pick at picked
  split at picked
  · contradiction
  · exact List.mem_of_find?_eq_some picked

theorem retainsColdReplicaLimit (input : Input) (replica : LoadBalancing.Replica)
    (picked : LoadBalancing.pick (plan input).replicas input.transport.sharedQuota = some replica)
    (cold : (input.lifecycle.view replica.id).warm = false) :
    sent input ≤ (input.lifecycle.view replica.id).coldPermits := by
  obtain ⟨prior, _, _, same⟩ := selectedReplicaComesFromAuthorizedCandidates input replica picked
  have sameId : prior.id = replica.id :=
    (ReplicaLifecycle.capColdKeepsIdentity input.lifecycle prior).symm.trans (congrArg LoadBalancing.Replica.id same)
  have priorCold : (input.lifecycle.view prior.id).warm = false := sameId.symm ▸ cold
  have cap := ReplicaLifecycle.coldReplicaCapacityIsBounded input.lifecycle prior priorCold
  rw [same, sameId] at cap
  exact Nat.le_trans (Composition.sentWithinChosenReplica input.transport (plan input) replica picked) cap

theorem laterControllersRequireRetryConfirmation (input : Input)
    (unconfirmed : input.traffic.retry.confirmed = false) :
    (plan input).retries = 0 := by
  have inherited : (plan input).retries = (TrafficControl.plan input.traffic).retries := by
    change (afterResponseControl input).retries = (TrafficControl.plan input.traffic).retries
    unfold afterResponseControl
    split <;> rfl
  rw [inherited, TrafficControl.planUsesConfirmedRetryCount]
  simp [TrafficControl.Retry.authorized, unconfirmed]

theorem replyKeepsRequiredServices (input : Input) (successful : (execute input).reply.successful = true) :
    input.response.hasA = true ∧ input.response.hasB = true :=
  ResponseControl.replyRequiresAB input.response successful

end Reliability.System

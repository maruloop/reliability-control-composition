import Reliability.Composition

namespace Reliability.ReplicaLifecycle

open Composition (Plan)
open LoadBalancing (Replica)

structure View where
  initialized : Bool
  essentialReady : Bool
  localProgress : Bool
  restarting : Bool
  draining : Bool
  warm : Bool
  coldPermits : Nat
  refusalVersion : Nat

def View.ready (view : View) : Bool := view.initialized && view.essentialReady

def View.restartRequested (view : View) : Bool := !view.localProgress

structure Input where
  view : Nat → View
  refusalVersion : Nat

def eligible (input : Input) (replica : Replica) : Bool :=
  let view := input.view replica.id
  view.ready && view.localProgress && !view.restarting && !view.draining &&
    decide (view.refusalVersion = input.refusalVersion)

def capCold (input : Input) (replica : Replica) : Replica :=
  let view := input.view replica.id
  if view.warm then replica else { replica with remaining := min replica.remaining view.coldPermits }

def plan (input : Input) (previous : Plan) : Plan :=
  { previous with replicas := (previous.replicas.filter (eligible input)).map (capCold input) }

theorem planDoesNotIncreaseLimit (input : Input) (previous : Plan) :
    (plan input previous).limit ≤ previous.limit := Nat.le_refl _

theorem planPreservesPrimaryAndExtraBudget (input : Input) (previous : Plan) :
    (plan input previous).primary = previous.primary ∧
      (plan input previous).extraBudget = previous.extraBudget := ⟨rfl, rfl⟩

theorem unrelatedFailureCanRemoveReadyReplica (view : View) (dependencyHealthy : Bool)
    (ready : view.ready = true) (unrelatedOutage : dependencyHealthy = false) :
    (view.ready && dependencyHealthy) = false ∧ view.ready = true := by
  simp [ready, unrelatedOutage]

theorem deepLivenessCanRestartAProgressingProcess (view : View) (dependencyHealthy : Bool)
    (progresses : view.localProgress = true) (outage : dependencyHealthy = false) :
    !(view.localProgress && dependencyHealthy) = true ∧ view.restartRequested = false := by
  simp [progresses, outage, View.restartRequested]

theorem candidateCameFromPreviousPlan (input : Input) (previous : Plan) (target : Replica)
    (candidate : target ∈ (plan input previous).replicas) :
    ∃ prior ∈ previous.replicas, eligible input prior = true ∧ capCold input prior = target := by
  rcases List.mem_map.mp candidate with ⟨prior, member, same⟩
  have available := List.mem_filter.mp member
  exact ⟨prior, available.1, available.2, same⟩

theorem capColdKeepsIdentity (input : Input) (replica : Replica) :
    (capCold input replica).id = replica.id := by
  simp only [capCold]
  split <;> rfl

theorem coldReplicaCapacityIsBounded (input : Input) (replica : Replica)
    (cold : (input.view replica.id).warm = false) :
    (capCold input replica).remaining ≤ (input.view replica.id).coldPermits := by
  simp [capCold, cold]
  exact Nat.min_le_right _ _

theorem excludesDrainingReplica (input : Input) (replica : Replica)
    (draining : (input.view replica.id).draining = true) : eligible input replica = false := by
  simp [eligible, draining]

theorem excludesRestartingReplica (input : Input) (replica : Replica)
    (restarting : (input.view replica.id).restarting = true) : eligible input replica = false := by
  simp [eligible, restarting]

theorem excludesIncompatibleRefusalVersion (input : Input) (replica : Replica)
    (incompatible : (input.view replica.id).refusalVersion ≠ input.refusalVersion) :
    eligible input replica = false := by
  simp [eligible, incompatible]

structure Drain where
  inFlight : Nat
  startedAt : Nat
  now : Nat
  grace : Nat

inductive DrainAction where
  | finished
  | waitForCompletion
  | cancelRemaining

def Drain.action (drain : Drain) : DrainAction :=
  if drain.inFlight = 0 then .finished
  else if drain.now < drain.startedAt + drain.grace then .waitForCompletion
  else .cancelRemaining

theorem allowsExistingWorkUntilGraceEnds (drain : Drain)
    (active : 0 < drain.inFlight) (within : drain.now < drain.startedAt + drain.grace) :
    drain.action = .waitForCompletion := by
  simp [Drain.action, Nat.ne_of_gt active, within]

theorem afterGraceCancelsRemainingWork (drain : Drain)
    (active : 0 < drain.inFlight) (expired : drain.startedAt + drain.grace ≤ drain.now) :
    drain.action = .cancelRemaining := by
  simp [Drain.action, Nat.ne_of_gt active, Nat.not_lt_of_ge expired]

end Reliability.ReplicaLifecycle

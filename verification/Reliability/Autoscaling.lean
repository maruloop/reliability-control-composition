import Reliability.Composition

namespace Reliability.Autoscaling

open Composition (DispatchInput Plan)

structure Demand where
  admitted : Nat
  blockedBeforeSend : Nat
  refusedAtAdmission : Nat

def Demand.offered (demand : Demand) : Nat :=
  demand.admitted + demand.blockedBeforeSend + demand.refusedAtAdmission

def overloaded (running target traffic : Nat) : Bool :=
  decide (running * target < traffic)

theorem maskedDemandCanHideOverload (demand : Demand) (running target : Nat)
    (admittedFits : demand.admitted ≤ running * target)
    (offeredExceeds : running * target < demand.offered) :
    overloaded running target demand.admitted = false ∧ overloaded running target demand.offered = true := by
  simp [overloaded, Nat.not_lt_of_ge admittedFits, offeredExceeds]

structure Policy where
  minimum : Nat
  targetPerReplica : Nat
  scaleOutStep : Nat
  scaleInStep : Nat
  stabilizationWindow : Nat

structure Database where
  capacity : Nat
  used : Nat
  queriesPerStart : Nat

def Database.headroom (database : Database) (previousLimit : Nat) : Nat :=
  if database.queriesPerStart = 0 then previousLimit
  else (database.capacity - database.used) / database.queriesPerStart

structure Input where
  policy : Policy
  demand : Demand
  running : Nat
  stableFor : Nat
  database : Database

def desired (input : Input) (traffic : Nat) : Nat :=
  let target := input.policy.targetPerReplica
  max input.policy.minimum ((traffic + target - 1) / target)

def adjust (input : Input) (traffic : Nat) : Nat :=
  let goal := desired input traffic
  if input.policy.targetPerReplica = 0 then input.running
  else if overloaded input.running input.policy.targetPerReplica traffic then
    max input.running (min goal (input.running + input.policy.scaleOutStep))
  else if goal < input.running ∧ input.policy.stabilizationWindow ≤ input.stableFor then
    max goal (input.running - input.policy.scaleInStep)
  else input.running

def desiredReplicas (input : Input) : Nat :=
  adjust input input.demand.offered

theorem maintainsStabilityDuringScaleIn (input : Input)
    (withinCurrent : input.demand.offered ≤ input.running * input.policy.targetPerReplica)
    (tooSoon : input.stableFor < input.policy.stabilizationWindow) :
    desiredReplicas input = input.running := by
  simp [desiredReplicas, adjust, overloaded, Nat.not_lt_of_ge withinCurrent, Nat.not_le_of_gt tooSoon]

theorem offeredDemandPreventsScaleIn (input : Input)
    (overCapacity : input.running * input.policy.targetPerReplica < input.demand.offered) :
    input.running ≤ desiredReplicas input := by
  by_cases invalidTarget : input.policy.targetPerReplica = 0
  · simp [desiredReplicas, adjust, invalidTarget]
  · simpa [desiredReplicas, adjust, overloaded, invalidTarget, overCapacity] using
      Nat.le_max_left input.running (min (desired input input.demand.offered) (input.running + input.policy.scaleOutStep))

theorem localScaleInCanLeaveInsufficientCapacity (input : Input)
    (positiveTarget : 0 < input.policy.targetPerReplica) (noAdmitted : input.demand.admitted = 0)
    (aboveMinimum : input.policy.minimum < input.running)
    (positiveScaleIn : 0 < input.policy.scaleInStep)
    (stable : input.policy.stabilizationWindow ≤ input.stableFor)
    (offeredExceeds : input.running * input.policy.targetPerReplica < input.demand.offered) :
    let afterScaleIn := adjust input input.demand.admitted
    afterScaleIn < input.running ∧
      afterScaleIn * input.policy.targetPerReplica < input.demand.offered := by
  have zeroTarget : (input.policy.targetPerReplica - 1) / input.policy.targetPerReplica = 0 :=
    Nat.div_eq_of_lt (by omega)
  have desiredAtZero : desired input 0 = input.policy.minimum := by
    simp [desired, zeroTarget]
  have decision : adjust input input.demand.admitted =
      max input.policy.minimum (input.running - input.policy.scaleInStep) := by
    simp [adjust, desiredAtZero, noAdmitted, Nat.ne_of_gt positiveTarget, overloaded, aboveMinimum, stable]
  have reduced : max input.policy.minimum (input.running - input.policy.scaleInStep) < input.running :=
    Nat.max_lt.mpr ⟨aboveMinimum, by omega⟩
  simp only [decision]
  exact ⟨reduced, Nat.lt_of_le_of_lt
    (Nat.mul_le_mul_right _ (Nat.le_of_lt reduced)) offeredExceeds⟩

theorem independentGroupsCanOverloadDatabase (warm cold capacity : Nat)
    (warmWithin : warm ≤ capacity) (coldWithin : cold ≤ capacity)
    (competesForWarmCapacity : capacity - warm < cold) :
    warm ≤ capacity ∧ cold ≤ capacity ∧ capacity < warm + cold :=
  ⟨warmWithin, coldWithin, by omega⟩

def plan (input : Input) (previous : Plan) : Plan :=
  previous.restrict (input.database.headroom previous.limit)

theorem planDoesNotIncreaseLimit (input : Input) (previous : Plan) :
    (plan input previous).limit ≤ previous.limit :=
  previous.restrictDoesNotIncreaseLimit _

theorem databaseBudgetSurvives (input : Input) (previous downstream : Plan)
    (retained : downstream.limit ≤ (plan input previous).limit)
    (fits : input.database.used ≤ input.database.capacity)
    (dispatchInput : DispatchInput) :
    input.database.used + Composition.sent dispatchInput downstream * input.database.queriesPerStart ≤
      input.database.capacity := by
  by_cases zero : input.database.queriesPerStart = 0
  · simpa [zero] using fits
  let spare := input.database.capacity - input.database.used
  have computes : input.database.headroom previous.limit = spare / input.database.queriesPerStart := by
    simp [Database.headroom, zero, spare]
  have limit := Nat.le_trans retained
    (Nat.min_le_right previous.limit (input.database.headroom previous.limit))
  have budget := Nat.le_trans (Composition.sentWithin dispatchInput downstream)
    (Nat.le_trans downstream.demandWithinLimit limit)
  rw [computes] at budget
  dsimp only [spare] at budget
  have sentQueries := Nat.mul_le_mul_right input.database.queriesPerStart budget
  have spareQueries := Nat.div_mul_le_self spare input.database.queriesPerStart
  dsimp only [spare] at spareQueries
  omega

end Reliability.Autoscaling

import Reliability.Composition

namespace Reliability.ResponseControl

open Composition (Plan)

structure Key where
  scope : Nat
  resource : Nat
  deriving DecidableEq

structure Entry where
  key : Key
  version : Nat
  originAt : Nat
  storedAt : Nat

structure NegativeEntry where
  key : Key
  recordedAt : Nat

structure Input where
  hasA : Bool
  hasB : Bool
  wantsC : Bool
  key : Key
  version : Nat
  now : Nat
  ttl : Nat
  maxStaleAge : Nat
  maxRevalidatingAge : Nat
  serveWhileRevalidating : Bool
  maxFallbackAge : Nat
  negativeTtl : Nat
  cached : Option Entry
  fallback : Option Entry
  negative : Option NegativeEntry
  invalidated : Bool
  originResult : Option Entry
  originFailed : Bool
  activeRevalidation : Option Key
  remaining : Nat

def usable (input : Input) (entry : Entry) (maxAge : Nat) : Bool :=
  decide (entry.key = input.key ∧ entry.version = input.version ∧
    entry.originAt ≤ entry.storedAt ∧ entry.storedAt ≤ input.now ∧ input.now ≤ entry.originAt + maxAge)

def freshCache (input : Input) : Bool :=
  input.cached.any (fun entry => usable input entry input.ttl)

def negativeValid (input : Input) : Bool :=
  !input.invalidated && input.negative.any (fun entry =>
    decide (entry.key = input.key ∧ entry.recordedAt ≤ input.now ∧
      input.now ≤ entry.recordedAt + input.negativeTtl))

def coalesces (input : Input) : Bool :=
  decide (input.activeRevalidation = some input.key)

def needsOrigin (input : Input) : Bool :=
  input.wantsC && !freshCache input && !negativeValid input && !coalesces input

def plan (input : Input) (previous : Plan) : Plan :=
  previous.restrict (if needsOrigin input then input.remaining else 0)

inductive CResult where
  | origin (entry : Entry)
  | fresh (entry : Entry)
  | fallback (entry : Entry)
  | stale (entry : Entry)
  | revalidating (entry : Entry)
  | negative
  | absent

def acceptable (input : Input) (entry : Option Entry) (maxAge : Nat) : Option Entry :=
  entry.filter (fun value => usable input value maxAge)

def cResult (input : Input) : CResult :=
  match acceptable input input.originResult input.ttl with
  | some entry => .origin entry
  | none =>
    match acceptable input input.cached input.ttl with
    | some entry => .fresh entry
    | none =>
      if negativeValid input then .negative
      else if input.originFailed then
        match acceptable input input.cached input.maxStaleAge with
        | some entry => .stale entry
        | none => match acceptable input input.fallback input.maxFallbackAge with
          | some entry => .fallback entry
          | none => .absent
      else if input.serveWhileRevalidating && coalesces input then
        match acceptable input input.cached input.maxRevalidatingAge with
        | some entry => .revalidating entry
        | none => .absent
      else .absent

def CResult.current : CResult → Bool
  | .origin _ | .fresh _ => true
  | _ => false

structure Reply where
  optionalData : CResult
  successful : Bool
  complete : Bool

def reply (input : Input) : Reply :=
  let required := input.hasA && input.hasB
  let optionalData := if input.wantsC then cResult input else .absent
  { optionalData, successful := required, complete := required && (!input.wantsC || optionalData.current) }

theorem replyRequiresAB (input : Input) (success : (reply input).successful = true) :
    input.hasA = true ∧ input.hasB = true := by
  simpa [reply] using success

theorem planDoesNotIncreaseLimit (input : Input) (previous : Plan) :
    (plan input previous).limit ≤ previous.limit := previous.restrictDoesNotIncreaseLimit _

theorem planPreservesPreviousResources (input : Input) (previous : Plan) :
    (plan input previous).replicas = previous.replicas ∧
    (plan input previous).primary = previous.primary ∧
    (plan input previous).extraBudget = previous.extraBudget := by
  exact ⟨rfl, rfl, rfl⟩

theorem freshHitSendsZero (input : Input) (previous : Plan)
    (fresh : freshCache input = true) : (plan input previous).limit = 0 := by
  simp [plan, needsOrigin, fresh, Plan.restrict]

theorem sameKeyFlightPreventsAnotherStart (input : Input) (previous : Plan)
    (active : input.activeRevalidation = some input.key) : (plan input previous).limit = 0 := by
  simp [plan, needsOrigin, coalesces, active, Plan.restrict]

theorem independentKeyScopesDoNotCoalesce (input : Input) (key : Key)
    (active : input.activeRevalidation = some key) (other : key ≠ input.key) :
    coalesces input = false := by
  simp [coalesces, active, other]

theorem localTTLsCanServeExpiredOrigin (origin stored now innerTtl outerTtl maxAge : Nat)
    (inner : stored ≤ origin + innerTtl) (outer : now ≤ stored + outerTtl)
    (expired : origin + maxAge < now) :
    stored ≤ origin + innerTtl ∧ now ≤ stored + outerTtl ∧ ¬ now ≤ origin + maxAge :=
  ⟨inner, outer, Nat.not_le_of_gt expired⟩

theorem expirationUsesOrigin (input : Input) (entry : Entry) (maxAge : Nat)
    (expired : entry.originAt + maxAge < input.now) : usable input entry maxAge = false := by
  simp [usable, Nat.not_le_of_gt expired]

theorem staleOrFallbackNeedsFailure (input : Input) (entry : Entry)
    (degraded : cResult input = .stale entry ∨ cResult input = .fallback entry) :
    input.originFailed = true := by
  cases hOrigin : acceptable input input.originResult input.ttl <;>
    cases hCache : acceptable input input.cached input.ttl <;>
    cases hNeg : negativeValid input <;>
    cases hFail : input.originFailed <;>
    cases hFlight : input.serveWhileRevalidating && coalesces input <;>
    cases hValue : acceptable input input.cached input.maxRevalidatingAge <;>
    simp_all [cResult]

theorem negativeInvalidationDisablesCache (input : Input)
    (invalidated : input.invalidated = true) : negativeValid input = false := by
  simp [negativeValid, invalidated]

end Reliability.ResponseControl

import Reliability.System

namespace Reliability.DesignReview

theorem oneObservationCannotChooseBothActions (successes refusals : Nat)
    (choose : RateLimit.Feedback → RateLimit.Action) :
    ¬ (choose (RateLimit.Outcomes.mk successes 0 refusals).statusOnly = .allow ∧
       choose (RateLimit.Outcomes.mk successes refusals 0).statusOnly = .block) :=
  RateLimit.noStatusOnlyDecision successes refusals choose

def totalStarts (inputs : List System.Input) : Nat :=
  (inputs.map System.sent).sum

def totalAllocated (inputs : List System.Input) : Nat :=
  (inputs.map (fun input => input.transport.sharedQuota)).sum

theorem totalStartsWithinAllocations (inputs : List System.Input) :
    totalStarts inputs ≤ totalAllocated inputs := by
  induction inputs with
  | nil => simp [totalStarts, totalAllocated]
  | cons input remaining inductionHypothesis =>
    exact Nat.add_le_add (System.sentWithinSharedQuota input) inductionHypothesis

theorem sharedAllocationsPreserveCapacity (inputs : List System.Input) (used capacity : Nat)
    (allocated : used + totalAllocated inputs ≤ capacity) :
    used + totalStarts inputs ≤ capacity :=
  Nat.le_trans (Nat.add_le_add_left (totalStartsWithinAllocations inputs) used) allocated

theorem independentAllocationsCanExceedCapacity (capacity offeredLeft offeredRight : Nat)
    (leftUsesCapacity : capacity ≤ offeredLeft) (rightHasDemand : 0 < offeredRight)
    (positive : 0 < capacity) :
    min capacity offeredLeft ≤ capacity ∧ min capacity offeredRight ≤ capacity ∧
      capacity < min capacity offeredLeft + min capacity offeredRight := by
  simp [Nat.min_eq_left leftUsesCapacity, Nat.min_le_left, rightHasDemand, positive, Nat.lt_min]

structure ErrorBudget where
  allowed : Nat
  spent : Nat
  reserved : Nat

def ErrorBudget.covers (budget : ErrorBudget) (additional : Nat) : Prop :=
  budget.spent + budget.reserved + additional ≤ budget.allowed

theorem riskEstimateRequiresAnUpperBound (budget : ErrorBudget) (estimate actual : Nat)
    (accepted : budget.covers estimate) (bound : actual ≤ estimate) : budget.covers actual := by
  unfold ErrorBudget.covers at *
  omega

structure Scope where
  resource : Nat
  epoch : Nat
  now : Nat
  maxAge : Nat

structure QuotaSignal where
  resource : Nat
  epoch : Nat
  observedAt : Nat
  remaining : Nat

def QuotaSignal.usable (signal : QuotaSignal) (scope : Scope) : Prop :=
  signal.resource = scope.resource ∧ signal.epoch = scope.epoch ∧
    signal.observedAt ≤ scope.now ∧ scope.now ≤ signal.observedAt + scope.maxAge

instance (signal : QuotaSignal) (scope : Scope) : Decidable (signal.usable scope) := by
  unfold QuotaSignal.usable
  infer_instance

def withObservedQuota (input : System.Input) (signal : QuotaSignal) (scope : Scope) : System.Input :=
  let cap := if signal.usable scope then min input.transport.sharedQuota signal.remaining else 0
  { input with transport := { input.transport with sharedQuota := cap } }

theorem staleQuotaDoesNotAuthorizeSend (input : System.Input) (signal : QuotaSignal) (scope : Scope)
    (stale : ¬ signal.usable scope) :
    System.dispatch (withObservedQuota input signal scope) = input.transport.breaker := by
  apply System.preservesSharedQuota
  simp [withObservedQuota, stale]

theorem validQuotaBoundsDispatch (input : System.Input) (signal : QuotaSignal) (scope : Scope)
    (valid : signal.usable scope) :
    System.sent (withObservedQuota input signal scope) ≤ signal.remaining := by
  have bound := System.sentWithinSharedQuota (withObservedQuota input signal scope)
  have cap : (withObservedQuota input signal scope).transport.sharedQuota =
      min input.transport.sharedQuota signal.remaining := by
    simp [withObservedQuota, valid]
  exact Nat.le_trans (cap ▸ bound) (Nat.min_le_right _ _)

structure Proposal where
  candidate : System.Input
  quotaSignal : QuotaSignal
  scope : Scope
  budget : ErrorBudget
  riskEstimate : Nat

def Proposal.reviewedInput (proposal : Proposal) : System.Input :=
  withObservedQuota proposal.candidate proposal.quotaSignal proposal.scope

structure Approval (proposal : Proposal) : Type where
  reviewed : Bool
  reviewAccepted : reviewed = true
  observationUsable : proposal.quotaSignal.usable proposal.scope
  fitsRiskBudget : proposal.budget.covers proposal.riskEstimate
  respectsQuota : System.sent proposal.reviewedInput ≤ proposal.quotaSignal.remaining
  requiresAB : (System.execute proposal.reviewedInput).reply.successful = true →
    proposal.candidate.response.hasA = true ∧ proposal.candidate.response.hasB = true

def approve (proposal : Proposal) (reviewed : Bool) (accepted : reviewed = true)
    (evidence : proposal.quotaSignal.usable proposal.scope)
    (budget : proposal.budget.covers proposal.riskEstimate) : Approval proposal :=
  { reviewed
    reviewAccepted := accepted
    observationUsable := evidence
    fitsRiskBudget := budget
    respectsQuota := validQuotaBoundsDispatch proposal.candidate proposal.quotaSignal proposal.scope evidence
    requiresAB := System.replyKeepsRequiredServices proposal.reviewedInput }

def applyReviewedProposal (proposal : Proposal) (_approval : Approval proposal) : System.Result :=
  System.execute proposal.reviewedInput

end Reliability.DesignReview

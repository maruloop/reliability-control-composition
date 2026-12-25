from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass

from z3 import BoolRef, CheckSatResult, ExprRef, Not, Solver, sat

from .contracts import expect_solver_result


@dataclass(frozen=True)
class ControllerContract:
    name: str
    assumption: Callable[[Mapping[str, ExprRef]], BoolRef]
    guarantee: Callable[[Mapping[str, ExprRef]], BoolRef]
    safety_constraint: Callable[[Mapping[str, ExprRef]], BoolRef]


@dataclass(frozen=True)
class Composition:
    constraints: tuple[BoolRef, ...] = ()
    contracts: tuple[ControllerContract, ...] = ()
    stages: tuple[str, ...] = ()
    state_values: tuple[tuple[str, ExprRef], ...] = ()

    @property
    def state(self) -> dict[str, ExprRef]:
        return dict(self.state_values)

    def extend(
        self,
        stage: str,
        constraints: Iterable[BoolRef],
        state_updates: Mapping[str, ExprRef],
    ) -> "Composition":
        if not state_updates:
            raise ValueError(f"{stage} must publish at least one updated state value")
        state = self.state
        state.update(state_updates)
        return Composition(
            (*self.constraints, *tuple(constraints)),
            self.contracts,
            (*self.stages, stage),
            tuple(state.items()),
        )

    def add_contract(self, contract: ControllerContract) -> "Composition":
        if any(existing.name == contract.name for existing in self.contracts):
            raise ValueError(f"duplicate controller contract: {contract.name}")
        if not self.state_values:
            raise ValueError("add the first model state before registering a controller contract")
        return Composition(self.constraints, (*self.contracts, contract), self.stages, self.state_values)

    def check_contracts(
        self,
        assumption_violations: Mapping[str, CheckSatResult],
        guarantee_violations: Mapping[str, CheckSatResult],
        safety_violations: Mapping[str, CheckSatResult],
    ) -> None:
        names = {contract.name for contract in self.contracts}
        for label, expected in (
            ("assumption violations", assumption_violations),
            ("guarantee violations", guarantee_violations),
            ("safety violations", safety_violations),
        ):
            if set(expected) != names:
                raise ValueError(f"{label} must cover exactly {sorted(names)}")

        if not self.state_values:
            raise ValueError("the cumulative composition has no state")
        model_name = f"composition through {self.stages[-1]} ({len(self.stages)} stages)"
        solver = Solver()
        solver.add(*self.constraints)
        expect_solver_result(f"{model_name} is satisfiable", solver, (), sat, show_model=False)
        state = self.state
        for contract in self.contracts:
            assumption = contract.assumption(state)
            guarantee = contract.guarantee(state)
            safety = contract.safety_constraint(state)
            assumption_name = f"{contract.name} assumption violation"
            guarantee_name = f"{contract.name} guarantee violation"
            safety_name = f"{contract.name} safety violation"
            print(f"{assumption_name} model is satisfiable: SAT")
            expect_solver_result(assumption_name, solver, (Not(assumption),),
                                 assumption_violations[contract.name])
            expect_solver_result(f"{guarantee_name} contract conditions are satisfiable", solver,
                                 (assumption,), sat, show_model=False)
            expect_solver_result(guarantee_name, solver, (assumption, Not(guarantee)),
                                 guarantee_violations[contract.name])
            print(f"{safety_name} model is satisfiable: SAT")
            expect_solver_result(safety_name, solver, (Not(safety),),
                                 safety_violations[contract.name])

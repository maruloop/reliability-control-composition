from collections.abc import Iterable

from z3 import BoolRef, BoolVal, CheckSatResult, ExprRef, ModelRef, Not, Solver, sat, unknown, unsat


def expect_solver_result(
    name: str,
    solver: Solver,
    constraints: Iterable[BoolRef],
    expected: CheckSatResult | None,
    symbols: Iterable[ExprRef] = (),
    show_model: bool = True,
) -> ModelRef | None:
    solver.push()
    try:
        solver.add(*tuple(constraints))
        actual = solver.check()
        print(f"{name}: {str(actual).upper()}")
        if actual == unknown:
            raise RuntimeError(f"{name}: Z3 returned unknown")
        if expected is not None and actual != expected:
            raise AssertionError(f"{name}: expected {expected}, got {actual}")
        if actual != sat:
            return None

        model = solver.model()
        if not show_model:
            return model
        symbol_list = tuple(symbols)
        if symbol_list:
            for index, symbol in enumerate(symbol_list, start=1):
                label = str(symbol)
                if len(label) > 100 or "\n" in label:
                    label = f"expression[{index}]"
                print(f"  {label} = {model.eval(symbol, model_completion=True)}")
        else:
            print(f"  witness = {model}")
        return model
    finally:
        solver.pop()


def expect_result(
    name: str,
    constraints: Iterable[BoolRef],
    expected: CheckSatResult | None,
    symbols: Iterable[ExprRef] = (),
    show_model: bool = True,
) -> ModelRef | None:
    return expect_solver_result(name, Solver(), constraints, expected, symbols, show_model)


def check_assumption(
    name: str,
    model_constraints: Iterable[BoolRef],
    assumption: BoolRef,
    expected_violation: CheckSatResult,
    symbols: Iterable[ExprRef] = (),
) -> ModelRef | None:
    constraints = tuple(model_constraints)
    expect_result(f"{name} model is satisfiable", constraints, sat, show_model=False)
    return expect_result(
        name,
        (*constraints, Not(assumption)),
        expected_violation,
        symbols,
    )


def check_counterexample(
    name: str,
    model_constraints: Iterable[BoolRef],
    hazard: BoolRef,
    expected: CheckSatResult = sat,
    symbols: Iterable[ExprRef] = (),
) -> ModelRef | None:
    constraints = tuple(model_constraints)
    expect_result(f"{name} model is satisfiable", constraints, sat, show_model=False)
    return expect_result(name, (*constraints, hazard), expected, symbols)


def check_guarantee(
    name: str,
    model_constraints: Iterable[BoolRef],
    assumption: BoolRef,
    guarantee: BoolRef,
    expected_violation: CheckSatResult = unsat,
    symbols: Iterable[ExprRef] = (),
) -> ModelRef | None:
    contract_conditions = (*tuple(model_constraints), assumption)
    expect_result(
        f"{name} contract conditions are satisfiable",
        contract_conditions,
        sat,
        show_model=False,
    )
    return expect_result(
        name,
        (*contract_conditions, Not(guarantee)),
        expected_violation,
        symbols,
    )


def check_safety(
    name: str,
    model_constraints: Iterable[BoolRef],
    safety_constraint: BoolRef,
    expected_violation: CheckSatResult = unsat,
    symbols: Iterable[ExprRef] = (),
) -> ModelRef | None:
    constraints = tuple(model_constraints)
    expect_result(f"{name} model is satisfiable", constraints, sat, show_model=False)
    return expect_result(name, (*constraints, Not(safety_constraint)), expected_violation, symbols)


def check_invariant_base(
    name: str,
    initial_constraints: Iterable[BoolRef],
    invariant: BoolRef,
    symbols: Iterable[ExprRef] = (),
) -> ModelRef | None:
    return check_guarantee(name, initial_constraints, BoolVal(True), invariant, symbols=symbols)


def check_invariant_step(
    name: str,
    transition_constraints: Iterable[BoolRef],
    invariant: BoolRef,
    next_invariant: BoolRef,
    symbols: Iterable[ExprRef] = (),
) -> ModelRef | None:
    return check_guarantee(name, transition_constraints, invariant, next_invariant, symbols=symbols)

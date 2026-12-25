from z3 import ArithRef, BoolRef, If


def delivered_demand(demand: ArithRef, controller_allows: BoolRef) -> ArithRef:
    return If(controller_allows, demand, 0)


def total_capacity(replicas: ArithRef, capacity_per_replica: ArithRef) -> ArithRef:
    return replicas * capacity_per_replica


def admitted_requests(offered: ArithRef, budget: ArithRef) -> ArithRef:
    return If(offered <= budget, offered, budget)


def total_attempts(initial_requests: ArithRef, retries: ArithRef) -> ArithRef:
    return initial_requests + retries

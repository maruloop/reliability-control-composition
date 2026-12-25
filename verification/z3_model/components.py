from collections.abc import Mapping

from z3 import ArithRef, BoolRef, ExprRef, If


def delivered_demand(demand: ArithRef, controller_allows: BoolRef) -> ArithRef:
    return If(controller_allows, demand, 0)


def total_capacity(replicas: ArithRef, capacity_per_replica: ArithRef) -> ArithRef:
    return replicas * capacity_per_replica


def admitted_requests(offered: ArithRef, budget: ArithRef) -> ArithRef:
    return If(offered <= budget, offered, budget)


def total_attempts(initial_requests: ArithRef, retries: ArithRef) -> ArithRef:
    return initial_requests + retries


def priority_headroom(
    state: Mapping[str, ExprRef],
    critical_admitted: ArithRef,
    normal_admitted: ArithRef,
    critical: BoolRef,
) -> ArithRef:
    critical_used = state["priority_critical_used"] + critical_admitted
    normal_used = state["priority_normal_used"] + normal_admitted
    critical_reserved = If(state["priority_critical_min"] > critical_used,
                           state["priority_critical_min"] - critical_used, 0)
    normal_reserved = If(state["priority_normal_min"] > normal_used,
                         state["priority_normal_min"] - normal_used, 0)
    other_reserved = If(critical, normal_reserved, critical_reserved)
    free = state["priority_capacity"] - critical_used - normal_used - other_reserved
    return If(free > 0, free, 0)

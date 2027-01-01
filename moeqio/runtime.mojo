"""Scope-bound tasks and monotonic deadlines."""
from .task_scope import task_scope, ChildHandle, ScopeSignal, TrackedSpawn
from std.ffi import external_call


def monotonic_ns() -> Int:
    """Read the runtime clock for comparison with absolute task deadlines.

    Returns:
        Monotonic nanoseconds, unrelated to the wall clock.
    """
    return external_call["ms_monotonic_ns", Int]()

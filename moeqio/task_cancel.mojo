"""Explicit cooperative cancellation of a live task scope, without joining."""
from std.ffi import external_call
from moeqio.task_scope import _Tasks


def request_scope_cancel(tasks: _Tasks) raises -> Bool:
    """Return True on the first request, False if already cancelled.

    Validate the issuing scope on this executor before touching its state.
    Prevents future admissions and wakes parked children; it does not run
    cleanup, preempt workers, or record a child failure. Scope exit still joins.

    Args:
        tasks: Tasks (_Tasks).

    Returns:
        The Bool result of `request_scope_cancel`.

    Raises:
        Reported failures include: invalid cancellation scope.
    """
    if not tasks._active():
        raise Error("invalid cancellation scope")
    if external_call["ms_cancelled", Int]():
        return False
    external_call["ms_cancel", NoneType]()
    return True

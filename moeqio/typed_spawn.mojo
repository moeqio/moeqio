"""Transfer a movable argument to a top-level, raising task worker."""

from std.memory import Layout, alloc
from .task_scope import _Tasks, task_fail_with_text


def _unbox[Arg: Movable](ptr: Pointer[Arg, MutUntrackedOrigin]) -> Arg:
    var value = ptr.unsafe_take_pointee()
    ptr.unsafe_free()
    return value^


def _invoke[
    Arg: Movable, worker: def(var Arg) raises thin -> None
](addr: Int) abi("C"):
    var ptr = Pointer[Arg, MutUntrackedOrigin](unsafe_from_address=addr)
    try:
        worker(_unbox[Arg](ptr))
    except e:
        task_fail_with_text(String(e))


def spawn[
    Arg: Movable, worker: def(var Arg) raises thin -> None
](tasks: _Tasks, var argument: Arg) -> Optional[Arg]:
    """Return None on enqueue, or the original argument if spawn rejects it.

    Call as `spawn[Parcel, deliver](tasks, parcel^)` with an owning worker
    `def deliver(var parcel: Parcel) raises`. On rejection, use `.take()`
    to recover the argument, or drop the result to destroy it.

    Parameters:
        Arg: Arg (Movable).
        worker: Callback to run on the submitted argument.

    Args:
        tasks: Tasks (_Tasks).
        argument: Value passed to the callback transferred to the callee.

    Returns:
        The Optional[Arg] result of `spawn`.
    """
    var ptr = alloc(Layout[Arg].single()).unsafe_leak()
    ptr.unsafe_write(argument^)
    try:
        tasks.spawn(_invoke[Arg, worker], Int(ptr))
    except:
        # Rejection guarantees the callback was neither invoked nor retained.
        return Optional(_unbox[Arg](ptr))
    return None

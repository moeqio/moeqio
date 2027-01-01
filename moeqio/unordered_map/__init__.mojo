"""Demand-bounded streaming map on one cooperative executor."""
from moeqio.completion_queue import Completion, completion_scope


def unordered_map[
    S: Movable & Deinitable, A: Movable & Deinitable, R: Movable & Deinitable
](
    window: Int,
    mut state: S,
    pull: def(mut S) raises thin -> Optional[A],
    worker: def(var A) raises thin -> R,
    emit: def(mut S, var Completion[R]) raises thin -> None,
) raises:
    """Emit in publication order; a successful emit releases one input slot.

    Parameters:
        S: S (Movable & Deinitable).
        A: A (Movable & Deinitable).
        R: R (Movable & Deinitable).

    Args:
        window: Window (Int).
        state: State (S).
        pull: Pull (def(mut S) raises thin -> Optional[A]).
        worker: Callback to run on the submitted argument.
        emit: Emit (def(mut S, var Completion[R]) raises thin -> None).

    Raises:
        Reported failures include: map task rejected.
    """
    with completion_scope[R](window) as jobs:
        var pending = 0
        var next_id = 0
        var eof = False
        while True:
            while not eof and pending < window:
                var item = pull(state)
                if not item:
                    eof = True
                    break
                if jobs.spawn(next_id, worker, item.take()):
                    raise Error("map task rejected")
                next_id += 1
                pending += 1
            if pending == 0:
                return
            emit(state, jobs.take_next())
            pending -= 1

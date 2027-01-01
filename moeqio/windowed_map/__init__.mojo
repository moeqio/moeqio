"""Streaming ordered map on the root of a private cooperative task scope."""
from moeqio.task_result import ResultTicket, spawn_result
from moeqio.task_scope import task_scope


def windowed_map[
    S: Movable & Deinitable, A: Movable & Deinitable, R: Movable & Deinitable
](
    window: Int,
    mut state: S,
    pull: def(mut S) raises thin -> Optional[A],
    worker: def(var A) raises thin -> R,
    emit: def(mut S, var R) raises thin -> None,
) raises:
    """Pull until None; emit each mapped value before reusing its window slot.

    Parameters:
        S: S (Movable & Deinitable).
        A: A (Movable & Deinitable).
        R: R (Movable & Deinitable).

    Args:
        window: Window (Int).
        state: State (S).
        pull: Pull (def(mut S) raises thin -> Optional[A]).
        worker: Callback to run on the submitted argument.
        emit: Emit (def(mut S, var R) raises thin -> None).

    Raises:
        Reported failures include: window must be positive; map task rejected.
    """
    if window <= 0:
        raise Error("window must be positive")
    with task_scope(window) as tasks:
        var slots = List[ResultTicket[R]]()
        var head = 0
        var pending = 0
        var ended = False
        while True:
            while not ended and pending < window:
                var item = pull(state)
                if not item:
                    ended = True
                    break
                var started = spawn_result(tasks, worker, item.take())
                if not started.handle:
                    raise Error("map task rejected")
                if len(slots) < window:
                    slots.append(started.handle.take())
                else:
                    # Exactly one vacancy, immediately behind the oldest ticket.
                    slots[
                        head - 1 if head > 0 else window - 1
                    ] = started.handle.take()
                pending += 1
            if pending == 0:
                break
            emit(state, slots[head].take())
            head = (head + 1) % len(slots)
            pending -= 1

"""Task group results: gather."""

from moeqio.task_result import ResultTicket


def gather[
    R: Movable & Deinitable
](var pending: List[ResultTicket[R]]) raises -> List[R]:
    """Consume these tickets in list order. Return all values or raise; never join the scope.

    Parameters:
        R: R (Movable & Deinitable).

    Args:
        pending: Pending (List[ResultTicket[R]]) transferred to the callee.

    Returns:
        The List[R] result of `gather`.

    Raises:
        Propagates errors from the underlying task group results operations.
    """
    var values = List[R]()
    for i in range(len(pending)):
        values.append(pending[i].take())
    return values^

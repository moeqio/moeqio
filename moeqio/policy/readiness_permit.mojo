"""Readiness permit: Execution, Reservation, Admission."""

from std.memory import ArcPointer
from std.os import abort
from moeqio.policy.admission import AdmissionPolicy, ExecutionTickets


@fieldwise_init
struct Execution(Movable):
    """Holds capacity after dispatch. Timeout and destruction do not release it.
    """

    var _policy: ArcPointer[AdmissionPolicy]
    var _tickets: ExecutionTickets

    def mark_timeout(self, now: Int) -> Bool:
        """Mark timeout for Execution.

        Args:
            now: Now (Int).

        Returns:
            The Bool result of `mark_timeout`.
        """
        return self._policy[].mark_timeout(self._tickets.caller, now=now)

    def confirm_exit(var self):
        """Release capacity only after the owner has observed work exit."""
        if not self._policy[].confirm_exit(self._tickets.owner):
            abort("invalid execution")


@fieldwise_init
struct Reservation(Movable):
    """Refund capacity on drop unless consumed by begin_dispatch."""

    var _policy: ArcPointer[AdmissionPolicy]
    var _pending: Optional[ExecutionTickets]

    def __deinit__(deinit self):
        """Deinit for Reservation."""
        if self._pending:
            if not self._policy[].confirm_exit(self._pending.value().owner):
                abort("invalid unused reservation")

    def begin_dispatch(var self) -> Execution:
        """Begin dispatch for Reservation.

        Returns:
            The Execution result of `begin_dispatch`.
        """
        return Execution(self._policy.copy(), self._pending.take())


struct Admission(Movable):
    """Nonblocking admission gate for callers on a single executor."""

    var _policy: ArcPointer[AdmissionPolicy]

    def __init__(out self, limit: Int) raises:
        """Initialize Admission using the supplied configuration.

        Args:
            limit: Upper bound for the operation.

        Raises:
            Propagates errors from the underlying readiness permit operations.
        """
        self._policy = ArcPointer(AdmissionPolicy(limit))

    def try_reserve(self, deadline: Int) -> Optional[Reservation]:
        """Try reserve for Admission.

        Args:
            deadline: Deadline (Int).

        Returns:
            The Optional[Reservation] result of `try_reserve`.
        """
        var grant = self._policy[].try_acquire(deadline=deadline)
        if not grant:
            return None
        return Reservation(self._policy.copy(), grant^)

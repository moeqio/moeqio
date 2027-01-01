"""Single-owner, offline execution admission policy."""

from std.memory import ArcPointer


@fieldwise_init
struct CallerTicket(Copyable):
    """Caller ticket with _instance, _slot, _generation."""

    var _instance: ArcPointer[UInt8]
    var _slot: Int
    var _generation: UInt64


@fieldwise_init
struct OwnerTicket(Copyable):
    """Owner ticket with _instance, _slot, _generation."""

    var _instance: ArcPointer[UInt8]
    var _slot: Int
    var _generation: UInt64


@fieldwise_init
struct ExecutionTickets(Movable):
    """Execution tickets with caller, owner."""

    var caller: CallerTicket
    """Caller for ExecutionTickets."""
    var owner: OwnerTicket
    """Owner for ExecutionTickets."""


@fieldwise_init
struct _Execution(ImplicitlyCopyable):
    var generation: UInt64
    var deadline: Int
    var timed_out: Bool


struct AdmissionPolicy(Movable):
    """Admission policy with _instance, _slots, _next_generation."""

    # Tickets pin the identity allocation, not the policy or its executions.
    # Its address cannot be reused while any old ticket can still be presented.
    var _instance: ArcPointer[UInt8]
    var _slots: List[Optional[_Execution]]
    var _next_generation: UInt64

    def __init__(out self, limit: Int, *, allow_zero: Bool = False) raises:
        """With allow_zero, zero denotes a permanently disabled execution lane.

        Args:
            limit: Upper bound for the operation.
            allow_zero: Allow zero (Bool). Defaults to False.

        Raises:
            Reported failures include: admission limit must be positive.
        """
        if limit < 0 or (limit == 0 and not allow_zero):
            raise Error("admission limit must be positive")
        self._instance = ArcPointer(UInt8(0))
        self._slots = List[Optional[_Execution]](capacity=limit)
        for _ in range(limit):
            self._slots.append(None)
        self._next_generation = 1

    def try_acquire(mut self, *, deadline: Int) -> Optional[ExecutionTickets]:
        """Try acquire for AdmissionPolicy.

        Args:
            deadline: Deadline (Int).

        Returns:
            The Optional[ExecutionTickets] result of `try_acquire`.
        """
        # Fail closed rather than wrap and revive a stale ticket.
        if self._next_generation == UInt64.max:
            return None
        for slot in range(len(self._slots)):
            if not self._slots[slot]:
                var generation = self._next_generation
                self._next_generation += 1
                self._slots[slot] = _Execution(generation, deadline, False)
                return ExecutionTickets(
                    CallerTicket(self._instance.copy(), slot, generation),
                    OwnerTicket(self._instance.copy(), slot, generation),
                )
        return None

    def _matches(
        self, instance: ArcPointer[UInt8], slot: Int, generation: UInt64
    ) -> Bool:
        return (
            Pointer(to=instance[]) == Pointer(to=self._instance[])
            and 0 <= slot < len(self._slots)
            and Bool(self._slots[slot])
            and self._slots[slot].value().generation == generation
        )

    def mark_timeout(mut self, ticket: CallerTicket, *, now: Int) -> Bool:
        """Mark timeout for AdmissionPolicy.

        Args:
            ticket: Ticket (CallerTicket).
            now: Now (Int).

        Returns:
            The Bool result of `mark_timeout`.
        """
        var slot = ticket._slot
        if not self._matches(ticket._instance, slot, ticket._generation):
            return False
        ref execution = self._slots[slot].value()
        if execution.timed_out or now < execution.deadline:
            return False
        self._slots[slot] = _Execution(
            execution.generation, execution.deadline, True
        )
        return True

    def confirm_exit(mut self, ticket: OwnerTicket) -> Bool:
        """Confirm exit for AdmissionPolicy.

        Args:
            ticket: Ticket (OwnerTicket).

        Returns:
            The Bool result of `confirm_exit`.
        """
        var slot = ticket._slot
        if not self._matches(ticket._instance, slot, ticket._generation):
            return False
        self._slots[slot] = None
        return True

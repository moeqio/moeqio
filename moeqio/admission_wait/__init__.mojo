"""Waitable admission for one cooperative task_scope executor (no FIFO guarantee)."""
from std.ffi import external_call
from std.atomic import Atomic
from std.memory import ArcPointer
from moeqio.policy.admission import (
    AdmissionPolicy,
    CallerTicket,
    ExecutionTickets,
    OwnerTicket,
)


struct AdmissionRequest(Copyable):
    """One acquisition attempt; copies share withdrawal on the same executor."""

    comptime _fresh = 0
    comptime _waiting = 1
    comptime _finished = 2
    var _phase: ArcPointer[Atomic[Int64]]

    def __init__(out self):
        """Initialize AdmissionRequest using the supplied configuration."""
        self._phase = ArcPointer(Atomic[Int64](Self._fresh))

    def withdraw(self) -> Bool:
        """Reject a fresh or pending request, never return execution capacity.

        Returns:
            The Bool result of `withdraw`.
        """
        var phase = self._phase[].load()
        if phase == Self._finished:
            return False
        self._phase[].store(Self._finished)
        if phase == Self._waiting:
            external_call["ms_notify", NoneType]()
        return True


struct WaitAdmission(Movable):
    """Wait admission with _closed, _policy, _waiting."""

    var _closed: Atomic[Int64]
    var _policy: AdmissionPolicy
    # The suspended child publishes this count across an external stack switch.
    # Atomic accesses keep that publication observable in optimized builds.
    var _waiting: Atomic[Int64]

    def __init__(out self, limit: Int, *, allow_zero: Bool = False) raises:
        """At opt-in zero capacity, waiters park until withdrawn or cancelled.

        Args:
            limit: Upper bound for the operation.
            allow_zero: Allow zero (Bool). Defaults to False.

        Raises:
            Propagates errors from the underlying admission wait operations.
        """
        self._closed = Atomic[Int64](0)
        self._policy = AdmissionPolicy(limit, allow_zero=allow_zero)
        self._waiting = Atomic[Int64](0)

    def waiting(self) -> Int:
        """Waiting for WaitAdmission.

        Returns:
            The Int result of `waiting`.
        """
        return Int(self._waiting.load())

    def try_acquire(mut self, *, deadline: Int) -> Optional[ExecutionTickets]:
        """Try acquire for WaitAdmission.

        Args:
            deadline: Deadline (Int).

        Returns:
            The Optional[ExecutionTickets] result of `try_acquire`.
        """
        if self._closed.load():
            return None
        return self._policy.try_acquire(deadline=deadline)

    def close_admission(mut self):
        """Stop new grants and wake pending children. Existing owners still confirm exit.
        """
        if not self._closed.load():
            self._closed.store(1)
            if self.waiting():
                external_call["ms_notify", NoneType]()

    def acquire_wait(mut self, *, deadline: Int) -> Optional[ExecutionTickets]:
        """Child only. Deadline belongs to the execution, not to this wait.

        Keep the adapter at a stable address until all waiters have joined.
        A broadcast is a hint, never a reservation. Cancellation returns None.

        Args:
            deadline: Deadline (Int).

        Returns:
            The Optional[ExecutionTickets] result of `acquire_wait`.
        """
        return self._acquire(None, deadline)

    def acquire_wait(
        mut self, request: AdmissionRequest, *, deadline: Int
    ) -> Optional[ExecutionTickets]:
        """Acquire wait for WaitAdmission.

        Args:
            request: Request (AdmissionRequest).
            deadline: Deadline (Int).

        Returns:
            The Optional[ExecutionTickets] result of `acquire_wait`.
        """
        if request._phase[].load() != AdmissionRequest._fresh:
            return None
        request._phase[].store(AdmissionRequest._waiting)
        var grant = self._acquire(Optional(request.copy()), deadline)
        request._phase[].store(AdmissionRequest._finished)
        return grant^

    def _acquire(
        mut self, request: Optional[AdmissionRequest], deadline: Int
    ) -> Optional[ExecutionTickets]:
        while (
            not self._closed.load() and not external_call["ms_cancelled", Int]()
        ):
            if (
                request
                and request.value()._phase[].load() != AdmissionRequest._waiting
            ):
                break
            var grant = self.try_acquire(deadline=deadline)
            if grant:
                return grant^
            # No scheduling point between refusal, registration and park.
            _ = self._waiting.fetch_add(1)
            var notified = external_call["ms_park", Int]()
            _ = self._waiting.fetch_sub(1)
            if not notified:
                break
        return None

    def mark_timeout(mut self, ticket: CallerTicket, *, now: Int) -> Bool:
        """Mark timeout for WaitAdmission.

        Args:
            ticket: Ticket (CallerTicket).
            now: Now (Int).

        Returns:
            The Bool result of `mark_timeout`.
        """
        return self._policy.mark_timeout(ticket, now=now)

    def confirm_exit(mut self, ticket: OwnerTicket) -> Bool:
        """Confirm exit for WaitAdmission.

        Args:
            ticket: Ticket (OwnerTicket).

        Returns:
            The Bool result of `confirm_exit`.
        """
        if not self._policy.confirm_exit(ticket):
            return False
        if self.waiting():
            external_call["ms_notify", NoneType]()
        return True

"""Bounded FIFO of caller-owned job IDs, separate from running slots."""

from .admission import (
    AdmissionPolicy,
    CallerTicket,
    ExecutionTickets,
    OwnerTicket,
)


@fieldwise_init
struct StartedJob(Movable):
    """Started job with job, tickets."""

    var job: Int
    """Job for StartedJob."""
    var tickets: ExecutionTickets
    """Tickets for StartedJob."""


struct FifoExitDispatch(Movable):
    """Fifo exit dispatch with _running, _jobs, _read, _write, _count."""

    var _running: AdmissionPolicy
    var _jobs: List[Int]
    var _read: Int
    var _write: Int
    var _count: Int

    def __init__(out self, *, slots: Int, waiting: Int) raises:
        """Initialize FifoExitDispatch using the supplied configuration.

        Args:
            slots: Slots (Int).
            waiting: Waiting (Int).

        Raises:
            Reported failures include: waiting limit must be positive.
        """
        if waiting <= 0:
            raise Error("waiting limit must be positive")
        self._running = AdmissionPolicy(slots)
        self._jobs = List[Int](length=waiting, fill=0)
        self._read = 0
        self._write = 0
        self._count = 0

    def enqueue(mut self, job: Int) -> Bool:
        """Enqueue for FifoExitDispatch.

        Args:
            job: Job (Int).

        Returns:
            The Bool result of `enqueue`.
        """
        if self._count == len(self._jobs):
            return False
        self._jobs[self._write] = job
        self._write = (self._write + 1) % len(self._jobs)
        self._count += 1
        return True

    def try_start(mut self, *, deadline: Int) -> Optional[StartedJob]:
        """Reserve the execution slot before removing the oldest pending ID.

        Args:
            deadline: Deadline (Int).

        Returns:
            The Optional[StartedJob] result of `try_start`.
        """
        if not self._count:
            return None
        var tickets = self._running.try_acquire(deadline=deadline)
        if not tickets:
            return None
        var job = self._jobs[self._read]
        self._read = (self._read + 1) % len(self._jobs)
        self._count -= 1
        return StartedJob(job, tickets.take())

    def mark_timeout(mut self, ticket: CallerTicket, *, now: Int) -> Bool:
        """Mark timeout for FifoExitDispatch.

        Args:
            ticket: Ticket (CallerTicket).
            now: Now (Int).

        Returns:
            The Bool result of `mark_timeout`.
        """
        return self._running.mark_timeout(ticket, now=now)

    def confirm_exit(mut self, ticket: OwnerTicket) -> Bool:
        """Confirm exit for FifoExitDispatch.

        Args:
            ticket: Ticket (OwnerTicket).

        Returns:
            The Bool result of `confirm_exit`.
        """
        return self._running.confirm_exit(ticket)

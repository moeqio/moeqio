"""Channel fifo: CancelSend, FifoSender."""

from std.ffi import external_call
from moeqio.bounded_queue import BoundedQueue, SendStatus
from moeqio.channel_wait import WaitResult, WaitStatus


struct CancelSend:
    """One-shot cancellation cell. Keep its address stable until send returns.
    """

    var requested: Bool
    """Requested for CancelSend."""

    def __init__(out self):
        """Initialize CancelSend using the supplied configuration."""
        self.requested = False

    def cancel(mut self):
        """Cancel for CancelSend."""
        self.requested = True
        external_call["ms_notify", NoneType]()


@fieldwise_init
struct FifoSender[T: Movable & Deinitable]:
    """Opt-in sender admission in registration order on one cooperative executor.

    All competing senders must use the same queue and initially empty line,
    kept alive at stable addresses by the caller. Use a distinct cancellation
    cell for each active send. Receive and close via WaitChannel for wakeups.
    Only buffered items are capacity-bounded; the line grows with contention.
    Direct sends bypass admission. No receiver fairness or latency guarantee.

    Parameters:
        T: Element type.
    """

    var queue: Pointer[BoundedQueue[Self.T], MutUntrackedOrigin]
    """Queue for FifoSender."""
    var line: Pointer[List[Int], MutUntrackedOrigin]
    """Line for FifoSender."""

    def send(
        self, var value: Self.T, stop: Pointer[CancelSend, MutUntrackedOrigin]
    ) -> WaitResult[Self.T]:
        """Send for FifoSender.

        Args:
            value: Value (Self.T) transferred to the callee.
            stop: Stop (Pointer[CancelSend, MutUntrackedOrigin]).

        Returns:
            The WaitResult[Self.T] result of `send`.
        """
        # One stable cancellation cell per in-flight call.
        var key = Int(stop)
        self.line[].append(key)
        var status = WaitStatus.cancelled
        while not stop[].requested and not external_call["ms_cancelled", Int]():
            if self.line[][0] == key:
                var r = self.queue[].try_send(value^)
                if r.status == SendStatus.sent:
                    _ = self.line[].pop(0)
                    external_call["ms_notify", NoneType]()
                    return WaitResult[Self.T](WaitStatus.committed, None)
                value = r.value.take()
                if r.status == SendStatus.closed:
                    status = WaitStatus.closed
                    break
            if not external_call["ms_park", Int]():
                break
        for i in range(len(self.line[])):
            if self.line[][i] == key:
                _ = self.line[].pop(i)
                break
        external_call["ms_notify", NoneType]()
        return WaitResult[Self.T](status, Optional(value^))

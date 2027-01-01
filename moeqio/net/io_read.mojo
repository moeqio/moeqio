"""One deadline-bounded read for a task_scope child (Linux)."""
from std.ffi import external_call
from .loop_client import loop_deadline_ms


@fieldwise_init
struct ReadOutcome(Copyable, Movable):
    """Read outcome with kind, count."""

    comptime DATA = 0
    """Data for ReadOutcome."""
    comptime EOF = 1
    """Eof for ReadOutcome."""
    comptime DEADLINE = 2
    """Deadline for ReadOutcome."""
    comptime CANCELLED = 3
    """Cancelled for ReadOutcome."""
    comptime FAILED = 4
    """Failed for ReadOutcome."""

    var kind: Int
    """Kind for ReadOutcome."""
    var count: Int  # Valid prefix length; zero unless DATA.
    """Valid prefix length; zero unless DATA."""


def read_some_until[
    o: MutOrigin
](fd: Int, dst: Span[UInt8, o], deadline_ns: Int) -> ReadOutcome:
    """Borrow a connected nonblocking fd and nonempty writable span until return.

    Do not close/reuse the fd during the call. A late read may consume bytes
    from the socket but delivers no prefix. Only a parked wait is cancellable.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        fd: Fd (Int).
        dst: Dst (Span[UInt8, o]).
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The ReadOutcome result of `read_some_until`.
    """
    if not len(dst):
        return ReadOutcome(ReadOutcome.FAILED, 0)
    try:
        while loop_deadline_ms(0) < deadline_ns:
            var n = external_call["net_read", Int](
                fd, dst.unsafe_ptr(), len(dst)
            )
            if n >= 0:
                if loop_deadline_ms(0) >= deadline_ns:
                    break
                return ReadOutcome(
                    ReadOutcome.DATA if n else ReadOutcome.EOF, n
                )
            if n != -2:
                return ReadOutcome(ReadOutcome.FAILED, 0)
            var ready = external_call["ms_wait_fd_until", Int](
                fd, 0, deadline_ns
            )
            if ready == -2:
                break
            if ready == 0:
                return ReadOutcome(ReadOutcome.CANCELLED, 0)
            if ready != 1:
                return ReadOutcome(ReadOutcome.FAILED, 0)
    except:
        return ReadOutcome(ReadOutcome.FAILED, 0)
    return ReadOutcome(ReadOutcome.DEADLINE, 0)

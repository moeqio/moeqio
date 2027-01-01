"""One deadline-bounded write for a task_scope child (Linux)."""
from std.ffi import external_call
from .loop_client import loop_deadline_ms


@fieldwise_init
struct WriteOutcome(Copyable, Movable):
    """Write outcome with kind, count."""

    comptime PROGRESS = 1
    """Progress for WriteOutcome."""
    comptime DEADLINE = 2
    """Deadline for WriteOutcome."""
    comptime CANCELLED = 3
    """Cancelled for WriteOutcome."""
    comptime FAILED = 4
    """Failed for WriteOutcome."""

    var kind: Int
    """Kind for WriteOutcome."""
    var count: Int  # Valid prefix length; zero unless PROGRESS.
    """Valid prefix length; zero unless PROGRESS."""


def write_some_until[
    o: Origin
](fd: Int, src: Span[UInt8, o], deadline_ns: Int) -> WriteOutcome:
    """Borrow a connected nonblocking fd and nonempty source span until return.

    Do not close/reuse the fd during the call. The deadline bounds waits and starting a send.
    Always report accepted bytes, even on late return; never replay them. Only a parked wait is cancellable.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        fd: Fd (Int).
        src: Src (Span[UInt8, o]).
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The WriteOutcome result of `write_some_until`.
    """
    if not len(src):
        return WriteOutcome(WriteOutcome.FAILED, 0)
    try:
        while loop_deadline_ms(0) < deadline_ns:
            var n = external_call["net_write", Int](
                fd, src.unsafe_ptr(), len(src)
            )
            if n > 0:
                return WriteOutcome(WriteOutcome.PROGRESS, n)
            if n != -2:
                return WriteOutcome(WriteOutcome.FAILED, 0)
            var ready = external_call["ms_wait_fd_until", Int](
                fd, 1, deadline_ns
            )
            if ready == -2:
                break
            if ready == 0:
                return WriteOutcome(WriteOutcome.CANCELLED, 0)
            if ready != 1:
                return WriteOutcome(WriteOutcome.FAILED, 0)
    except:
        return WriteOutcome(WriteOutcome.FAILED, 0)
    return WriteOutcome(WriteOutcome.DEADLINE, 0)

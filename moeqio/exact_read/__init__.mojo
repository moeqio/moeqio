"""Fixed-size reads on a borrowed Linux nonblocking stream."""
from moeqio.net.io_read import ReadOutcome, read_some_until


@fieldwise_init
struct ExactReadOutcome(Copyable, Movable):
    """Exact read outcome with kind, count."""

    comptime COMPLETE = 0
    """Complete for ExactReadOutcome."""
    comptime SHORT_EOF = 1
    """Short eof for ExactReadOutcome."""
    comptime DEADLINE = 2
    """Deadline for ExactReadOutcome."""
    comptime CANCELLED = 3
    """Cancelled for ExactReadOutcome."""
    comptime FAILED = 4
    """Failed for ExactReadOutcome."""

    var kind: Int
    """Kind for ExactReadOutcome."""
    var count: Int  # Valid prefix length for every outcome.
    """Valid prefix length for every outcome."""


def read_exact_until[
    o: MutOrigin
](fd: Int, dst: Span[UInt8, o], deadline_ns: Int) -> ExactReadOutcome:
    """Fill dst under one absolute monotonic deadline; empty dst needs no I/O.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        fd: Fd (Int).
        dst: Dst (Span[UInt8, o]).
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The ExactReadOutcome result of `read_exact_until`.
    """
    var count = 0
    while count < len(dst):
        var part = read_some_until(fd, dst[count:], deadline_ns)
        if part.kind == ReadOutcome.DATA:
            count += part.count
            continue
        if part.kind == ReadOutcome.EOF:
            return ExactReadOutcome(ExactReadOutcome.SHORT_EOF, count)
        if part.kind == ReadOutcome.DEADLINE:
            return ExactReadOutcome(ExactReadOutcome.DEADLINE, count)
        if part.kind == ReadOutcome.CANCELLED:
            return ExactReadOutcome(ExactReadOutcome.CANCELLED, count)
        return ExactReadOutcome(ExactReadOutcome.FAILED, count)
    return ExactReadOutcome(ExactReadOutcome.COMPLETE, count)

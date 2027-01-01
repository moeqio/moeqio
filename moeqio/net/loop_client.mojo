"""Linux IPv4 loopback TCP; use from a task_scope child."""
from std.ffi import c_int, external_call


@fieldwise_init
struct _Timespec(Movable):
    var seconds: Int
    var nanos: Int


def loop_deadline_ms(budget_ms: Int) raises -> Int:
    """Return an absolute CLOCK_MONOTONIC nanosecond deadline (Linux LP64).

    Args:
        budget_ms: Budget ms (Int).

    Returns:
        The Int result of `loop_deadline_ms`.

    Raises:
        Reported failures include: monotonic clock failed; budget out of range.
    """
    var ts = _Timespec(0, 0)
    if external_call["clock_gettime", c_int](c_int(1), Pointer(to=ts)) != 0:
        raise Error("monotonic clock failed")
    var now = ts.seconds * 1_000_000_000 + ts.nanos
    if budget_ms < 0 or budget_ms > (Int.max - now) // 1_000_000:
        raise Error("budget out of range")
    return now + budget_ms * 1_000_000


def connect_loopback_until(port: Int, deadline_ns: Int) raises -> Int:
    """Transfer one nonblocking fd on success. Close with close_loopback().

    EINPROGRESS yields to the task scheduler; immediate success does not.
    Both paths check the absolute deadline before transferring ownership.
    No fd is transferred on timeout, cancellation, or other failure.

    Args:
        port: Port (Int).
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The Int result of `connect_loopback_until`.

    Raises:
        Reported failures include: loopback connect timed out; loopback connect cancelled.
    """
    var fd = external_call["loop_connect_until", Int](port, deadline_ns)
    if fd == -110:
        raise Error("loopback connect timed out")
    if fd == -125:
        raise Error("loopback connect cancelled")
    if fd < 0:
        raise Error(String("loopback connect failed (errno ", -fd, ")"))
    return fd


def close_loopback(fd: Int):
    """Close loopback for loop client.

    Args:
        fd: Fd (Int).
    """
    external_call["net_close", NoneType](fd)

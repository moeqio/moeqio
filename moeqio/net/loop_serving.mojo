"""Connection lifetime and nonblocking byte I/O for the two loopback examples."""
from std.ffi import c_int, external_call
from std.memory import ArcPointer
from .io_write import WriteOutcome, write_some_until
from moeqio.http_wire import RequestDecoder, WireRequest
from moeqio.task_scope import task_scope


def mark(label: String, number: Int):
    """Mark for loop serving.

    Args:
        label: Label (String).
        number: Number (Int).
    """
    var line = String(label, " ", number, "\n")
    var data = line.as_bytes()
    _ = external_call["write", Int](c_int(1), data.unsafe_ptr(), len(data))


def _wait_ready(fd: Int, writing: Int) raises:
    if external_call["ms_wait_fd", Int](fd, writing) != 1:
        raise Error("socket wait cancelled or failed")


def _noop():
    pass


@fieldwise_init
struct _Timespec(Movable):
    var sec: Int
    var nsec: Int


def _monotonic_ns() raises -> Int:
    # Linux LP64 clock_gettime(CLOCK_MONOTONIC), same clock as ms_wait_fd_until.
    var ts = _Timespec(0, 0)
    if external_call["clock_gettime", c_int](c_int(1), Pointer(to=ts)) != 0:
        raise Error("monotonic clock failed")
    return ts.sec * 1_000_000_000 + ts.nsec


def _deadline_ms(budget_ms: Int, phase: StringLiteral) raises -> Int:
    var now = _monotonic_ns()
    if budget_ms < 1 or budget_ms > (Int.max - now) // 1_000_000:
        raise Error(String(phase, " budget out of range"))
    return now + budget_ms * 1_000_000


def read_deadline_ms(budget_ms: Int) raises -> Int:
    """Read deadline ms for loop serving.

    Args:
        budget_ms: Budget ms (Int).

    Returns:
        The Int result of `read_deadline_ms`.

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    return _deadline_ms(budget_ms, "read")


def shutdown_deadline_ms(budget_ms: Int) raises -> Int:
    """Shutdown deadline ms for loop serving.

    Args:
        budget_ms: Budget ms (Int).

    Returns:
        The Int result of `shutdown_deadline_ms`.

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    return _deadline_ms(budget_ms, "shutdown")


def write_deadline_ms(budget_ms: Int) raises -> Int:
    """Write deadline ms for loop serving.

    Args:
        budget_ms: Budget ms (Int).

    Returns:
        The Int result of `write_deadline_ms`.

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    return _deadline_ms(budget_ms, "write")


def read_request(
    fd: Int,
    header_bytes: Int,
    body_bytes: Int,
    chunk_bytes: Int,
    on_partial_wait: def() thin -> None = _noop,
) raises -> WireRequest:
    """Read request for loop serving.

    Args:
        fd: Fd (Int).
        header_bytes: Header bytes (Int).
        body_bytes: Body bytes (Int).
        chunk_bytes: Chunk bytes (Int).
        on_partial_wait: On partial wait (def() thin -> None). Defaults to _noop.

    Returns:
        The WireRequest result of `read_request`.

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    var result = read_request_until(
        fd, header_bytes, body_bytes, chunk_bytes, -1, on_partial_wait
    )
    return result.take()


def read_request_until(
    fd: Int,
    header_bytes: Int,
    body_bytes: Int,
    chunk_bytes: Int,
    deadline_ns: Int,
    on_partial_wait: def() thin -> None = _noop,
) raises -> Optional[WireRequest]:
    """None means deadline expired, never cancellation, EOF or decode failure.

    Args:
        fd: Fd (Int).
        header_bytes: Header bytes (Int).
        body_bytes: Body bytes (Int).
        chunk_bytes: Chunk bytes (Int).
        deadline_ns: Absolute monotonic deadline in nanoseconds.
        on_partial_wait: On partial wait (def() thin -> None). Defaults to _noop.

    Returns:
        The Optional[WireRequest] result of `read_request_until`.

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    return _read_one_until(
        fd,
        header_bytes,
        body_bytes,
        chunk_bytes,
        deadline_ns,
        on_partial_wait,
        False,
    )


def read_first_request_until(
    fd: Int,
    header_bytes: Int,
    body_bytes: Int,
    chunk_bytes: Int,
    deadline_ns: Int,
    on_partial_wait: def() thin -> None = _noop,
) raises -> Optional[WireRequest]:
    """Like read_request_until, but orderly EOF before any byte also returns None.

    Args:
        fd: Fd (Int).
        header_bytes: Header bytes (Int).
        body_bytes: Body bytes (Int).
        chunk_bytes: Chunk bytes (Int).
        deadline_ns: Absolute monotonic deadline in nanoseconds.
        on_partial_wait: On partial wait (def() thin -> None). Defaults to _noop.

    Returns:
        The Optional[WireRequest] result of `read_first_request_until`.

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    return _read_one_until(
        fd,
        header_bytes,
        body_bytes,
        chunk_bytes,
        deadline_ns,
        on_partial_wait,
        True,
    )


def _read_one_until(
    fd: Int,
    header_bytes: Int,
    body_bytes: Int,
    chunk_bytes: Int,
    deadline_ns: Int,
    on_partial_wait: def() thin -> None,
    allow_unused_close: Bool,
) raises -> Optional[WireRequest]:
    var decoder = RequestDecoder(
        header_bytes, body_bytes, allow_server_options=False
    )
    var chunk = List[UInt8](length=chunk_bytes, fill=0)
    var partial = False
    while True:
        if deadline_ns >= 0 and _monotonic_ns() >= deadline_ns:
            return None
        var n = external_call["net_read", Int](
            fd, chunk.unsafe_ptr(), len(chunk)
        )
        if n == -2:
            if partial:
                on_partial_wait()
            if deadline_ns < 0:
                _wait_ready(fd, 0)
            else:
                var ready = external_call["ms_wait_fd_until", Int](
                    fd, 0, deadline_ns
                )
                if ready == -2:
                    return None
                if ready != 1:
                    raise Error("socket wait cancelled or failed")
            continue
        if n < 0:
            raise Error("socket read failed")
        if n == 0 and allow_unused_close and not partial:
            return None
        if n == 0 or decoder.feed(Span(chunk)[:n]):
            break
        partial = True
    if deadline_ns >= 0 and _monotonic_ns() >= deadline_ns:
        return None
    return Optional(decoder^.finish())


def write_all(fd: Int, response: List[UInt8]) raises:
    """Write all for loop serving.

    Args:
        fd: Fd (Int).
        response: Response (List[UInt8]).

    Raises:
        Reported failures include: socket write failed.
    """
    var sent = 0
    while sent < len(response):
        var n = external_call["net_write", Int](
            fd, response.unsafe_ptr().unsafe_offset(sent), len(response) - sent
        )
        if n == -2:
            _wait_ready(fd, 1)
        elif n <= 0:
            raise Error("socket write failed")
        else:
            sent += n


def write_all_until(
    fd: Int, response: List[UInt8], deadline_ns: Int
) raises -> Bool:
    """False on expiry only; a prefix may already be queued. Do not resend.

    Args:
        fd: Fd (Int).
        response: Response (List[UInt8]).
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The Bool result of `write_all_until`.

    Raises:
        Reported failures include: socket write cancelled; socket write failed.
    """
    var sent = 0
    while sent < len(response):
        var r = write_some_until(fd, Span(response)[sent:], deadline_ns)
        if r.kind == WriteOutcome.DEADLINE:
            return False
        if r.kind == WriteOutcome.CANCELLED:
            raise Error("socket write cancelled")
        if r.kind != WriteOutcome.PROGRESS:
            raise Error("socket write failed")
        sent += r.count
    return True


@fieldwise_init
struct _Pool[T: Copyable & Deinitable](Movable):
    var listener: Int
    var remaining: Int
    var context: Self.T
    var exchange: def(Int, Self.T) raises thin -> None


def _accept(listener: Int) raises -> Int:
    # Per reservation: eight delays from 5 to 160 ms (635 ms total).
    var retries = 0
    var delay_ms = 5
    while True:
        if external_call["ms_cancelled", Int]():
            raise Error("accept cancelled")
        var fd = external_call["net_accept_classified", Int](listener)
        if fd >= 0:
            return fd
        if fd == -2:
            _wait_ready(listener, 0)
            continue
        if fd != -3:
            raise Error("accept failed")
        if retries == 8:
            raise Error("accept resource retries exhausted")
        retries += 1
        # No spare descriptor under EMFILE. Ignore unrelated notifications
        # by parking again against the same absolute deadline.
        var deadline = _deadline_ms(delay_ms, "accept")
        while _monotonic_ns() < deadline:
            var status = external_call["ms_park_until", Int](deadline)
            if status == -2:
                break
            if status == 0:
                raise Error("accept cancelled")
            if status != 1:
                raise Error("accept backoff failed")
        delay_ms = min(160, delay_ms * 2)


def _worker[T: Copyable & Deinitable](var pool: ArcPointer[_Pool[T]]) raises:
    # On the single executor thread, reservation cannot yield before decrement.
    while pool[].remaining > 0:
        pool[].remaining -= 1
        var fd = _accept(pool[].listener)
        try:
            pool[].exchange(fd, pool[].context)
        finally:
            external_call["net_close", NoneType](fd)


comptime _Exchange = def(Int) raises thin -> None


def _call(fd: Int, exchange: _Exchange) raises:
    exchange(fd)


def serve_loopback(total: Int, limit: Int, exchange: _Exchange) raises:
    """Serve loopback for loop serving.

    Args:
        total: Total (Int).
        limit: Upper bound for the operation.
        exchange: Exchange (_Exchange).

    Raises:
        Propagates errors from the underlying loop serving operations.
    """
    serve_loopback(total, limit, exchange, _call)


def serve_loopback[
    T: Copyable & Deinitable
](
    total: Int,
    limit: Int,
    context: T,
    exchange: def(Int, T) raises thin -> None,
) raises:
    """Serve loopback for loop serving.

    Parameters:
        T: Element type.

    Args:
        total: Total (Int).
        limit: Upper bound for the operation.
        context: Context (T).
        exchange: Exchange (def(Int, T) raises thin -> None).

    Raises:
        Reported failures include: loopback listen failed; pool worker rejected.
    """
    var listener = external_call["net_listen", Int]()
    if listener < 0:
        raise Error("loopback listen failed")
    try:
        var pool = ArcPointer(
            _Pool[T](listener, total, context.copy(), exchange)
        )
        mark("PORT", external_call["net_port", Int](listener))
        with task_scope(limit=limit) as tasks:
            for _ in range(min(total, limit)):
                if tasks.spawn(_worker[T], pool.copy()):
                    raise Error("pool worker rejected")
    finally:
        external_call["net_close", NoneType](listener)

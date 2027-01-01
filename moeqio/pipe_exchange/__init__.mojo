"""Bounded synchronous exchange with the filter fixed at native link time."""
from std.ffi import c_int, external_call


@fieldwise_init
struct FilterResult(Movable):
    """Filter result with stdout, stderr, exit_code."""

    var stdout: List[UInt8]
    """Stdout for FilterResult."""
    var stderr: List[UInt8]
    """Stderr for FilterResult."""
    var exit_code: Int
    """Exit code for FilterResult."""


def exchange(
    request: List[UInt8],
    timeout_ms: Int,
    output_cap: Int,
    allow_early_stdin_close: Bool = False,
) raises -> FilterResult:
    """Exchange for pipe exchange.

    Args:
        request: Request (List[UInt8]).
        timeout_ms: Timeout in milliseconds.
        output_cap: Output cap (Int).
        allow_early_stdin_close: Allow early stdin close (Bool). Defaults to False.

    Returns:
        The FilterResult result of `exchange`.

    Raises:
        Reported failures include: exchange size outside limits; invalid exchange deadline; exchange deadline expired; exchange output cap exceeded.
    """
    if len(request) > 1 << 20 or output_cap < 0 or output_cap > 1 << 20:
        raise Error("exchange size outside limits")
    if timeout_ms <= 0 or timeout_ms > 2147483647:
        raise Error("invalid exchange deadline")
    var stdout = List[UInt8](length=output_cap, fill=0)
    var stderr = List[UInt8](length=output_cap, fill=0)
    var n = c_int(0)
    var m = c_int(0)
    var rc = external_call["msvc_pipe_exchange_with_policy", c_int](
        request.unsafe_ptr(),
        c_int(len(request)),
        c_int(timeout_ms),
        c_int(output_cap),
        stdout.unsafe_ptr(),
        stderr.unsafe_ptr(),
        Pointer(to=n),
        Pointer(to=m),
        c_int(Int(allow_early_stdin_close)),
    )
    if rc == -110:
        raise Error("exchange deadline expired")
    if rc == -75:
        raise Error("exchange output cap exceeded")
    if rc < 0:
        raise Error(String("exchange errno ", -Int(rc)))
    stdout.resize(Int(n), 0)
    stderr.resize(Int(m), 0)
    return FilterResult(stdout^, stderr^, Int(rc))

"""Strict HTTPS event delivery. See examples/sse_reader/responses.mojo."""
from moeqio.http_stream import StreamRequest, StreamResult, stream_https
from moeqio.sse_reader import SseReader, SseEvent, Outcome

@fieldwise_init
struct _Bridge[T: Movable](Movable):
    var reader: SseReader
    var state: Pointer[Self.T, MutUntrackedOrigin]
    var code: Int
    var original: Int
    var pull: def(Int, Int, Int) thin -> List[UInt8]
    var cancelled: def(Int) thin -> Bool


def _observe[T: Movable, visit: def(mut T, SseEvent) thin -> Int](ctx: Int, block: List[UInt8]) -> Bool:
    ref b = Pointer[_Bridge[T], MutUntrackedOrigin](unsafe_from_address=ctx)[]
    try:
        b.code = b.reader.feed[visit](Span(block), b.state[])
    except:
        b.code = Outcome.INVALID
    return b.code == Outcome.PENDING or b.code == Outcome.SUCCESS


def _complete[T: Movable](ctx: Int) -> Bool:
    ref b = Pointer[_Bridge[T], MutUntrackedOrigin](unsafe_from_address=ctx)[]
    b.code = b.reader.finish().code
    return b.code == Outcome.SUCCESS


def _pull[T: Movable](ctx: Int, offset: Int, amount: Int) -> List[UInt8]:
    ref b = Pointer[_Bridge[T], MutUntrackedOrigin](unsafe_from_address=ctx)[]
    return b.pull(b.original, offset, amount)


def _cancel[T: Movable](ctx: Int) -> Bool:
    ref b = Pointer[_Bridge[T], MutUntrackedOrigin](unsafe_from_address=ctx)[]
    return b.cancelled(b.original)


def stream_events[T: Movable, //, visit: def(mut T, SseEvent) thin -> Int](var request: StreamRequest, mut state: T, fd: Int = -1) -> Tuple[StreamResult, Int]:
    """Consume an HTTPS request and require a complete SSE terminal event.

    Parameters:
        T: Caller-owned application state.
        visit: Inline event handler returning an Outcome code, PENDING to continue.

    Args:
        request: Replaces observe and complete, disables collection, retains upload and cancellation hooks.
        state: Borrowed for this synchronous call; copy events to retain them.
        fd: Borrowed relay socket or -1. Close after return, even on error.

    Returns:
        HTTP result and event code. Only kind ok plus SUCCESS permits success.
        Never retry automatically or send another response after commitment.
    """
    var b = _Bridge[T](SseReader(strict_event=True, require_terminal=True), Pointer[T, MutUntrackedOrigin](unsafe_from_address=Int(Pointer(to=state))), Outcome.PENDING, request.context, request.pull, request.cancelled)
    request.sse = True
    request.collect = False
    request.context = Int(Pointer(to=b))
    request.observe = _observe[T, visit]
    request.complete = _complete[T]
    request.pull = _pull[T]
    request.cancelled = _cancel[T]
    var result = stream_https(request, fd)
    return (result^, b.code)

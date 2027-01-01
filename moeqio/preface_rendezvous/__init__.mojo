"""Select between two already accepted streams on the cooperative executor."""
from std.memory import ArcPointer
from moeqio.exact_read import ExactReadOutcome, read_exact_until
from moeqio.interruptible_accept import Stream
from moeqio.net.loop_client import loop_deadline_ms
from moeqio.task_cancel import request_scope_cancel
from moeqio.task_scope import _Tasks, task_scope


@fieldwise_init
struct Selection(Movable):
    """Selection with kind, index, stream."""

    comptime WINNER = 0
    """Winner for Selection."""
    comptime BOTH_INVALID = 1
    """Both invalid for Selection."""
    comptime DEADLINE = 2
    """Deadline for Selection."""
    var kind: Int
    """Kind for Selection."""
    var index: Int
    """Index for Selection."""
    var stream: Optional[Stream]
    """Stream for Selection."""


@fieldwise_init
struct _Reader(Movable):
    var stream: Optional[Stream]
    var index: Int
    var deadline: Int
    var tasks: _Tasks
    var shared: ArcPointer[Selection]


def _read(var arg: _Reader) raises:
    var stream = arg.stream.take()
    var expected: List[UInt8] = [77, 0, 255, 49]
    var buf = List[UInt8](length=4, fill=0)
    var got = read_exact_until(Int(stream.fileno()), Span(buf), arg.deadline)
    # No yield between the decision, the ownership transfer and cancellation.
    if arg.shared[].stream or got.kind == ExactReadOutcome.CANCELLED:
        return
    if got.kind == ExactReadOutcome.FAILED:
        raise Error("preface read failed")
    if (
        got.kind == ExactReadOutcome.DEADLINE
        or loop_deadline_ms(0) >= arg.deadline
    ):
        arg.shared[].kind = Selection.DEADLINE
    elif got.kind == ExactReadOutcome.COMPLETE and buf == expected:
        arg.shared[].stream = Optional(stream^)
        arg.shared[].index = arg.index
        arg.shared[].kind = Selection.WINNER
    else:
        return  # Invalid peers cannot decide their sibling's result.
    _ = request_scope_cancel(arg.tasks)


def select_preface(
    var first: Stream, var second: Stream, deadline_ns: Int
) raises -> Selection:
    """Root only. Consume both owners; a successful result owns the live winner.

    Args:
        first: First (Stream) transferred to the callee.
        second: Second (Stream) transferred to the callee.
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The Selection result of `select_preface`.

    Raises:
        Reported failures include: invalid preface deadline; first reader rejected; second reader rejected.
    """
    if deadline_ns < 0:
        raise Error("invalid preface deadline")
    var result = ArcPointer(Selection(Selection.BOTH_INVALID, -1, None))
    # Both exact reads already have timed waits: no separate timer to join.
    with task_scope(2) as tasks:
        if tasks.spawn(
            _read,
            _Reader(
                Optional(first^), 0, deadline_ns, tasks.copy(), result.copy()
            ),
        ):
            raise Error("first reader rejected")
        if tasks.spawn(
            _read,
            _Reader(
                Optional(second^), 1, deadline_ns, tasks.copy(), result.copy()
            ),
        ):
            raise Error("second reader rejected")
    var owned: Optional[Stream] = None
    if result[].stream:
        owned = Optional(result[].stream.take())
    return Selection(result[].kind, result[].index, owned^)

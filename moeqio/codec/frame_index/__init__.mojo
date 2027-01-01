"""Streaming positional comparison of u32-length-prefixed frame files."""
from moeqio.codec.framing import FeedStatus, FinishStatus, FrameDecoder


@fieldwise_init
struct FrameDifference(ImplicitlyCopyable):
    """Zero-based frame number and header byte offsets (EOF if absent)."""

    var number: Int
    """Number for FrameDifference."""
    var left_offset: Int
    """Left offset for FrameDifference."""
    var right_offset: Int
    """Right offset for FrameDifference."""


struct _Cursor(Movable):
    var decoder: FrameDecoder
    var chunk: List[UInt8]
    var pos: Int
    var offset: Int
    var eof: Bool

    def __init__(out self, max_payload: UInt32):
        self.decoder = FrameDecoder(max_payload)
        self.chunk = List[UInt8]()
        self.pos = 0
        self.offset = 0
        self.eof = False

    def next(mut self, file: FileHandle) raises -> Optional[List[UInt8]]:
        while not self.eof:
            if self.pos == len(self.chunk):
                self.chunk = file.read_bytes(8192)
                self.pos = 0
                if not self.chunk:
                    self.eof = True
                    if self.decoder.finish() != FinishStatus.clean:
                        raise Error("framing: truncated frame")
                    break
            var step = self.decoder.feed(Span(self.chunk)[self.pos :])
            self.pos += step.consumed
            self.offset += step.consumed
            if step.status == FeedStatus.frame:
                return step.payload.take()
            if step.status != FeedStatus.need_more:
                raise Error("framing: frame exceeds payload limit")
        return None


def compare_frames(
    left: String, right: String, max_payload: UInt32
) raises -> Optional[FrameDifference]:
    """Return the first difference or None; framing errors override either result.

    Args:
        left: Left (String).
        right: Right (String).
        max_payload: Max payload (UInt32).

    Returns:
        The Optional[FrameDifference] result of `compare_frames`.

    Raises:
        Propagates errors from the underlying frame index operations.
    """
    var a = _Cursor(max_payload)
    var b = _Cursor(max_payload)
    var first = Optional[FrameDifference]()
    var number = 0
    with open(left, "r") as lf:
        with open(right, "r") as rf:
            while True:
                var left_start = a.offset
                var right_start = b.offset
                var x = a.next(lf)
                var y = b.next(rf)
                if not x and not y:
                    break
                if not first:
                    if not x or not y or x.value() != y.value():
                        first = FrameDifference(number, left_start, right_start)
                number += 1
    return first

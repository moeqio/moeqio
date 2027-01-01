"""Bounded file adapter for u32-length frames; no storage or replay semantics."""
from moeqio.codec.framing import FeedStatus, FinishStatus, FrameDecoder


def read_frame_batch[
    T: Movable & Deinitable
](
    path: String,
    max_payload: UInt32,
    max_records: Int,
    parse: def(List[UInt8]) raises thin -> T,
) raises -> List[T]:
    """Parse in input order; expose the owned batch only after clean EOF."""
    if max_records < 0:
        raise Error("negative record limit")
    var decoder = FrameDecoder(max_payload)
    var batch = List[T]()
    with open(path, "r") as file:
        while True:
            var chunk = file.read_bytes(256)
            if not chunk:
                break
            var input = Span(chunk)
            var offset = 0
            while offset < len(input):
                var result = decoder.feed(input[offset:])
                offset += result.consumed
                if result.status == FeedStatus.frame:
                    if len(batch) == max_records:
                        raise Error("too many records")
                    var payload = result.payload.take()
                    batch.append(parse(payload))
                elif result.status != FeedStatus.need_more:
                    raise Error("frame payload exceeds limit")
    if decoder.finish() != FinishStatus.clean:
        raise Error("truncated frame")
    return batch^

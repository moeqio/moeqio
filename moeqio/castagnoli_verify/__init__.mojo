"""Castagnoli verify: verify_castagnoli."""

from moeqio.codec.framing import FeedStatus, FinishStatus, FrameDecoder


comptime MAX_PAYLOAD = 1048576
"""Max payload for castagnoli verify."""
comptime CHUNK_SIZE = 8192
"""Chunk size for castagnoli verify."""


def verify_castagnoli(path: String, expected: UInt32) raises:
    """Verify CRC-32C over every wire byte and require clean frame boundaries.

    Args:
        path: Path to use.
        expected: Expected (UInt32).

    Raises:
        Reported failures include: framing: payload exceeds limit; framing: decoder failed; framing: partial header; framing: partial body; checksum mismatch.
    """
    var decoder = FrameDecoder(MAX_PAYLOAD)
    var register: UInt32 = 0xFFFFFFFF
    with open(path, "r") as file:
        while True:
            var chunk = file.read_bytes(CHUNK_SIZE)
            if not chunk:
                break
            var data = Span(chunk)
            var offset = 0
            while offset < len(data):
                var result = decoder.feed(data[offset:])
                if result.status == FeedStatus.over_limit:
                    raise Error("framing: payload exceeds limit")
                if (
                    result.status != FeedStatus.frame
                    and result.status != FeedStatus.need_more
                ):
                    raise Error("framing: decoder failed")
                offset += result.consumed
            for byte in data:
                register ^= UInt32(byte)
                comptime for _ in range(8):
                    var low = register & 1
                    register >>= 1
                    if low:
                        register ^= (
                            0x82F63B78  # Reflected Castagnoli polynomial.
                        )

    var end = decoder.finish()
    if end == FinishStatus.partial_header:
        raise Error("framing: partial header")
    if end == FinishStatus.partial_body:
        raise Error("framing: partial body")
    if end != FinishStatus.clean:
        raise Error("framing: decoder failed")
    if (~register) != expected:
        raise Error("checksum mismatch")

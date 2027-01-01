"""Fixed u32 big-endian, payload-length-prefixed frames."""

from moeqio.codec.fixed_endian import read_uint, write_uint


def encode_frame(
    payload: Span[UInt8, _], max_payload: UInt32
) raises -> List[UInt8]:
    """Copy a payload into its wire representation, enforcing the payload limit.

    Args:
        payload: Payload (Span[UInt8, _]).
        max_payload: Max payload (UInt32).

    Returns:
        The List[UInt8] result of `encode_frame`.

    Raises:
        Reported failures include: frame payload exceeds limit.
    """
    var size = len(payload)
    if UInt64(size) > UInt64(max_payload) or size > Int.max - 4:
        raise Error("frame payload exceeds limit")
    var length = UInt32(size)
    var wire = List[UInt8](capacity=size + 4)
    wire.resize(4, 0)
    _ = write_uint[.uint32, .big](Span(wire), length)
    for i in range(size):
        wire.append(payload[i])
    return wire^


@fieldwise_init
struct FeedStatus(Equatable, ImplicitlyCopyable):
    """Feed status with _code."""

    var _code: Int
    comptime need_more = Self(0)
    """Need more for FeedStatus."""
    comptime frame = Self(1)
    """Frame for FeedStatus."""
    comptime over_limit = Self(2)
    """Over limit for FeedStatus."""
    comptime failed = Self(3)
    """Failed for FeedStatus."""
    comptime closed = Self(4)
    """Closed for FeedStatus."""
    comptime below_header = Self(5)
    """Below header for FeedStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


@fieldwise_init
struct FeedResult(Movable):
    """Feed result with status, consumed, payload."""

    var status: FeedStatus
    """Status for FeedResult."""
    var consumed: Int
    """Consumed for FeedResult."""
    # Present for `frame` only; a present empty list is a valid payload.
    var payload: Optional[List[UInt8]]
    """Payload for FeedResult."""


@fieldwise_init
struct FinishStatus(Equatable, ImplicitlyCopyable):
    """Finish status with _code."""

    var _code: Int
    comptime clean = Self(0)
    """Clean for FinishStatus."""
    comptime partial_header = Self(1)
    """Partial header for FinishStatus."""
    comptime partial_body = Self(2)
    """Partial body for FinishStatus."""
    comptime failed = Self(3)
    """Failed for FinishStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


struct FrameDecoder(Movable):
    """Incremental decoder for one stream. Input is borrowed only during feed.
    """

    var _includes_header: Bool
    var _max_payload: UInt32
    var _header: Array[UInt8, 4]
    var _header_bytes: Int
    var _declared: UInt32
    var _body: List[UInt8]
    var _terminal: FeedStatus

    def __init__(
        out self, max_payload: UInt32, *, length_includes_header: Bool = False
    ):
        """In inclusive mode the limit applies to the declared total, including 4 header bytes.

        Args:
            max_payload: Max payload (UInt32).
            length_includes_header: Length includes header (Bool). Defaults to False.
        """
        self._includes_header = length_includes_header
        self._max_payload = max_payload
        self._header = Array[UInt8, 4](fill=0)
        self._header_bytes = 0
        self._declared = 0
        self._body = List[UInt8]()
        self._terminal = FeedStatus.need_more

    def feed(mut self, input: Span[UInt8, _]) -> FeedResult:
        """Consume up to one frame. The caller retains `input[consumed:]`.

        Args:
            input: Input (Span[UInt8, _]).

        Returns:
            The FeedResult result of `feed`.
        """
        if self._terminal != FeedStatus.need_more:
            return FeedResult(self._terminal, 0, None)
        var consumed = 0
        if self._header_bytes < 4:
            while self._header_bytes < 4 and consumed < len(input):
                self._header[self._header_bytes] = input[consumed]
                self._header_bytes += 1
                consumed += 1
            if self._header_bytes < 4:
                return FeedResult(FeedStatus.need_more, consumed, None)
            self._declared = read_uint[.uint32, .big](
                Span(self._header)
            ).value()
            if self._declared > self._max_payload or UInt64(
                self._declared
            ) > UInt64(Int.max):
                self._terminal = FeedStatus.failed
                return FeedResult(FeedStatus.over_limit, consumed, None)

            if self._includes_header:
                if self._declared < 4:
                    self._terminal = FeedStatus.failed
                    return FeedResult(FeedStatus.below_header, consumed, None)
                self._declared -= 4

        # Grow with actual input, not just the declared length.
        var take = min(
            Int(self._declared) - len(self._body), len(input) - consumed
        )
        for i in range(consumed, consumed + take):
            self._body.append(input[i])
        consumed += take
        if len(self._body) < Int(self._declared):
            return FeedResult(FeedStatus.need_more, consumed, None)

        var payload = self._body^
        self._body = List[UInt8]()
        self._header_bytes = 0
        self._declared = 0
        return FeedResult(FeedStatus.frame, consumed, Optional(payload^))

    def finish(mut self) -> FinishStatus:
        """Signal EOF. Truncation is reported once and permanently fails the stream.

        Returns:
            The FinishStatus result of `finish`.
        """
        if self._terminal == FeedStatus.failed:
            return FinishStatus.failed
        if self._header_bytes == 0:
            self._terminal = FeedStatus.closed
            return FinishStatus.clean
        self._terminal = FeedStatus.failed
        if self._header_bytes < 4:
            return FinishStatus.partial_header
        self._body = List[UInt8]()
        return FinishStatus.partial_body

"""Local root batch span with ordered links (OpenTelemetry v1.40 Link)."""
from moeqio.trace_context import _nibble, _valid_id


@fieldwise_init
struct SpanLink(Copyable, Movable):
    """Span link with trace_id, span_id."""

    var trace_id: String
    """Trace id for SpanLink."""
    var span_id: String
    """Span id for SpanLink."""


struct BatchSpan(Movable):
    """Always parentless. Snapshot the first cap valid inputs in arrival order.
    """

    var links: List[SpanLink]
    """Links for BatchSpan."""
    var dropped: Int
    """Dropped for BatchSpan."""
    var _cap: Int

    def __init__(out self, cap: Int) raises:
        """Initialize BatchSpan using the supplied configuration.

        Args:
            cap: Cap (Int).

        Raises:
            Reported failures include: negative link cap.
        """
        if cap < 0:
            raise Error("negative link cap")
        self._cap = cap
        self.links = List[SpanLink]()
        self.dropped = 0

    def add(mut self, context: StringSpan) raises:
        """Add for BatchSpan.

        Args:
            context: Context (StringSpan).

        Raises:
            Reported failures include: invalid v00 traceparent.
        """
        var b = context.as_bytes()
        if (
            len(b) != 55
            or not context.startswith("00-")
            or b[35] != 45
            or b[52] != 45
            or not _valid_id(b[3:35])
            or not _valid_id(b[36:52])
            or _nibble(b[53]) < 0
            or _nibble(b[54]) < 0
        ):
            raise Error("invalid v00 traceparent")
        if len(self.links) >= self._cap:
            self.dropped += 1
            return
        self.links.append(
            SpanLink(
                String(StringSpan(unsafe_from_utf8=b[3:35])),
                String(StringSpan(unsafe_from_utf8=b[36:52])),
            )
        )
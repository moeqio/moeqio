"""Incremental SSE framing with synchronous application policy."""

@fieldwise_init
struct SseEvent(Copyable, Movable):
    """One dispatched event with owned strings."""
    var name: String
    """Event type, default message."""
    var data: String
    """Joined data lines without the framing newline."""
    var id: String
    """Persistent last event ID."""
    var retry_ms: Int
    """Last representable retry delay, or -1 if unset."""

@fieldwise_init
struct Outcome(Copyable, Movable):
    """EOF verdict and evidence of a discarded tail."""
    comptime PENDING = 0
    """Continue feeding."""
    comptime SUCCESS = 1
    """Successful EOF or callback terminal marker."""
    comptime TRUNCATED = 2
    """Strict EOF rejected a partial event."""
    comptime MISSING_TERMINAL = 3
    """No required success marker arrived."""
    comptime LIMIT = 4
    """Invalid budget or byte cap exceeded."""
    comptime FAILED = 5
    """Application failure."""
    comptime INCOMPLETE = 6
    """Application reported an incomplete result."""
    comptime INVALID = 7
    """Malformed input."""
    var code: Int
    """Final status."""
    var partial: Bool
    """EOF discarded an unfinished event or line."""

struct SseReader(Movable):
    """Use one instance per response body."""
    var _line: List[UInt8]
    var _first: Bool
    var _cr: Bool
    var _strict: Bool
    var _id: String
    var _retry: Int
    var _name: String
    var _data: String
    var _has: Bool

    var _required: Bool
    var _max_line: Int
    var _max_event: Int
    var _used: Int
    var _status: Int
    var _partial: Bool
    var _named: Bool

    def __init__(out self, strict_event: Bool=False, require_terminal: Bool=False, max_line_bytes: Int=65536, max_event_bytes: Int=1048576):
        """Start an incremental reader for one stream.

        Args:
            strict_event: Reject an unfinished event or line at EOF.
            require_terminal: Reject EOF while the visitor still reports pending.
            max_line_bytes: Positive byte cap per line excluding terminators.
            max_event_bytes: Positive cumulative line byte cap until a blank line."""
        self._required = require_terminal
        self._max_line = max_line_bytes
        self._max_event = max_event_bytes
        self._used = 0
        self._status = Outcome.PENDING if min(max_line_bytes,max_event_bytes)>0 else Outcome.LIMIT
        self._partial = False
        self._named = False
        self._line = List[UInt8]()
        self._first = True
        self._cr = False
        self._strict = strict_event
        self._id = String()
        self._retry = -1
        self._name = String()
        self._data = String()
        self._has = False

    def _field(mut self, line: String):
        var pos = line.find(":").or_else(len(line.as_bytes()))
        var key = line[byte=:pos]
        var start = min(pos+1, len(line.as_bytes()))
        if start < len(line.as_bytes()) and line.as_bytes()[start] == 32:
            start += 1
        var value = line[byte=start:]
        if key == "data":
            if self._has:
                self._data += "\n"
            self._data += value
            self._has = True
        elif key == "event":
            self._named = True
            self._name = String(value)
        elif key == "id" and not value.find("\x00"):
            self._id = String(value)
        elif key == "retry" and len(value.as_bytes()) > 0:
            var n = 0
            for c in value.as_bytes():
                var digit = Int(c)-48
                if digit < 0 or digit > 9 or n > (9223372036854775807-digit)//10:
                    return
                n = n*10+digit
            self._retry = n

    def feed[T: Movable, //, visit: def(mut T, SseEvent) thin -> Int](mut self, chunk: Span[UInt8, _], mut state: T) raises -> Int:
        """Dispatch complete data events until the first terminal decision.

        Parameters:
            T: Caller state type.
            visit: Inline visitor returning pending to continue or a terminal code to stop.

        Args:
            chunk: Borrowed bytes; lines may span calls.
            state: Caller state updated by the visitor.

        Returns:
            Pending, limit, or the latched visitor decision.

        Raises:
            If a completed line contains invalid UTF-8."""
        if self._status != Outcome.PENDING:
            return self._status
        for c in chunk:
            var skip = self._cr and c == 10
            self._cr = c == 13
            if skip:
                continue
            if c != 10 and c != 13:
                if len(self._line) >= self._max_line or self._used >= self._max_event:
                    self._status = Outcome.LIMIT
                    return self._status
                self._used += 1
                self._line.append(c)
                continue
            var line = String(from_utf8=Span(self._line))
            self._line.clear()
            if self._first and line.startswith("\uFEFF"):
                var rest = String(line[byte=3:])
                line = rest^
            self._first = False
            if line:
                self._field(line)
                continue
            self._used = 0
            self._named = False
            if self._has:
                if not self._name:
                    self._name = "message"
                var event = SseEvent(self._name.copy(), self._data.copy(), self._id.copy(), self._retry)
                self._status = visit(state, event)
                if self._status != Outcome.PENDING:
                    return self._status
            self._name = String()
            self._data = String()
            self._has = False
        return Outcome.PENDING

    def finish(mut self) -> Outcome:
        """Resolve EOF without dispatching incomplete data.

        Returns:
            Latched decision or EOF outcome with the partial event flag."""
        if self._status == Outcome.PENDING:
            self._partial = self._has or self._named or len(self._line) != 0
            if self._strict and self._partial:
                self._status = Outcome.TRUNCATED
            elif self._required:
                self._status = Outcome.MISSING_TERMINAL
            else:
                self._status = Outcome.SUCCESS
        return Outcome(self._status,self._partial)
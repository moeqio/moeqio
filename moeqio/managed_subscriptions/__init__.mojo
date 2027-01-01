"""Single-owner loopback session. Integer SIDs are local to their session."""
from moeqio.messaging.nats_wire import (
    Message,
    MAX_LINE,
    _decode_msg,
    _MsgOutcome,
    _subject,
)
from moeqio.net.io_write import write_some_until, WriteOutcome
from moeqio.net.io_read import read_some_until, ReadOutcome
from moeqio.net.loop_client import (
    connect_loopback_until,
    close_loopback,
    loop_deadline_ms,
)


def _send(fd: Int, text: String, deadline: Int) raises:
    var data = text.as_bytes()
    var pos = 0
    while pos < len(data):
        var wr = write_some_until(fd, data[pos:], deadline)
        if wr.kind != WriteOutcome.PROGRESS:
            raise Error("subscription write failed")
        pos += wr.count


@fieldwise_init
struct _Interest(Movable):
    var sid: Int
    var subject: String
    var pending: List[Message]


struct Session(Movable):
    """Session with _fd, _raw, _active, _next, _budget."""

    comptime MAX_ACTIVE = 3
    """Max active for Session."""
    comptime MAX_PENDING_PER_SID = 8
    """Max pending per sid for Session."""
    var _fd: Int
    var _raw: List[UInt8]
    var _active: List[_Interest]
    var _next: Int
    var _budget: Int

    def __init__(out self, port: Int, budget_ms: Int) raises:
        """Initialize Session using the supplied configuration.

        Args:
            port: Port (Int).
            budget_ms: Budget ms (Int).

        Raises:
            Reported failures include: invalid session configuration; expected INFO.
        """
        if port < 1 or port > 65535 or budget_ms <= 0:
            raise Error("invalid session configuration")
        self._active = []
        self._raw = []
        self._next = 1
        self._budget = budget_ms
        var deadline = loop_deadline_ms(budget_ms)
        self._fd = connect_loopback_until(port, deadline)
        try:
            var info = self._peek_line(4096, deadline)
            if not info.startswith("INFO "):
                raise Error("expected INFO")
            self._consume(info.byte_length() + 2)
            self._sync('CONNECT {"verbose":false,"pedantic":true}', deadline)
        except err:
            self.close()
            raise err^

    def close(mut self):
        """Close for Session."""
        if self._fd >= 0:
            close_loopback(self._fd)
            self._fd = -1

    def __deinit__(deinit self):
        """Deinit for Session."""
        if self._fd >= 0:
            close_loopback(self._fd)

    def _fill(mut self, deadline: Int) raises:
        var chunk = List[UInt8](length=1024, fill=0)
        var r = read_some_until(self._fd, Span(chunk), deadline)
        if r.kind != ReadOutcome.DATA:
            raise Error("subscription read failed or timed out")
        self._raw.extend(Span(chunk)[: r.count])

    def _consume(mut self, count: Int):
        var tail_bytes = List[UInt8](Span(self._raw)[count:])
        self._raw = tail_bytes^

    def _peek_line(mut self, limit: Int, deadline: Int) raises -> String:
        var i = 0
        while i <= limit:
            if i >= len(self._raw):
                self._fill(deadline)
            var b = self._raw[i]
            if b == 13:
                if i + 1 == len(self._raw):
                    self._fill(deadline)
                if self._raw[i + 1] == 10:
                    return String(
                        unsafe_from_utf8=List[UInt8](Span(self._raw)[:i])
                    )
            if b < 32 or b > 126:
                raise Error("invalid subscription line")
            i += 1
        raise Error("subscription line too long")

    def _index(self, sid: Int) raises -> Int:
        if self._fd < 0:
            raise Error("closed session")
        for i in range(len(self._active)):
            if self._active[i].sid == sid:
                return i
        raise Error("inactive subscription")

    def _pump(mut self, deadline: Int, discard: Int) raises -> Bool:
        """Route one frame; True only at the broker's PONG barrier."""
        if loop_deadline_ms(0) >= deadline:
            raise Error("session deadline")
        var line = self._peek_line(MAX_LINE, deadline)
        if not line.startswith("MSG "):
            self._consume(line.byte_length() + 2)
            if line == "PING":
                _send(self._fd, "PONG\r\n", deadline)
            elif line == "PONG":
                return True
            elif not line.startswith("INFO "):
                raise Error("unexpected control frame")
            return False
        while True:
            var parsed = _decode_msg(Span(self._raw))
            if parsed.kind == _MsgOutcome.MALFORMED:
                raise Error(parsed.detail)
            if parsed.kind == _MsgOutcome.COMPLETE:
                var msg = parsed.message.take()
                var i = self._index(Int(msg.sid))
                if self._active[i].subject != msg.subject:
                    raise Error("unexpected delivery subject")
                self._consume(msg.consumed)
                if self._active[i].sid != discard:
                    if len(self._active[i].pending) == Self.MAX_PENDING_PER_SID:
                        raise Error("pending delivery limit")
                    self._active[i].pending.append(msg^)
                return False
            self._fill(deadline)

    def _sync(
        mut self, command: String, deadline: Int, discard: Int = 0
    ) raises:
        _send(self._fd, command + "\r\nPING\r\n", deadline)
        while not self._pump(deadline, discard):
            pass

    def add(mut self, subject: String) raises -> Int:
        """Add for Session.

        Args:
            subject: Subject (String).

        Returns:
            The Int result of `add`.

        Raises:
            Reported failures include: closed session; subscription limit.
        """
        _subject(subject)
        if self._fd < 0:
            raise Error("closed session")
        if len(self._active) == Self.MAX_ACTIVE or self._next == Int.max:
            raise Error("subscription limit")
        var sid = self._next
        self._next += 1
        self._active.append(_Interest(sid, subject.copy(), []))
        try:
            self._sync(
                "SUB " + subject + " " + String(sid),
                loop_deadline_ms(self._budget),
            )
            return sid
        except err:
            self.close()
            raise err^

    def remove(mut self, sid: Int) raises:
        """Remove for Session.

        Args:
            sid: Sid (Int).

        Raises:
            Propagates errors from the underlying managed subscriptions operations.
        """
        var i = self._index(sid)
        try:
            self._sync(
                "UNSUB " + String(sid), loop_deadline_ms(self._budget), sid
            )
            _ = self._active.pop(i)
        except err:
            self.close()
            raise err^

    def receive(mut self, sid: Int) raises -> Message:
        """Receive for Session.

        Args:
            sid: Sid (Int).

        Returns:
            The Message result of `receive`.

        Raises:
            Reported failures include: unexpected PONG.
        """
        var i = self._index(sid)
        var deadline = loop_deadline_ms(self._budget)
        try:
            while not self._active[i].pending:
                if self._pump(deadline, 0):
                    raise Error("unexpected PONG")
            return self._active[i].pending.pop(0)
        except err:
            self.close()
            raise err^

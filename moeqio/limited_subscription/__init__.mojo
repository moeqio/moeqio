"""Two exact interests on one loopback connection. Only the sampler is capped."""
from moeqio.messaging.nats_wire import (
    Message,
    MAX_LINE,
    _decode_msg,
    _MsgOutcome,
    _subject,
)
from moeqio.nats_subscription import _send
from moeqio.net.io_read import read_some_until, ReadOutcome
from moeqio.net.loop_client import (
    connect_loopback_until,
    close_loopback,
    loop_deadline_ms,
)


struct LimitedSubscription(Movable):
    """Limited subscription with _fd, _sample, _control, _raw, _early."""

    var _fd: Int
    var _sample: String
    var _control: String
    var _raw: List[UInt8]
    var _early: Optional[Message]

    def __init__(
        out self,
        port: Int,
        sampled: String,
        control: String,
        limit: Int,
        budget_ms: Int,
        token: Optional[String] = None,
    ) raises:
        """Initialize LimitedSubscription using the supplied configuration.

        Args:
            port: Port (Int).
            sampled: Sampled (String).
            control: Control (String).
            limit: Upper bound for the operation.
            budget_ms: Budget ms (Int).
            token: Token (Optional[String]). Defaults to None.

        Raises:
            Reported failures include: sample limit must be positive; invalid sampler configuration; invalid sampler token; expected INFO; pre-readiness delivery limit.
        """
        if limit <= 0:
            raise Error("sample limit must be positive")
        _subject(sampled)
        _subject(control)
        if sampled == control or port < 1 or port > 65535 or budget_ms <= 0:
            raise Error("invalid sampler configuration")
        self._sample = sampled.copy()
        self._control = control.copy()
        self._early = None
        self._raw = List[UInt8]()
        var connect = String('CONNECT {"verbose":false,"pedantic":true')
        if token:
            var value = token.value()
            if value.byte_length() < 1 or value.byte_length() > 1024:
                raise Error("invalid sampler token")
            for b in value.as_bytes():
                if b < 33 or b > 126:
                    raise Error("invalid sampler token")
            connect += (
                ',"auth_token":"'
                + value.replace("\\", "\\\\").replace('"', '\\"')
                + '"'
            )
        var deadline = loop_deadline_ms(budget_ms)
        self._fd = connect_loopback_until(port, deadline)
        try:
            var info = self._peek_line(4096, deadline)
            if not info.startswith("INFO "):
                raise Error("expected INFO")
            self._consume(info.byte_length() + 2)
            var lost = False
            _send(
                self._fd,
                connect
                + "}\r\nSUB "
                + sampled
                + " 1\r\nUNSUB 1 "
                + String(limit)
                + "\r\nSUB "
                + control
                + " 2\r\nPING\r\n",
                deadline,
                lost,
            )
            while True:
                var line = self._peek_line(MAX_LINE, deadline)
                if line.startswith("MSG "):
                    var msg = self._delivery(deadline)
                    if self._early:
                        raise Error("pre-readiness delivery limit")
                    self._early = msg^
                    continue
                self._consume(line.byte_length() + 2)
                if line == "PONG":
                    break
                if line == "PING":
                    _send(self._fd, "PONG\r\n", deadline, lost)
                elif not line.startswith("INFO "):
                    raise Error("unexpected readiness frame")
        except err:
            self.close()
            raise err^

    def close(mut self):
        """Close for LimitedSubscription."""
        if self._fd >= 0:
            close_loopback(self._fd)
            self._fd = -1

    def __deinit__(deinit self):
        """Deinit for LimitedSubscription."""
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

    def _delivery(mut self, deadline: Int) raises -> Message:
        while True:
            var parsed = _decode_msg(Span(self._raw))
            if parsed.kind == _MsgOutcome.MALFORMED:
                raise Error(parsed.detail)
            if parsed.kind == _MsgOutcome.COMPLETE:
                var msg = parsed.message.take()
                if not (
                    (msg.sid == "1" and msg.subject == self._sample)
                    or (msg.sid == "2" and msg.subject == self._control)
                ):
                    raise Error("unexpected delivery")
                self._consume(msg.consumed)
                return msg^
            self._fill(deadline)

    def receive(mut self, budget_ms: Int) raises -> Message:
        """Return the next delivery from either interest. Read failures are terminal.

        Args:
            budget_ms: Budget ms (Int).

        Returns:
            The Message result of `receive`.

        Raises:
            Reported failures include: invalid budget or closed sampler; subscription deadline.
        """
        if budget_ms <= 0 or self._fd < 0:
            raise Error("invalid budget or closed sampler")
        if self._early:
            return self._early.take()
        var deadline = loop_deadline_ms(budget_ms)
        try:
            while loop_deadline_ms(0) < deadline:
                var line = self._peek_line(MAX_LINE, deadline)
                if line == "PING" or line.startswith("INFO "):
                    self._consume(line.byte_length() + 2)
                    if line == "PING":
                        var lost = False
                        _send(self._fd, "PONG\r\n", deadline, lost)
                    continue
                return self._delivery(deadline)
            raise Error("subscription deadline")
        except err:
            self.close()
            raise err^

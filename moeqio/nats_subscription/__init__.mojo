"""Single-owner, exact-subject Core NATS subscription on Linux loopback."""
from std.ffi import external_call
from moeqio.messaging.nats_wire import (
    Message,
    MAX_LINE,
    MAX_BODY,
    _subject,
    _decode_msg,
    _MsgOutcome,
)
from moeqio.net.loop_client import (
    connect_loopback_until,
    close_loopback,
    loop_deadline_ms,
)
from moeqio.net.io_write import write_some_until, WriteOutcome


def _send(fd: Int, text: String, deadline: Int, mut lost: Bool) raises:
    var data = text.as_bytes()
    var pos = 0
    while pos < len(data):
        var wr = write_some_until(fd, data[pos:], deadline)
        if wr.kind != WriteOutcome.PROGRESS:
            lost = wr.kind == WriteOutcome.FAILED
            raise Error("subscription write failed")
        pos += wr.count


comptime _MAX_EARLY_MESSAGES = 2
comptime _MAX_EARLY_PAYLOAD_BYTES = 16384


struct Subscription(Movable):
    """Subscription with _port, _transport_lost, _attempted, _fd, _subject_name, _raw.
    """

    var _port: Int
    var _transport_lost: Bool
    var _attempted: Bool
    var _fd: Int
    var _subject_name: String
    var _raw: List[UInt8]
    var _early: List[Message]

    def __init__(out self, port: Int, subject: String, budget_ms: Int) raises:
        """Initialize Subscription using the supplied configuration.

        Args:
            port: Port (Int).
            subject: Subject (String).
            budget_ms: Budget ms (Int).

        Raises:
            Reported failures include: invalid port or budget.
        """
        _subject(subject)
        if port < 1 or port > 65535 or budget_ms <= 0:
            raise Error("invalid port or budget")
        var deadline = loop_deadline_ms(budget_ms)
        self._subject_name = subject.copy()
        self._raw = List[UInt8]()
        self._early = List[Message]()
        self._port = port
        self._transport_lost = False
        self._attempted = False
        self._fd = -1
        self._open(deadline)

    def _open(mut self, deadline: Int) raises:
        self._fd = connect_loopback_until(self._port, deadline)
        try:
            while True:
                var end = self._line_end(4096)
                if end >= 0:
                    var info = self._line(end)
                    if not info.startswith("INFO "):
                        raise Error("expected INFO")
                    self._consume(end + 2)
                    break
                if not self._fill(deadline):
                    raise Error("INFO deadline")
            _send(
                self._fd,
                String('CONNECT {"verbose":false,"pedantic":true}\r\nSUB ')
                + self._subject_name
                + " 1\r\nPING\r\n",
                deadline,
                self._transport_lost,
            )
            var unused = self._next(deadline, True)
        except e:
            self.close()
            raise e^

    def __deinit__(deinit self):
        """Deinit for Subscription."""
        if self._fd >= 0:
            close_loopback(self._fd)

    def can_restore(self) -> Bool:
        """Can restore for Subscription.

        Returns:
            The Bool result of `can_restore`.
        """
        return self._fd < 0 and self._transport_lost and not self._attempted

    def restore_once(mut self, budget_ms: Int) raises:
        """Opt in after a receive transport loss. Never replay old session bytes.

        Args:
            budget_ms: Budget ms (Int).

        Raises:
            Reported failures include: subscription not restorable.
        """
        if not self.can_restore() or budget_ms <= 0:
            raise Error("subscription not restorable")
        self._attempted = True
        self._transport_lost = False
        self._open(loop_deadline_ms(budget_ms))

    def close(mut self):
        """Close for Subscription."""
        self._transport_lost = False
        self._discard_session()

    def _discard_session(mut self):
        if self._fd >= 0:
            close_loopback(self._fd)
            self._fd = -1
        self._raw = List[UInt8]()
        self._early = List[Message]()

    def _consume(mut self, count: Int):
        var tail_bytes = List[UInt8](Span(self._raw)[count:])
        self._raw = tail_bytes^

    def _line(self, end: Int) -> String:
        return String(unsafe_from_utf8=List[UInt8](Span(self._raw)[:end]))

    def _line_end(self, limit: Int) raises -> Int:
        for i in range(len(self._raw)):
            var b = self._raw[i]
            if b == 13:
                if i + 1 == len(self._raw):
                    return -1
                if self._raw[i + 1] == 10:
                    return i
                raise Error("invalid line ending")
            if i >= limit or b < 32 or b > 126:
                raise Error("invalid control line")
        return -1

    def _fill(mut self, deadline: Int) raises -> Bool:
        # Unlike a one-shot read, a stream cannot discard a late syscall's bytes.
        var chunk = List[UInt8](length=1024, fill=0)
        while loop_deadline_ms(0) < deadline:
            var n = external_call["net_read", Int](
                self._fd, chunk.unsafe_ptr(), len(chunk)
            )
            if n > 0:
                self._raw.extend(Span(chunk)[:n])
                return loop_deadline_ms(0) < deadline
            if n == 0 or n == -1:
                self._transport_lost = True
            if n == 0:
                raise Error("subscription EOF")
            if n != -2:
                raise Error("subscription read failed")
            var ready = external_call["ms_wait_fd_until", Int](
                self._fd, 0, deadline
            )
            if ready == -2:
                return False
            if ready != 1:
                raise Error("subscription wait failed or cancelled")
        return False

    def _next(
        mut self, deadline: Int, opening: Bool
    ) raises -> Optional[Message]:
        var early_bytes = (
            0  # Only accumulated during a single opening handshake.
        )
        while loop_deadline_ms(0) < deadline:
            var end = self._line_end(MAX_LINE)
            if end >= 0:
                var line = self._line(end)
                if line == "PING" or line == "PONG" or line.startswith("INFO "):
                    self._consume(end + 2)
                    if line == "PING":
                        _send(
                            self._fd, "PONG\r\n", deadline, self._transport_lost
                        )
                    elif line == "PONG" and opening:
                        return None
                    continue
                var parsed = _decode_msg(Span(self._raw))
                if parsed.kind == _MsgOutcome.MALFORMED:
                    raise Error(parsed.detail)
                if parsed.kind == _MsgOutcome.COMPLETE:
                    var msg = parsed.message.take()
                    if msg.subject != self._subject_name or msg.sid != "1":
                        raise Error("unexpected subscription delivery")
                    self._consume(msg.consumed)
                    if not opening:
                        return msg^
                    early_bytes += len(msg.payload)
                    if (
                        len(self._early) >= _MAX_EARLY_MESSAGES
                        or early_bytes > _MAX_EARLY_PAYLOAD_BYTES
                    ):
                        raise Error("pre-readiness delivery limit")
                    self._early.append(msg^)
                    continue
            if not self._fill(deadline):
                break
        if opening:
            raise Error("subscription readiness deadline")
        return None

    def receive(mut self, budget_ms: Int) raises -> Optional[Message]:
        """None means deadline, never EOF. A wire or transport error closes the fd.

        Args:
            budget_ms: Budget ms (Int).

        Returns:
            The Optional[Message] result of `receive`.

        Raises:
            Reported failures include: closed subscription or invalid budget.
        """
        if self._fd < 0 or budget_ms <= 0:
            raise Error("closed subscription or invalid budget")
        var deadline = loop_deadline_ms(budget_ms)
        if self._early:
            return self._early.pop(0)
        try:
            return self._next(deadline, False)
        except e:
            self._discard_session()
            raise e^

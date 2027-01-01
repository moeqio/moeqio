"""Classify a correlated reply from the pinned JetStream publisher protocol."""


@fieldwise_init
struct PubAck(Copyable, Movable):
    """Pub ack with kind, sequence."""

    comptime UNKNOWN = 0
    """Unknown for PubAck."""
    comptime CONFIRMED = 1
    """Confirmed for PubAck."""
    comptime REJECTED = 2
    """Rejected for PubAck."""
    var kind: Int
    """Kind for PubAck."""
    var sequence: UInt64  # positive only for CONFIRMED
    """Positive only for CONFIRMED."""


@fieldwise_init
struct _Reader[o: Origin[mut=False]]:
    var data: Span[UInt8, Self.o]
    var pos: Int

    def peek(self) -> Int:
        return Int(self.data[self.pos]) if self.pos < len(self.data) else -1

    def space(mut self):
        while self.peek() in (9, 10, 13, 32):
            self.pos += 1

    def token(mut self, c: Int) raises:
        self.space()
        if self.peek() != c:
            raise Error("missing token")
        self.pos += 1

    def string(mut self) raises -> String:
        # The pinned shapes use literal UTF-8 names, not escape sequences.
        self.token(34)
        var start = self.pos
        while self.peek() != 34:
            if self.peek() < 32 or self.peek() == 92:
                raise Error("unsupported string")
            self.pos += 1
        var value = String(from_utf8=self.data[start : self.pos])
        self.pos += 1
        return value^

    def number(mut self) raises -> UInt64:
        self.space()
        if not (48 <= self.peek() <= 57):
            raise Error("expected unsigned integer")
        if self.peek() == 48:
            self.pos += 1
            return 0  # another digit cannot follow before the separator
        var value = UInt64(0)
        while 48 <= self.peek() <= 57:
            var digit = UInt64(self.peek() - 48)
            if value > (UInt64.max - digit) // 10:
                raise Error("overflow")
            value = value * 10 + digit
            self.pos += 1
        return value

    def full_error(mut self) raises:
        self.token(123)
        var code = False
        var err_code = False
        var description = False
        for i in range(3):
            if i:
                self.token(44)
            var key = self.string()
            self.token(58)
            if key == "code" and not code and self.number() == 503:
                code = True
            elif key == "err_code" and not err_code and self.number() == 10077:
                err_code = True
            elif (
                key == "description"
                and not description
                and self.string() == "maximum messages exceeded"
            ):
                description = True
            else:
                raise Error("unrecognized rejection")
        self.token(125)

    def object(mut self, expected: String) raises -> PubAck:
        self.token(123)
        var stream = False
        var sequence = False
        var full = False
        var seq = UInt64(0)
        while True:
            var key = self.string()
            self.token(58)
            if key == "stream" and not stream and self.string() == expected:
                stream = True
            elif key == "seq" and not sequence:
                seq = self.number()
                sequence = True
            elif key == "error" and not full:
                self.full_error()
                full = True
            else:
                raise Error("unexpected field or stream")
            self.space()
            if self.peek() == 125:
                self.pos += 1
                break
            self.token(44)
        self.space()
        if self.pos == len(self.data) and stream and sequence:
            if not full and seq > 0:
                return PubAck(PubAck.CONFIRMED, seq)
            if full and seq == 0:
                return PubAck(PubAck.REJECTED, 0)
        return PubAck(PubAck.UNKNOWN, 0)


def parse_puback(reply: String, expected_stream: String) -> PubAck:
    """Parse puback for jetstream puback.

    Args:
        reply: Reply (String).
        expected_stream: Expected stream (String).

    Returns:
        The PubAck result of `parse_puback`.
    """
    var data = reply.as_bytes()
    if len(data) <= 2048 and expected_stream:
        try:
            var reader = _Reader(data, 0)
            return reader.object(expected_stream)
        except:
            pass
    return PubAck(PubAck.UNKNOWN, 0)

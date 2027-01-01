"""Bounded RS-framed JSON text decoder."""

from moeqio.codec.json_check import MAX_JSON_DEPTH, check_json


comptime MAX_TEXT_BYTES = 8192
"""Max text bytes for json sequence."""


struct JsonSequence(Movable):
    """Json sequence with _started, _failed, _recover, _skipping, _pending."""

    var _started: Bool
    var _failed: Bool
    var _recover: Bool
    var _skipping: Bool
    var _pending: List[UInt8]

    def __init__(out self, recover: Bool = False):
        """Initialize JsonSequence using the supplied configuration.

        Args:
            recover: Recover (Bool). Defaults to False.
        """
        self._recover = recover
        self._skipping = False
        self._started = False
        self._failed = False
        self._pending = List[UInt8]()

    def _record(mut self) raises -> List[UInt8]:
        if not self._pending or self._pending[len(self._pending) - 1] != 10:
            raise Error("JSON sequence record missing LF")
        _ = self._pending.pop()
        check_json(Span(self._pending), MAX_TEXT_BYTES, MAX_JSON_DEPTH)
        var text = self._pending^
        self._pending = List[UInt8]()
        return text^

    def feed(mut self, byte: UInt8) raises -> Optional[List[UInt8]]:
        """Return the preceding record at the next RS, never on internal LF.

        Args:
            byte: Byte (UInt8).

        Returns:
            The Optional[List[UInt8]] result of `feed`.

        Raises:
            Reported failures include: JSON sequence already failed; expected JSON sequence RS; JSON sequence record too large.
        """
        if self._failed:
            raise Error("JSON sequence already failed")
        if byte == 0x1E:
            if self._skipping:
                self._skipping = False
            elif self._started:
                if self._recover and not self._pending:
                    return None
                self._failed = not self._recover
                try:
                    var record = self._record()
                    self._failed = False
                    return record^
                except e:
                    self._pending = List[UInt8]()
                    raise e^

            self._started = True
        elif self._skipping:
            return None
        elif not self._started:
            self._failed = not self._recover
            self._skipping = self._recover
            raise Error("expected JSON sequence RS")
        elif len(self._pending) == MAX_TEXT_BYTES + 1 or (
            len(self._pending) == MAX_TEXT_BYTES and byte != 10
        ):
            self._failed = not self._recover
            self._skipping = self._recover
            self._pending = List[UInt8]()
            raise Error("JSON sequence record too large")
        else:
            self._pending.append(byte)
        return None

    def finish(deinit self) raises -> Optional[List[UInt8]]:
        """At EOF, validate and transfer the last record (none for empty input).

        Returns:
            The Optional[List[UInt8]] result of `finish`.

        Raises:
            Reported failures include: JSON sequence already failed.
        """
        if self._failed:
            raise Error("JSON sequence already failed")
        if (
            self._started
            and not self._skipping
            and (not self._recover or self._pending)
        ):
            return self._record()
        return None

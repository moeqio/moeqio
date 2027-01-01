"""Event stream: EventStream and encode_event."""

comptime MAX_EVENT_BYTES = 4096
"""Max event bytes for event stream."""


def encode_event(id: String, lines: List[String]) raises -> String:
    """Encode one default SSE message. Each input item is one data line.

    Args:
        id: Id (String).
        lines: Lines (List[String]).

    Returns:
        The String result of `encode_event`.

    Raises:
        Reported failures include: oversize ID or missing data; invalid SSE ID; event exceeds byte limit; expected a single data line.
    """
    # id prefix + LF + final blank line; each data prefix + LF costs 7.
    if id.byte_length() > MAX_EVENT_BYTES - 6 or not lines:
        raise Error("oversize ID or missing data")
    _check_text(id)
    if "\r" in id or "\n" in id or "\x00" in id:
        raise Error("invalid SSE ID")
    var size = 6 + id.byte_length()
    for line in lines:
        if line.byte_length() > MAX_EVENT_BYTES - size - 7:
            raise Error("event exceeds byte limit")
        _check_text(line)
        if "\r" in line or "\n" in line:
            raise Error("expected a single data line")
        size += 7 + line.byte_length()
    var event = String("id: ", id, "\n")
    for line in lines:
        event += String("data: ", line, "\n")
    return event + "\n"


def _check_text(text: String) raises:
    # Validate bytes even for strings originating at unsafe FFI boundaries.
    var need = 0
    var low = 128
    var high = 191
    for byte in text.as_bytes():
        var b = Int(byte)
        if need:
            if b < low or b > high:
                raise Error("invalid SSE UTF-8")
            need -= 1
            low = 128
            high = 191
        elif b < 128:
            continue
        elif 194 <= b <= 223:
            need = 1
        elif 224 <= b <= 239:
            need = 2
            if b == 224:
                low = 160
            elif b == 237:
                high = 159
        elif 240 <= b <= 244:
            need = 3
            if b == 240:
                low = 144
            elif b == 244:
                high = 143
        else:
            raise Error("invalid SSE UTF-8")
    if need:
        raise Error("invalid SSE UTF-8")


def _field(text: String) raises:
    _check_text(text)
    if "\r" in text or "\n" in text or "\x00" in text:
        raise Error("invalid SSE field")


def _lines[emit: Bool](mut frame: List[UInt8], text: String, prefix: String) -> Int:
    # Identical scan for preflight and writing. CRLF counts as one break.
    var size = prefix.byte_length() + 1
    comptime if emit:
        frame.extend(prefix.as_bytes())
    var cr = False
    for byte in text.as_bytes():
        if byte == 10 and cr:
            cr = False
            continue
        cr = byte == 13
        if cr or byte == 10:
            size += prefix.byte_length() + 1
            comptime if emit:
                frame.append(10)
                frame.extend(prefix.as_bytes())
        else:
            size += 1
            comptime if emit:
                frame.append(byte)
    comptime if emit:
        frame.append(10)
    return size


struct EventStream:
    """Stateless SSE encoder. Each result owns one complete UTF-8 frame."""

    def __init__(out self):
        """Create an encoder without opening a connection."""
        pass

    def encode(
        self, data: String, *, name: String = "", id: Optional[String] = None,
        retry_ms: Optional[Int] = None,
    ) raises -> List[UInt8]:
        """Encode one event, preserving empty lines. Omit id to inherit; empty resets.

        Args:
            data: Text with CR, LF or CRLF breaks.
            name: Empty for the default message event.
            id: Optional single-line cursor.
            retry_ms: Optional nonnegative reconnect hint in milliseconds.

        Returns:
            Owned bytes including the blank line.

        Raises:
            Invalid UTF-8, field, retry or frame exceeding MAX_EVENT_BYTES.
        """
        if data.byte_length() > MAX_EVENT_BYTES or name.byte_length() > MAX_EVENT_BYTES:
            raise Error("event exceeds byte limit")
        var frame = List[UInt8]()
        var size = 1 + _lines[False](frame, data, "data: ")
        if name:
            size += 8 + name.byte_length()
        if id:
            if id.value().byte_length() > MAX_EVENT_BYTES:
                raise Error("event exceeds byte limit")
            size += 5 + id.value().byte_length()
        if retry_ms:
            var n = retry_ms.value()
            if n < 0:
                raise Error("invalid SSE retry")
            size += 9
            while n >= 10:
                n //= 10
                size += 1
        if size > MAX_EVENT_BYTES:
            raise Error("event exceeds byte limit")
        _check_text(data)
        _field(name)
        if id:
            _field(id.value())
        frame.reserve(size)
        if name:
            frame.extend(String("event: ").as_bytes())
            frame.extend(name.as_bytes())
            frame.append(10)
        if id:
            frame.extend(String("id: ").as_bytes())
            frame.extend(id.value().as_bytes())
            frame.append(10)
        if retry_ms:
            frame.extend(String("retry: ", retry_ms.value(), "\n").as_bytes())
        _ = _lines[True](frame, data, "data: ")
        frame.append(10)
        return frame^

    def comment(self, text: String) raises -> List[UInt8]:
        """Encode a comment with one colon per line; no message is dispatched.

        Args:
            text: UTF-8 comment, including optional line breaks.

        Returns:
            Owned comment frame.

        Raises:
            Invalid UTF-8 or oversized frame.
        """
        if text.byte_length() > MAX_EVENT_BYTES:
            raise Error("event exceeds byte limit")
        var frame = List[UInt8]()
        var size = 1 + _lines[False](frame, text, ": ")
        if size > MAX_EVENT_BYTES:
            raise Error("event exceeds byte limit")
        _check_text(text)
        frame.reserve(size)
        _ = _lines[True](frame, text, ": ")
        frame.append(10)
        return frame^

    def heartbeat(self) raises -> List[UInt8]:
        """Return a heartbeat comment; the caller controls scheduling.

        Returns:
            Owned heartbeat frame.

        Raises:
            Propagates comment encoding errors.
        """
        return self.comment("heartbeat")

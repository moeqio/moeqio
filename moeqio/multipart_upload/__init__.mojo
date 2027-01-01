"""Bounded, buffered browser form subset. Only finish interprets framing."""
from moeqio.io.atomic_output import replace_bytes

comptime BODY_CAP = 65536
"""Body cap for multipart upload."""
comptime FILE_CAP = 61440
"""File cap for multipart upload."""


def _at(data: Span[UInt8, _], pos: Int, literal: String) -> Bool:
    var pattern = literal.as_bytes()
    if len(pattern) > len(data) - pos:
        return False
    for i in range(len(pattern)):
        if data[pos + i] != pattern[i]:
            return False
    return True


struct Form(Movable):
    """Form with _boundary, _body, _failed."""

    var _boundary: String
    var _body: List[UInt8]
    var _failed: Bool

    def __init__(out self, content_type: String) raises:
        """Initialize Form using the supplied configuration.

        Args:
            content_type: Content type (String).

        Raises:
            Reported failures include: expected multipart/form-data with boundary; unmatched boundary quote; invalid boundary length; unsupported boundary character.
        """
        var prefix = String("multipart/form-data; boundary=")
        if not content_type.startswith(prefix):
            raise Error("expected multipart/form-data with boundary")
        var value = content_type[byte = len(prefix.as_bytes()) :]
        if value.startswith('"'):
            var n = len(value.as_bytes())
            if n < 2 or not value.endswith('"'):
                raise Error("unmatched boundary quote")
            self._boundary = String(value[byte = 1 : n - 1])
        else:
            self._boundary = String(value)
        if not 1 <= len(self._boundary.as_bytes()) <= 70:
            raise Error("invalid boundary length")
        for byte in self._boundary.as_bytes():
            var b = Int(byte)
            if not (
                48 <= b <= 57
                or 65 <= b <= 90
                or 97 <= b <= 122
                or b == 45
                or b == 95
            ):
                raise Error("unsupported boundary character")
        self._body = List[UInt8]()
        self._failed = False

    def feed(mut self, data: Span[UInt8, _]) raises:
        """Feed for Form.

        Args:
            data: Data (Span[UInt8, _]).

        Raises:
            Reported failures include: body limit exceeded.
        """
        if self._failed or len(data) > BODY_CAP - len(self._body):
            self._failed = True
            raise Error("body limit exceeded")
        self._body.extend(data)

    def finish(var self) raises -> List[UInt8]:
        """Finish for Form.

        Returns:
            The List[UInt8] result of `finish`.

        Raises:
            Reported failures include: invalid opening delimiter; invalid part header; truncated part headers; expected a quoted filename; unexpected part header.
        """
        var data = Span(self._body)
        var opening = String("--", self._boundary, "\r\n")
        if self._failed or not _at(data, 0, opening):
            raise Error("invalid opening delimiter")
        var pos = len(opening.as_bytes())
        var disposition = String(
            'Content-Disposition: form-data; name="file"; filename="'
        )
        var typed = False
        var named = False
        while True:
            var start = pos
            while pos < len(data) and data[pos] != 13:
                if pos >= 4096 or not 32 <= Int(data[pos]) <= 126:
                    raise Error("invalid part header")
                pos += 1
            if not _at(data, pos, "\r\n"):
                raise Error("truncated part headers")
            var line = String(from_utf8=data[start:pos])
            pos += 2
            if not line:
                break
            if (
                not named
                and line.startswith(disposition)
                and line.endswith('"')
            ):
                var n = len(disposition.as_bytes())
                if (
                    len(line.as_bytes()) <= n + 1
                    or '"' in line[byte = n : len(line.as_bytes()) - 1]
                ):
                    raise Error("expected a quoted filename")
                named = True
            elif (
                not typed
                and line.startswith("Content-Type: ")
                and len(line.as_bytes()) > 14
            ):
                typed = True
            else:
                raise Error("unexpected part header")
        if not named:
            raise Error("missing file field")
        var marker = String("\r\n--", self._boundary)
        var first = pos
        while pos < len(data) and pos - first <= FILE_CAP:
            if data[pos] == 13 and _at(data, pos, marker):
                var end = pos + len(marker.as_bytes())
                if _at(data, end, "\r\n"):
                    raise Error("additional part")
                if _at(data, end, "--\r\n"):
                    if end + 4 != len(data):
                        raise Error("unexpected epilogue")
                    return List[UInt8](data[first:pos])
            pos += 1
        raise Error("file too large or missing closing delimiter")


def publish_file(
    content_type: String, body: Span[UInt8, _], destination: String
) raises -> Bool:
    """Malformed forms raise; False means publication failed. True means renamed.

    Args:
        content_type: Content type (String).
        body: Body (Span[UInt8, _]).
        destination: Destination (String).

    Returns:
        The Bool result of `publish_file`.

    Raises:
        Propagates errors from the underlying multipart upload operations.
    """
    var form = Form(content_type)
    form.feed(body)
    var file = form^.finish()
    try:
        replace_bytes(destination, file)
    except:
        return False
    return True

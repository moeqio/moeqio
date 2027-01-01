"""Bounded close-delimited HTTP body decoding; no headers or transport I/O."""


struct CloseBodyDecoder(Movable):
    """Close body decoder with _body, _limit, _closed, _failed."""

    var _body: List[UInt8]
    var _limit: Int
    var _closed: Bool
    var _failed: Bool

    def __init__(out self, max_body_bytes: Int) raises:
        """Initialize CloseBodyDecoder using the supplied configuration.

        Args:
            max_body_bytes: Max body bytes (Int).

        Raises:
            Reported failures include: negative close-delimited body limit.
        """
        if max_body_bytes < 0:
            raise Error("negative close-delimited body limit")
        self._body = []
        self._limit = max_body_bytes
        self._closed = False
        self._failed = False

    def feed(mut self, data: Span[UInt8, _]) raises -> Bool:
        """Borrow payload bytes. Empty spans are not EOF; errors are terminal.

        Args:
            data: Data (Span[UInt8, _]).

        Returns:
            The value of `self._closed`.

        Raises:
            Reported failures include: close body decoder already failed; bytes after EOF; close-delimited body limit exceeded.
        """
        if self._failed:
            raise Error("close body decoder already failed")
        if self._closed and len(data) != 0:
            self._failed = True
            raise Error("bytes after EOF")
        if len(data) > self._limit - len(self._body):
            self._failed = True
            raise Error("close-delimited body limit exceeded")
        self._body.extend(data)
        return self._closed

    def eof(mut self) raises:
        """Signal clean transport EOF, never a timeout, cancellation, or error.

        Raises:
            Reported failures include: close body decoder already failed.
        """
        if self._failed:
            raise Error("close body decoder already failed")
        self._closed = True

    def finish(var self) raises -> List[UInt8]:
        """Consume the decoder and release its owned bytes only after EOF.

        Returns:
            The List[UInt8] result of `finish`.

        Raises:
            Reported failures include: failed or incomplete close body.
        """
        if self._failed or not self._closed:
            raise Error("failed or incomplete close body")
        var body = self._body^
        self._body = []
        return body^

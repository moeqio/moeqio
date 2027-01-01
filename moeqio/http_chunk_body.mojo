"""Bounded, single-message HTTP chunk-body decoding; no headers or I/O."""
from ._http_chunked import _ChunkDecoder


struct ChunkBodyDecoder(Movable):
    """Chunk body decoder with _chunks, _body, _limit, _failed."""

    var _chunks: _ChunkDecoder
    var _body: List[UInt8]
    var _limit: Int
    var _failed: Bool

    def __init__(out self, max_body_bytes: Int) raises:
        """Initialize ChunkBodyDecoder using the supplied configuration.

        Args:
            max_body_bytes: Max body bytes (Int).

        Raises:
            Reported failures include: negative decoded body limit.
        """
        if max_body_bytes < 0:
            raise Error("negative decoded body limit")
        self._chunks = _ChunkDecoder()
        self._body = []
        self._limit = max_body_bytes
        self._failed = False

    def feed(mut self, data: Span[UInt8, _]) raises -> Bool:
        """Borrow bytes; return true at exact completion. Any error is terminal.

        Args:
            data: Data (Span[UInt8, _]).

        Returns:
            The Bool result of `feed`.

        Raises:
            Reported failures include: chunk body decoder already failed.
        """
        if self._failed:
            raise Error("chunk body decoder already failed")
        self._failed = True
        for b in data:
            self._chunks.feed(b, self._body, self._limit)
        self._failed = False
        return self._chunks.phase == _ChunkDecoder.DONE

    def finish(var self) raises -> List[UInt8]:
        """Consume this decoder; only a complete, valid body is released.

        Returns:
            The List[UInt8] result of `finish`.

        Raises:
            Reported failures include: failed or incomplete chunk body.
        """
        if self._failed or self._chunks.phase != _ChunkDecoder.DONE:
            raise Error("failed or incomplete chunk body")
        var body = self._body^
        self._body = []
        return body^

"""Bounded CRC-32/IEEE for accidental corruption detection, not authentication."""


struct CRC32:
    """Incremental checksum with a cumulative byte budget. No input is retained.
    """

    var _register: UInt32
    var _remaining: Int

    def __init__(out self, max_bytes: Int) raises:
        """Initialize CRC32 using the supplied configuration.

        Args:
            max_bytes: Max bytes (Int).

        Raises:
            Reported failures include: negative CRC-32 limit.
        """
        if max_bytes < 0:
            raise Error("negative CRC-32 limit")
        self._remaining = max_bytes
        self._register = 0xFFFFFFFF

    def remaining(self) -> Int:
        """Remaining for CRC32.

        Returns:
            The value of `self._remaining`.
        """
        return self._remaining

    def update[o: Origin[mut=False]](mut self, data: Span[UInt8, o]) raises:
        """Consume the entire chunk or reject it without changing state.

        Parameters:
            o: Origin of the borrowed storage.

        Args:
            data: Data (Span[UInt8, o]).

        Raises:
            Reported failures include: CRC-32 byte limit exceeded.
        """
        if len(data) > self._remaining:
            raise Error("CRC-32 byte limit exceeded")
        for byte in data:
            self._register ^= UInt32(byte)
            comptime for _ in range(8):
                var low = self._register & 1
                self._register >>= 1
                if low:
                    self._register ^= 0xEDB88320
        self._remaining -= len(data)

    def sum32(self) -> UInt32:
        """Return the current checksum without consuming or resetting the state.

        Returns:
            The UInt32 result of `sum32`.
        """
        return ~self._register


def checksum_ieee[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_bytes: Int) raises -> UInt32:
    """Checksum ieee for crc32.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_bytes: Max bytes (Int).

    Returns:
        The UInt32 result of `checksum_ieee`.

    Raises:
        Propagates errors from the underlying crc32 operations.
    """
    var state = CRC32(max_bytes)
    state.update(data)
    return state.sum32()

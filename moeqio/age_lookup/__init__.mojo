"""One retained GET on the Linux file-age endpoint (abstract SEQPACKET)."""
from std.ffi import c_int, external_call
from moeqio.live_stored_message import LookupResult


def age_lookup(name: String, seq: Int) raises -> LookupResult:
    """Age lookup for age lookup.

    Args:
        name: Name (String).
        seq: Seq (Int).

    Returns:
        The LookupResult result of `age_lookup`.

    Raises:
        Reported failures include: invalid age lookup arguments.
    """
    var key = name.as_bytes()
    if not (1 <= len(key) <= 107 and 1 <= seq <= 255):
        raise Error("invalid age lookup arguments")
    # sockaddr_un: native sa_family_t, NUL namespace marker, exact name bytes.
    var addr = List[UInt8](length=3 + len(key), fill=0)
    Pointer(to=addr[0]).unsafe_bitcast[UInt16]()[] = 1  # AF_UNIX
    for i in range(len(key)):
        addr[3 + i] = key[i]
    var fd = external_call["socket", c_int](
        c_int(1), c_int(5 | 0x80000 | 0x800), c_int(0)
    )
    if fd >= 0:
        try:
            if (
                external_call["connect", c_int](
                    fd, Pointer(to=addr[0]), UInt32(len(addr))
                )
                == 0
            ):
                return _get(fd, seq)
        finally:
            _ = external_call["close", c_int](fd)
    return LookupResult._absent(LookupResult.UNAVAILABLE)


def _get(fd: c_int, seq: Int) -> LookupResult:
    var req: List[UInt8] = [81, UInt8(seq)]
    if (
        external_call["send", Int](fd, Pointer(to=req[0]), 2, c_int(0x4000))
        == 2
    ):
        # Single pollfd: descriptor, POLLIN, revents. No reconnect or replay.
        var pollfd: List[Int32] = [Int32(fd), 0]
        Pointer(to=pollfd[1]).unsafe_bitcast[Int16]()[] = 1
        if (
            external_call["poll", c_int](
                Pointer(to=pollfd[0]), UInt(1), c_int(2000)
            )
            == 1
        ):
            var reply = List[UInt8](length=3, fill=0)
            # MSG_TRUNC returns the full packet length, rejecting valid prefixes.
            var n = external_call["recv", Int](
                fd, Pointer(to=reply[0]), 3, c_int(0x20)
            )
            if n == 1 and reply[0] == 78:
                return LookupResult._absent(LookupResult.MISSING)
            if n == 3 and reply[0] == 86 and Int(reply[1]) == seq:
                var payload: List[UInt8] = [reply[2]]
                return LookupResult(LookupResult.FOUND, String(), seq, payload^)
    return LookupResult._absent(LookupResult.UNAVAILABLE)

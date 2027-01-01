"""Linux positioned reads on borrowed regular file descriptors."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno


def read_at(fd: c_int, offset: Int64, count: Int) raises -> List[UInt8]:
    """Return up to count bytes without advancing or closing fd.

    Args:
        fd: Fd (c_int).
        offset: Offset (Int64).
        count: Count (Int).

    Returns:
        The List[UInt8] result of `read_at`.

    Raises:
        Reported failures include: offset and count must be nonnegative.
    """
    if offset < 0 or count < 0:
        raise Error("offset and count must be nonnegative")
    var data = List[UInt8](length=count, fill=0)
    while True:
        # Issue pread even for count=0: EBADF must not look like EOF.
        var n = external_call["pread", Int](
            fd, data.unsafe_ptr(), count, offset
        )
        if n >= 0:
            data.resize(n, 0)
            return data^
        var err = get_errno()
        if err != ErrNo.EINTR:
            raise Error(String("pread failed: ", err))

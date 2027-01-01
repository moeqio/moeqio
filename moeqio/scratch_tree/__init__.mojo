"""Scratch tree: with_scratch_tree."""

from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]


def with_scratch_tree[
    body: def(String) raises thin -> None
](parent: String) raises:
    """Run body with a fresh private directory under a trusted existing parent.

    The body owns the contents, not the root name. Finish all users of the
    directory before returning. Cleanup can raise; process loss is not covered.

    Parameters:
        body: Body (def(String) raises thin -> None).

    Args:
        parent: Parent (String).

    Raises:
        Reported failures include: expected a nonempty scratch parent without NUL.
    """
    if not parent or "\x00" in parent:
        raise Error("expected a nonempty scratch parent without NUL")
    var slot: Optional[_Handle] = None
    var rc = external_call["moeqio_scratch_open", c_int](
        String(parent, "\x00").as_bytes().unsafe_ptr(), Pointer(to=slot)
    )
    if rc:
        raise Error(String("scratch creation failed: errno ", Int(rc)))
    var owner = slot.take()
    try:
        var path = external_call["moeqio_scratch_path", _Handle](owner)
        body(String(unsafe_from_utf8_ptr=path))
    except err:
        rc = external_call["moeqio_scratch_close", c_int](owner)
        if rc:
            raise Error(
                String(err, "; scratch cleanup failed: errno ", Int(rc))
            )
        raise err^
    rc = external_call["moeqio_scratch_close", c_int](owner)
    if rc:
        raise Error(String("scratch cleanup failed: errno ", Int(rc)))

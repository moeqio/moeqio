"""Activated loopback entry: adopt_listener."""

from std.ffi import c_int, external_call


def adopt_listener() raises -> Int:
    """Take ownership of activation fd 3 at startup. Caller must close it.

    Returns:
        The Int result of `adopt_listener`.

    Raises:
        Reported failures include: invalid listener activation.
    """
    var fd = external_call["activated_loopback_listener", c_int]()
    if fd < 0:
        raise Error("invalid listener activation")
    return Int(fd)

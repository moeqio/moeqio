"""Supervisor ready: notify_ready."""

from std.ffi import c_int, external_call


def notify_ready() raises:
    """Send READY=1 to an absolute pathname NOTIFY_SOCKET; no-op if unset.

    Raises:
        Reported failures include: NOTIFY_SOCKET readiness failed, errno .
    """
    var error = external_call["supervisor_notify_ready", c_int]()
    if error:
        raise Error("NOTIFY_SOCKET readiness failed, errno ", Int(error))

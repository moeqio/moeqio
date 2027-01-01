"""Single cooperative executor; keep this owner at a stable address until join.
notify_one selects the oldest registered waiter; execution order after broadcast
is unspecified. Not thread-safe.
"""
from std.ffi import external_call


struct WakeCancellation(Movable):
    """One-shot, executor-local stop flag. Keep at a stable address until join.
    """

    var _cancelled: Int

    def __init__(out self):
        """Initialize WakeCancellation using the supplied configuration."""
        self._cancelled = 0

    def cancel(mut self):
        """Cancel for WakeCancellation."""
        self._cancelled = 1
        external_call["ms_notify", NoneType]()


struct StoredWake(Movable):
    """Stored wake with _tail, _permit."""

    # Pointer-sized private circular queue tail, opaque to Mojo (Linux LP64).
    var _tail: Int
    var _permit: Bool

    def __init__(out self):
        """Initialize StoredWake using the supplied configuration."""
        self._tail = 0
        self._permit = False

    def notify_one(mut self):
        """Notify one for StoredWake."""
        if not external_call["stored_wake_signal", Int](
            Pointer(to=self._tail), 0
        ):
            self._permit = True

    def notify_waiters(mut self):
        """Notify waiters for StoredWake."""
        _ = external_call["stored_wake_signal", Int](Pointer(to=self._tail), 1)

    def wait(mut self) -> Bool:
        """Child only: consume one grant, or return False on scope cancellation.

        Returns:
            The Bool result of `wait`.
        """
        if external_call["ms_cancelled", Int]():
            return False
        if self._permit:
            self._permit = False
            return True
        return Bool(
            external_call["stored_wake_arm", Int](Pointer(to=self._tail))
        )

    def wait_cancellable(mut self, ref stop: WakeCancellation) -> Bool:
        """On stop or scope cancellation before consumption, reissue only a
        selected notify_one. As in Tokio 1.48 Notify::drop_notified, a
        broadcast selection creates no credit for future waiters.

        Args:
            stop: Stop (WakeCancellation).

        Returns:
            The Bool result of `wait_cancellable`.
        """
        if stop._cancelled or external_call["ms_cancelled", Int]():
            return False
        if self._permit:
            self._permit = False
            return True
        var grant = external_call["stored_wake_arm_cancellable", Int](
            Pointer(to=self._tail), Pointer(to=stop._cancelled)
        )
        if grant < 0:
            self.notify_one()
        return grant == 1

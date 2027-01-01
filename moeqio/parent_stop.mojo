"""Linux executor-local parent stop. A stop is a signal, not a scope exit."""
from std.ffi import external_call
from std.memory import ArcPointer


@fieldwise_init
struct _FD(Movable):
    var fd: Int32

    def __deinit__(deinit self):
        _ = external_call["close", Int32](self.fd)


@fieldwise_init
struct _State(Movable):
    var wake: _FD
    var stopped: Bool


@fieldwise_init
struct DerivedStop(Copyable, Movable):
    """Derived stop with _state."""

    var _state: ArcPointer[_State]

    def stopped(self) -> Bool:
        """Stopped for DerivedStop.

        Returns:
            The Bool result of `stopped`.
        """
        return self._state[].stopped

    def wait_readable(self, fd: Int) raises -> Bool:
        """True for input, False only for parent stop. Borrow a pollable FD.

        Args:
            fd: Fd (Int).

        Returns:
            The Bool result of `wait_readable`.

        Raises:
            Reported failures include: cannot create stop-aware wait; cannot subscribe stop-aware wait; worker input unavailable.
        """
        if self.stopped():
            return False
        var ep = external_call["epoll_create1", Int32](
            Int32(0x80000)
        )  # CLOEXEC
        if ep < 0:
            raise Error("cannot create stop-aware wait")
        var owner = _FD(ep)
        # EPOLL_CTL_ADD reads events (EPOLLIN) and opaque user data. Zero
        # the whole record including padding on packed and aligned Linux ABIs.
        var record = SIMD[DType.uint32, 4](1, 0, 0, 0)
        for i in range(2):
            var source = Int32(fd) if i == 0 else self._state[].wake.fd
            if (
                external_call["epoll_ctl", Int32](
                    ep, Int32(1), source, Pointer(to=record)
                )
                != 0
            ):
                raise Error("cannot subscribe stop-aware wait")
        var ready = external_call["ms_wait_fd", Int](Int(owner.fd), 0)
        _ = owner^  # Keep the epoll descriptor open across suspension.
        if ready != 1:
            raise Error("worker input unavailable")
        return not self.stopped()


struct ParentStop(Movable):
    """Parent stop with _state."""

    var _state: ArcPointer[_State]

    def __init__(out self) raises:
        """Initialize ParentStop using the supplied configuration.

        Raises:
            Reported failures include: cannot create parent signal.
        """
        var fd = external_call["eventfd", Int32](UInt32(0), Int32(0x80000))
        if fd < 0:
            raise Error("cannot create parent signal")
        self._state = ArcPointer(_State(_FD(fd), False))

    def derive(self) -> DerivedStop:
        """Derive for ParentStop.

        Returns:
            The DerivedStop result of `derive`.
        """
        return DerivedStop(self._state.copy())

    def cancel(self) raises:
        """Cancel for ParentStop.

        Raises:
            Reported failures include: cannot signal parent stop.
        """
        if not self._state[].stopped:
            # Never consume the counter: every subscribed wait stays ready.
            if (
                external_call["eventfd_write", Int32](
                    self._state[].wake.fd, UInt64(1)
                )
                != 0
            ):
                raise Error("cannot signal parent stop")
            self._state[].stopped = True

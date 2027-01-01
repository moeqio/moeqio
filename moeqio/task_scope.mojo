"""Structured scope over the private ms_* backend (LP64 C ABI).

    from moeqio.task_scope import task_scope, task_fail

    def produce(arg: Int) abi("C"):
        if arg < 0:
            task_fail()
            return

    def validate(arg: Int) raises:
        if arg < 0:
            raise Error("negative")

    def run() raises:
        with task_scope() as tasks:
            tasks.spawn(produce, 42)
            tasks.spawn_raising[validate](42)
            var result = tasks.spawn_tracked(validate, 42)
            if result.handle:
                tasks.wait_exited(result.handle.value())
            else:
                var original = result.rejected.take()

Tracked spawn accepts a named thin worker and an owned argument, including
move-only values. On rejection no child starts. Wait is root-only and can run
other children. It returns after the target is reaped, without sealing admission.
An already-reaped handle may be waited again in its live, uncancelled scope.
A stale/foreign handle or child-side wait raises "invalid child wait". A failed
scope reports the first child cause (possibly a sibling); cancellation without
a recorded failure raises "task scope cancelled". Wait has no timeout and
cannot make a deadlocked worker exit.

Use top-level functions, not capturing closures. The Int is passed by value;
passing an address does not transfer ownership. Use tasks only in its body.
Normal exit joins and reports the first observed child failure, with its
one-based spawn ordinal if text is available. Exceptional exit cancels, joins, and closes,
then propagates the body error even if a child also failed.
"""

from std.ffi import external_call
from std.memory import Layout, alloc


comptime TaskEntry = def(Int) abi("C") thin -> None
"""Taskentry for task scope."""


comptime _RaisingEntry = def(Int) raises thin -> None


@fieldwise_init
struct _RequestBinding(Movable):
    var value: String

    def __enter__(self) raises:
        var data = self.value.as_bytes()
        if not external_call["ms_request_push", Int](
            data.unsafe_ptr(), len(data)
        ):
            raise Error("request binding unavailable")

    def __exit__(self):
        external_call["ms_request_pop", NoneType]()

    def __exit__(self, err: Error) -> Bool:
        self.__exit__()
        return False


def bind_request_id(var value: String) -> _RequestBinding:
    """Within task_scope, bind for a with-block; new children capture at spawn.

    Args:
        value: Value (String) transferred to the callee.

    Returns:
        The _RequestBinding result of `bind_request_id`.
    """
    return _RequestBinding(value^)


def current_request_id() -> Optional[String]:
    """Owned snapshot of this child's (or root's) ID. None when unbound.

    Returns:
        The Optional[String] result of `current_request_id`.
    """
    var length = 0
    var addr = external_call["ms_request_get", Int](Pointer(to=length))
    if not addr:
        return None
    var ptr = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)
    return Optional(
        String(
            StringSpan(unsafe_from_utf8=Span(unsafe_ptr=ptr, length=length))
        )
    )


def task_fail():
    """Mark the current child failed. Return from the callback after calling."""
    external_call["ms_fail", NoneType]()


def task_fail_with_text(text: String):
    """Record a child failure; the backend copies the UTF-8 before returning.

    Args:
        text: Text (String).
    """
    var bytes = text.as_bytes()
    external_call["ms_fail_with_text", NoneType](bytes.unsafe_ptr(), len(bytes))


def _invoke[entry: _RaisingEntry](arg: Int) abi("C"):
    try:
        entry(arg)
    except e:
        task_fail_with_text(String(e))


@fieldwise_init
struct _Call[T: Movable & Deinitable](Movable):
    var worker: def(var Self.T) raises thin -> None
    var argument: Optional[Self.T]


def _run_call[T: Movable & Deinitable](addr: Int) abi("C"):
    var ptr = Pointer[_Call[T], MutUntrackedOrigin](unsafe_from_address=addr)
    var call = ptr.unsafe_take_pointee()
    ptr.unsafe_free()
    try:
        call.worker(call.argument.take())
    except e:
        task_fail_with_text(String(e))


def _child_error() -> String:
    # Copy while the scope still owns the failure text. Wait can observe a
    # sibling's failure rather than the target's; use the recorded ordinal.
    var ordinal = 0
    var length = 0
    var text = external_call["ms_failure_text", Int](
        Pointer(to=ordinal), Pointer(to=length)
    )
    if text:
        var ptr = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=text)
        var detail = StringSpan(
            unsafe_from_utf8=Span(unsafe_ptr=ptr, length=length)
        )
        return String("child task #", ordinal, " failed: ", detail)
    if ordinal > 0:
        return String("child task failed")
    return String("task scope cancelled")


@fieldwise_init
struct ChildHandle(Copyable, Movable):
    """Scope-bound identity, not a task result or a cancellation token."""

    var _key: Int
    var _ordinal: Int


@fieldwise_init
struct TrackedSpawn[T: Movable & Deinitable](Movable):
    """Exactly one field is populated on return: handle or original value.

    Parameters:
        T: Element type.
    """

    var handle: Optional[ChildHandle]
    """Handle for TrackedSpawn."""
    var rejected: Optional[Self.T]
    """Rejected for TrackedSpawn."""


@fieldwise_init
struct ScopeSignal(Copyable, Movable):
    """Read-only cancellation observation on the scope's owning executor.

    May be retained after exit: ended scope keys are never reused.
    Does not retain children, wake a waiter, or authorize cancellation.
    """

    var _key: Int

    def cancelled(self) -> Bool:
        """Cancelled for ScopeSignal.

        Returns:
            The Bool result of `cancelled`.
        """
        return self._key != external_call["ms_scope_key", Int]() or Bool(
            external_call["ms_cancelled", Int]()
        )


@fieldwise_init
struct _Tasks(Copyable, Movable):
    var _key: Int

    def try_set_limit(self, limit: Int) -> Bool:
        """Change width only on the open, uncancelled root with no live children.

        A nonpositive limit or invalid state returns False without changing width.
        """
        return Bool(external_call["ms_try_set_limit", Int](self._key, limit))

    def signal(self) -> ScopeSignal:
        return ScopeSignal(self._key)

    def _active(self) -> Bool:
        return (
            self._key > 0 and self._key == external_call["ms_scope_key", Int]()
        )

    def spawn[
        T: Movable & Deinitable
    ](
        self, worker: def(var T) raises thin -> None, var argument: T
    ) -> Optional[T]:
        """Start a named worker; None means accepted, rejection returns the argument.
        """
        if not self._active():
            return Optional(argument^)
        var ptr = alloc(Layout[_Call[T]].single()).unsafe_leak()
        ptr.unsafe_write(_Call[T](worker, Optional(argument^)))
        if external_call["ms_spawn", Int](_run_call[T], Int(ptr)):
            return None
        var call = ptr.unsafe_take_pointee()
        ptr.unsafe_free()
        return Optional(call.argument.take())

    def spawn_tracked[
        T: Movable & Deinitable
    ](
        self, worker: def(var T) raises thin -> None, var argument: T
    ) -> TrackedSpawn[T]:
        """Start a named thin worker. On rejection, use result.rejected.take().
        """
        if not self._active():
            return TrackedSpawn[T](None, Optional(argument^))
        var ptr = alloc(Layout[_Call[T]].single()).unsafe_leak()
        ptr.unsafe_write(_Call[T](worker, Optional(argument^)))
        var ordinal = external_call["ms_spawn_tracked", Int](
            _run_call[T], Int(ptr)
        )
        if ordinal > 0:
            return TrackedSpawn[T](
                Optional(ChildHandle(self._key, ordinal)), None
            )
        var call = ptr.unsafe_take_pointee()
        ptr.unsafe_free()
        return TrackedSpawn[T](None, Optional(call.argument.take()))

    def wait_exited(self, handle: ChildHandle) raises:
        """Root only. Drive siblings until the named child exits; do not join the scope.
        """
        if not self._active() or self._key != handle._key:
            raise Error("invalid child wait")
        var status = external_call["ms_wait_child", Int](
            self._key, handle._ordinal
        )
        if status == 1:
            return
        if status == 0:
            raise Error(_child_error())
        raise Error("invalid child wait")

    def spawn_raising[entry: _RaisingEntry](self, arg: Int) raises:
        self.spawn(_invoke[entry], arg)

    def spawn(self, entry: TaskEntry, arg: Int) raises:
        if not self._active() or not external_call["ms_spawn", Int](entry, arg):
            raise Error("task spawn rejected")


@fieldwise_init
struct _Scope(Movable):
    var limit: Int

    def __enter__(self) raises -> _Tasks:
        if not external_call["ms_open", Int](self.limit):
            raise Error("task scope unavailable")
        return _Tasks(external_call["ms_scope_key", Int]())

    def __exit__(self) raises:
        var ok = external_call["ms_join", Int]()
        if not ok:
            var message = _child_error()
            external_call["ms_close", NoneType]()
            raise Error(message^)
        external_call["ms_close", NoneType]()

    def __exit__(self, err: Error) -> Bool:
        external_call["ms_cancel", NoneType]()
        _ = external_call["ms_join", Int]()
        external_call["ms_close", NoneType]()
        return False


def task_scope(limit: Int = 64) -> _Scope:
    """Create a scope that joins children on exit and cancels them on exceptional exit.

    Args:
        limit: Upper bound for the operation. Defaults to 64.

    Returns:
        A context manager. Enter with `with task_scope() as tasks:`.
        Normal exit waits for every child and reports child failures.
    """
    return _Scope(limit)
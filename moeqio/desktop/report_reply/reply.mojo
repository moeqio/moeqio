"""One asynchronous report per WebKit message channel."""
from std.ffi import external_call, c_int
from std.memory import Layout, alloc


@fieldwise_init
struct _State(Movable):
    var manager: Int
    var user: Int
    var handler: Int
    var revoked: Bool
    var job: Int
    var reply: Int
    var context: Int
    var thread: Int
    var idle: UInt32


comptime _P = Pointer[_State, MutUntrackedOrigin]
comptime _Launch = def(Int) thin -> Int


def _error(reply: Int, text: String):
    external_call["webkit_script_message_reply_return_error_message", NoneType](
        reply, String(text, "\x00").as_bytes().unsafe_ptr()
    )


def _send(reply: Int, value: Int):
    external_call["webkit_script_message_reply_return_value", NoneType](
        reply, value
    )
    external_call["g_object_unref", NoneType](value)


def _complete(p: _P, stop: Bool, ack: Bool):
    if stop:
        external_call["g_subprocess_force_exit", NoneType](p[].job)
    var result = external_call["g_thread_join", Int](p[].thread)
    if stop:
        _ = external_call["g_source_remove", c_int](p[].idle)
    var reply = p[].reply
    var ctx = p[].context
    external_call["g_object_unref", NoneType](p[].job)
    p[].job = 0
    p[].thread = 0
    p[].idle = 0
    p[].reply = 0
    p[].context = 0
    if ack:
        _send(reply, external_call["jsc_value_new_null", Int](ctx))
    elif not stop:
        if result:
            _send(
                reply, external_call["jsc_value_new_string", Int](ctx, result)
            )
        else:
            _error(reply, "Report failed")
    external_call["g_free", NoneType](result)
    external_call["webkit_script_message_reply_unref", NoneType](reply)
    external_call["g_object_unref", NoneType](ctx)


def _finish(addr: Int) abi("C") -> c_int:
    _complete(_P(unsafe_from_address=addr), False, False)
    return 0


def _collect(addr: Int) abi("C") -> Int:
    var p = _P(unsafe_from_address=addr)
    var text = Int(0)
    var ok = external_call["g_subprocess_communicate_utf8", c_int](
        p[].job, Int(0), Int(0), Pointer(to=text), Int(0), Int(0)
    )
    if not ok or not external_call["g_subprocess_get_successful", c_int](
        p[].job
    ):
        _ = external_call["g_subprocess_wait", c_int](p[].job, Int(0), Int(0))
        external_call["g_free", NoneType](text)
        text = 0
    p[].idle = external_call["g_idle_add", UInt32](_finish, addr)
    return text


def _request[
    launch: _Launch
](manager: Int, value: Int, reply: Int, addr: Int) abi("C") -> c_int:
    var p = _P(unsafe_from_address=addr)
    var ctx = external_call["jsc_value_get_context", Int](value)
    if not p[].revoked and external_call["jsc_value_is_string", c_int](value):
        var s = external_call["jsc_value_to_string_as_bytes", Int](value)
        var n = Int(0)
        var data = external_call["g_bytes_get_data", Int](s, Pointer(to=n))
        var cancel = (
            n == 6
            and external_call["memcmp", c_int](
                data, String("cancel").as_bytes().unsafe_ptr(), n
            )
            == 0
        )
        external_call["g_bytes_unref", NoneType](s)
        if cancel:
            if p[].job:
                _complete(p, True, True)
            _send(reply, external_call["jsc_value_new_null", Int](ctx))
            return 1
    if (
        p[].revoked
        or p[].job
        or not external_call["jsc_value_is_null", c_int](value)
    ):
        _error(reply, "Report unavailable")
        return 1
    p[].job = launch(p[].user)
    if not p[].job:
        _error(reply, "Report failed")
        return 1
    p[].reply = external_call["webkit_script_message_reply_ref", Int](reply)
    p[].context = external_call["g_object_ref", Int](ctx)
    p[].thread = external_call["g_thread_new", Int](Int(0), _collect, addr)
    return 1


struct ReportReply[launch: _Launch](Movable):
    """Own the GTK signal and one child. Keep the manager alive until drop.

    Parameters:
        launch: Start a collector for the context, returning its owned handle or zero.
    """

    var _state: _P

    def __init__(out self, manager: Int, channel: String, user: Int):
        """Bind a registered reply channel. Launch transfers a stdout-piped GSubprocess or zero.

        Args:
            manager: Borrowed WebKit user content manager.
            channel: Registered message channel name.
            user: Context passed to launch.
        """
        var p = alloc(Layout[_State].single()).unsafe_leak()
        p.unsafe_write(_State(manager, user, 0, False, 0, 0, 0, 0, 0))
        var signal = String(
            "script-message-with-reply-received::", channel, "\x00"
        )
        p[].handler = external_call["g_signal_connect_data", Int](
            manager,
            signal.as_bytes().unsafe_ptr(),
            _request[Self.launch],
            Int(p),
            Int(0),
            c_int(0),
        )
        self._state = p

    def revoke(self):
        """Permanently refuse requests and join any collector without delivery.
        """
        self._state[].revoked = True
        if self._state[].job:
            _complete(self._state, True, False)

    def __deinit__(deinit self):
        """Revoke delivery, join outstanding work and disconnect the signal."""
        self.revoke()
        external_call["g_signal_handler_disconnect", NoneType](
            self._state[].manager, self._state[].handler
        )
        _ = self._state.unsafe_take_pointee()
        self._state.unsafe_free()

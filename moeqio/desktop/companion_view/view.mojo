"""Pin a trusted configuration view to an exact GET destination."""
from std.ffi import external_call, c_int
from std.memory import Layout, alloc

comptime _Read = def(Int) raises thin -> Tuple[String, String]


@fieldwise_init
struct _View(Movable):
    var parent: Int
    var view: Int
    var destination: String
    var refresh: Bool
    var user: Int
    var window: Int
    var handler: Int


comptime _P = Pointer[_View, MutUntrackedOrigin]
comptime _Bytes = Pointer[UInt8, MutUntrackedOrigin]


def _text[read: _Read](user: Int) -> String:
    try:
        var pair = read(user)
        return String(
            "Read budget (ms): ",
            pair[0] if pair[0] else "Not set",
            "\nMaximum in flight: ",
            pair[1] if pair[1] else "Not set",
            "\x00",
        )
    except:
        return "Current configuration unavailable.\x00"


def _destroyed(window: Int, addr: Int) abi("C"):
    _P(unsafe_from_address=addr)[].window = 0


def _open[read: _Read](p: _P):
    var w = p[].window
    if w:
        if p[].refresh:
            var label = external_call["gtk_bin_get_child", Int](w)
            external_call["gtk_label_set_text", NoneType](
                label, _text[read](p[].user).as_bytes().unsafe_ptr()
            )
        external_call["gtk_window_present", NoneType](w)
        return
    w = external_call["gtk_window_new", Int](c_int(0))
    p[].window = w
    external_call["gtk_window_set_title", NoneType](
        w, String("Current configuration\x00").as_bytes().unsafe_ptr()
    )
    external_call["gtk_window_set_transient_for", NoneType](w, p[].parent)
    external_call["gtk_window_set_destroy_with_parent", NoneType](w, c_int(1))
    external_call["gtk_window_set_default_size", NoneType](
        w, c_int(320), c_int(140)
    )
    _ = external_call["g_signal_connect_data", Int](
        w,
        String("destroy\x00").as_bytes().unsafe_ptr(),
        _destroyed,
        Int(p),
        Int(0),
        c_int(0),
    )
    var label = external_call["gtk_label_new", Int](
        _text[read](p[].user).as_bytes().unsafe_ptr()
    )
    external_call["gtk_container_add", NoneType](w, label)
    external_call["gtk_widget_show_all", NoneType](w)


def _eq(addr: Int, s: String) -> Bool:
    return (
        addr != 0
        and String(unsafe_from_utf8_ptr=_Bytes(unsafe_from_address=addr)) == s
    )


def _policy[
    read: _Read
](view: Int, decision: Int, kind: c_int, addr: Int) abi("C") -> c_int:
    # Navigation=0, new window=1. Leave response decisions alone.
    if kind != 0 and kind != 1:
        return 0
    var p = _P(unsafe_from_address=addr)
    var action = external_call[
        "webkit_navigation_policy_decision_get_navigation_action", Int
    ](decision)
    var req = external_call["webkit_navigation_action_get_request", Int](action)
    var exact = _eq(
        external_call["webkit_uri_request_get_uri", Int](req), p[].destination
    ) and _eq(
        external_call["webkit_uri_request_get_http_method", Int](req), "GET"
    )
    if kind == 0 and exact:
        return 0
    external_call["webkit_policy_decision_ignore", NoneType](decision)
    if (
        kind == 1
        and exact
        and _eq(
            external_call["webkit_web_view_get_uri", Int](view), p[].destination
        )
        and external_call["webkit_navigation_action_is_user_gesture", c_int](
            action
        )
        and external_call[
            "webkit_navigation_action_get_navigation_type", c_int
        ](action)
        == 0
    ):
        _open[read](p)
    return 1


struct Companion[read: _Read](Movable):
    """GTK-thread connection. Drop before releasing the parent and view.

    Parameters:
        read: Read budget and slots from the supplied context.
    """

    var _state: _P

    def __init__(
        out self,
        view: Int,
        parent: Int,
        var destination: String,
        user: Int,
        refresh_on_present: Bool = False,
    ):
        """Read (budget, slots) on creation, optionally again on presentation.

        Args:
            view: Borrowed WebKit view receiving navigation decisions.
            parent: Borrowed GTK parent window.
            destination: Navigation URI that presents the companion.
            user: Context passed to read.
            refresh_on_present: Read again when presenting an existing window.
        """
        var p = alloc(Layout[_View].single()).unsafe_leak()
        p.unsafe_write(
            _View(parent, view, destination^, refresh_on_present, user, 0, 0)
        )
        p[].handler = external_call["g_signal_connect_data", Int](
            view,
            String("decide-policy\x00").as_bytes().unsafe_ptr(),
            _policy[Self.read],
            Int(p),
            Int(0),
            c_int(0),
        )
        self._state = p

    def __deinit__(deinit self):
        """Disconnect navigation and destroy any remaining companion window."""
        var p = self._state
        # GTK destroy can disconnect signals before the last view ref drops.
        if external_call["g_signal_handler_is_connected", c_int](
            p[].view, p[].handler
        ):
            external_call["g_signal_handler_disconnect", NoneType](
                p[].view, p[].handler
            )
        if p[].window:
            external_call["gtk_widget_destroy", NoneType](p[].window)
        _ = p.unsafe_take_pointee()
        p.unsafe_free()

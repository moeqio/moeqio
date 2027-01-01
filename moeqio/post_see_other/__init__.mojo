"""One-shot POST followed only by a same-origin 303 result GET."""
from moeqio.http_request_writer import encode_request
from moeqio.http_response_reader import WireResponse
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.net.loop_response import read_response_until
from moeqio.net.loop_serving import write_all_until


def _exchange(
    fd: Int, request: List[UInt8], deadline: Int
) raises -> WireResponse:
    # Own the connected fd for exactly one exchange; never retry either method.
    try:
        if not write_all_until(fd, request, deadline):
            raise Error("request write failed")
        return read_response_until(fd, deadline, False, True, True)
    finally:
        close_loopback(fd)


def post_see_other(
    port: Int, target: String, body: List[UInt8], budget_ms: Int
) raises -> List[UInt8]:
    """Submit once from a task_scope child and return the complete 200 result.

    Args:
        port: Port (Int).
        target: Target (String).
        body: Body (List[UInt8]).
        budget_ms: Budget ms (Int).

    Returns:
        The List[UInt8] result of `post_see_other`.

    Raises:
        Reported failures include: expected positive budget; 303 missing Location.
    """
    if budget_ms <= 0:
        raise Error("expected positive budget")
    var deadline = loop_deadline_ms(budget_ms)
    var post = encode_request("POST", target, "127.0.0.1", port, body)
    var fd = connect_loopback_until(port, deadline)
    var response: WireResponse
    try:
        response = _exchange(fd, post, deadline)
    except e:
        raise Error(String("submission outcome unknown: ", e))
    if response.status != 303:
        if 400 <= response.status < 500:
            raise Error(String("submission rejected: HTTP ", response.status))
        raise Error(
            String("unexpected submission status: HTTP ", response.status)
        )

    try:
        if "location" not in response.headers:
            raise Error("303 missing Location")
        # The encoder validates origin-form before connect; never parse a new authority.
        var get = encode_request(
            "GET", response.headers["location"], "127.0.0.1", port, []
        )
        var result = _exchange(
            connect_loopback_until(port, deadline), get, deadline
        )
        if result.status != 200:
            raise Error(String("HTTP ", result.status))
        return result.body.copy()
    except e:
        raise Error(String("result retrieval failed: ", e))

from std.sys import argv
from moeqio.io.atomic_output import replace_bytes
from moeqio.http_request_writer import (
    encode_request,
    encode_server_options,
    MAX_BODY_BYTES,
)
from moeqio.http_response_reader import WireResponse
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.net.loop_response import read_response_until
from moeqio.net.loop_serving import write_all_until
from moeqio.task_scope import task_scope


def exchange(port: Int) raises:
    var args = argv()
    var budget = Int(String(args[2]))
    if budget < 1 or budget > 60000:
        raise Error("budget must be 1..60000 ms")
    var head_only = False
    var data = List[UInt8]()
    var allow_chunked = len(args) == 5 and args[4] == "--chunked"
    # Ordinary GET requests Connection: close. For an otherwise unframed
    # response, only orderly EOF under the original deadline completes it.
    var allow_close = len(args) == 4 or (
        len(args) == 5 and args[4] == "--close-delimited"
    )
    var server_options = len(args) == 5 and args[4] == "--server-options"
    if server_options:
        data = encode_server_options(port)
        allow_close = True
    elif len(args) == 4 or allow_chunked or allow_close:
        # The legacy CLI has a byte-for-byte wire contract.
        var request = String(
            "GET /sample HTTP/1.1\r\nHost: 127.0.0.1:",
            port,
            "\r\nConnection: close\r\n\r\n",
        )
        data.extend(request.as_bytes())
    else:
        var body = List[UInt8]()
        head_only = args[4] == "HEAD"
        if not head_only:
            with open(String(args[6]), "r") as src:
                body = src.read_bytes(MAX_BODY_BYTES + 1)
        data = encode_request(
            String(args[4]), String(args[5]), "127.0.0.1", port, body
        )
    var deadline = loop_deadline_ms(budget)
    var fd = connect_loopback_until(port, deadline)
    var response: WireResponse
    try:
        if not write_all_until(fd, data, deadline):
            raise Error("write timed out")
        response = read_response_until(
            fd,
            deadline,
            head_only,
            allow_chunked,
            allow_close,
            finish_204=len(args) == 4,
        )
    finally:
        close_loopback(fd)
    replace_bytes(String(args[3]), response.body)
    print(response.status)


def main() raises:
    var args = argv()
    if not (
        len(args) == 4
        or (
            len(args) == 5
            and (
                args[4] == "--chunked"
                or args[4] == "--close-delimited"
                or args[4] == "--server-options"
            )
        )
        or (len(args) == 6 and args[4] == "HEAD")
        or (len(args) == 7 and args[4] == "POST")
    ):
        raise Error(
            "usage: http_fetch PORT BUDGET_MS OUTPUT [--chunked |"
            " --close-delimited | --server-options | HEAD TARGET | POST TARGET"
            " BODY_FILE]"
        )
    var port = Int(String(args[1]))
    if port < 1 or port > 65535:
        raise Error("port must be 1..65535")
    with task_scope(limit=1) as tasks:
        tasks.spawn_raising[exchange](port)

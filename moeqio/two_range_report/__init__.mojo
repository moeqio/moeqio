"""HTTP range responses for the fixed binary 0..255 report."""
from moeqio.range_download import Selection, select_range

from moeqio.range_validator import matches_if_range

comptime SIZE = 256
"""Size for two range report."""
# SHA-256 of the immutable sequence of octets 0..255.
comptime ETAG = (
    '"40aff2e9d2d8922e47afd4648e6967497158785fbd1da870e7110266bf944880"'
)
"""Etag for two range report."""
# No slice of the fixed representation contains this delimiter.
comptime BOUNDARY = "moeqio-report-parts"
"""Boundary for two range report."""


def _before(a: String, b: String) -> Bool:
    # Compare validated decimal offsets before clipping; no Int overflow.
    var left = a.lstrip("0")
    var right = b.lstrip("0")
    return left.byte_length() < right.byte_length() or (
        left.byte_length() == right.byte_length() and left < right
    )


def _closed(spec: String) raises -> Selection:
    if not spec or spec.startswith("-") or spec.endswith("-"):
        raise Error("expected closed range")
    return select_range(String("bytes=", spec), SIZE)


def _append_slice(mut body: List[UInt8], part: Selection):
    for i in range(part.start, part.stop):
        body.append(UInt8(i))


def _response(
    status: Int, fields: String, var body: List[UInt8]
) -> List[UInt8]:
    var head = String(
        "HTTP/1.1 ",
        status,
        " \r\nConnection: close\r\n",
        fields,
        "Content-Length: ",
        len(body),
        "\r\n\r\n",
    )
    var wire = List[UInt8]()
    wire.extend(head.as_bytes())
    wire.extend(body^)
    return wire^


def report_response(
    method: String,
    target: String,
    field: Optional[String],
    if_range: Optional[String] = None,
) -> List[UInt8]:
    """Report response for two range report.

    Args:
        method: HTTP request method.
        target: Target (String).
        field: Field (Optional[String]).
        if_range: If range (Optional[String]). Defaults to None.

    Returns:
        The List[UInt8] result of `report_response`.
    """
    var body = List[UInt8]()
    if target != "/report":
        return _response(404, "", body^)
    if method != "GET":
        return _response(405, "Allow: GET\r\n", body^)
    var binary = String("Content-Type: application/octet-stream\r\n")
    var tag_header = String("ETag: ", ETAG, "\r\n")
    if not field or (if_range and not matches_if_range(if_range.value(), ETAG)):
        _append_slice(body, Selection(200, 0, SIZE))
        return _response(200, tag_header + binary, body^)
    var ranges = field.value()
    var comma = ranges.find(",").or_else(-1)
    if not ranges.lower().startswith("bytes=") or comma < 6:
        return _response(400, "", body^)
    var left = String(ranges[byte=6:comma].rstrip(" \t"))
    var right = String(ranges[byte = comma + 1 :].lstrip(" \t"))
    try:
        var first = _closed(left)
        var second = _closed(right)
        if not _before(
            String(left[byte = left.find("-").or_else(-1) + 1 :]),
            String(right[byte = : right.find("-").or_else(-1)]),
        ):
            return _response(400, "", body^)
        if first.status == 416:
            return _response(
                416,
                String("Content-Range: ", first.content_range(SIZE), "\r\n"),
                body^,
            )
        if second.status == 416:
            _append_slice(body, first)
            return _response(
                206,
                tag_header
                + binary
                + String("Content-Range: ", first.content_range(SIZE), "\r\n"),
                body^,
            )
        for part in [first^, second^]:
            body.extend(
                String(
                    "--",
                    BOUNDARY,
                    "\r\n",
                    binary,
                    "Content-Range: ",
                    part.content_range(SIZE),
                    "\r\n\r\n",
                ).as_bytes()
            )
            _append_slice(body, part)
            body.extend(String("\r\n").as_bytes())
        body.extend(String("--", BOUNDARY, "--\r\n").as_bytes())
        return _response(
            206,
            String(
                tag_header,
                "Content-Type: multipart/byteranges; boundary=",
                BOUNDARY,
                "\r\n",
            ),
            body^,
        )
    except:
        return _response(400, "", body^)
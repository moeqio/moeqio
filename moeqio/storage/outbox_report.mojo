"""Read-only HTML projection for the local SQLite outbox."""
from std.ffi import c_int, external_call
from moeqio.view import escape_text

comptime Handle = Pointer[UInt8, MutUntrackedOrigin]
"""Handle for outbox report."""
comptime Nullable = Optional[Handle]
"""Nullable for outbox report."""

# One SELECT gives counts and details the same snapshot, even for an empty queue.
# Replace oversize values before they cross the SQLite/Mojo boundary.
comptime QUERY_PREFIX = (
    "SELECT orders_n, events_n, pending_n, row_num, event_id, payload,"
    " delivered FROM (SELECT (SELECT count(*) FROM orders) AS orders_n,"
    " count(*) AS events_n, count(CASE WHEN delivered=0 THEN 1 END) AS"
    " pending_n FROM outbox) LEFT JOIN (SELECT rowid AS row_num, CASE WHEN"
    " length(CAST(id AS BLOB))<=256 THEN id ELSE '[field omitted: exceeds 256"
    " bytes]' END AS event_id, CASE WHEN length(CAST(content AS BLOB))<=256"
    " THEN content ELSE '[field omitted: exceeds 256 bytes]' END AS payload,"
    " delivered FROM outbox"
)
"""Query prefix for outbox report."""
comptime QUERY_END = " ORDER BY rowid LIMIT 50) ON 1 ORDER BY row_num"
"""Query end for outbox report."""


def _number(stmt: Handle, col: Int) -> Int64:
    return external_call["sqlite3_column_int64", Int64](stmt, c_int(col))


def _cell(stmt: Handle, col: Int) raises -> String:
    var ptr = external_call["sqlite3_column_text", Nullable](stmt, c_int(col))
    if not ptr:
        raise Error("expected outbox text")
    var size = external_call["sqlite3_column_bytes", c_int](stmt, c_int(col))
    if size > 256:
        raise Error("unexpected field size")
    return escape_text(
        String(from_utf8=Span(unsafe_ptr=ptr.take(), length=Int(size)))
    )


def _render(stmt: Handle, pending_only: Bool) raises -> String:
    var html = String(
        '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Outbox'
        " status</title></head><body><h1>Outbox status</h1>"
    )
    var first = True
    while True:
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc == 101:
            break
        if rc != 100:
            raise Error(String("read report: SQLite ", Int(rc)))
        if first:
            first = False
            var total = _number(stmt, 1)
            var pending = _number(stmt, 2)
            var eligible = pending if pending_only else total
            html += String(
                "<p>Orders: ",
                _number(stmt, 0),
                "; Outbox: ",
                total,
                "; Pending: ",
                pending,
                "</p>",
            )
            if eligible > 50:
                html += "<p>Rows truncated: showing the first 50.</p>"
            html += (
                "<table><thead><tr><th>Order"
                " ID</th><th>Content</th><th>Status</th></tr></thead><tbody>"
            )
            if eligible == 0:
                continue
        html += "<tr><td>"
        html += _cell(stmt, 4)
        html += "</td><td>"
        html += _cell(stmt, 5)
        html += "</td><td>"
        html += "Pending" if _number(stmt, 6) == 0 else "Delivered"
        html += "</td></tr>"
    html += "</tbody></table></body></html>"
    return html^


def outbox_html(path: String, *, pending_only: Bool = False) raises -> String:
    """Render up to 50 outbox records from a read-only SQLite connection.

    Args:
        path: Source database filename.
        pending_only: Exclude rows already marked as delivered.

    Returns:
        An HTML document with escaped cell contents.

    Raises:
        If opening, preparing or reading the report fails.
    """
    var query = String(QUERY_PREFIX)
    if pending_only:
        query += " WHERE delivered=0"
    query += QUERY_END
    var filename = String(path, "\x00")
    var db: Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        filename.as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(1),
        Nullable(None),  # SQLITE_OPEN_READONLY
    )
    try:
        if rc != 0:
            raise Error(String("open source read-only: SQLite ", Int(rc)))
        var stmt: Nullable = None
        rc = external_call["sqlite3_prepare_v2", c_int](
            db.value(),
            query.as_bytes().unsafe_ptr(),
            c_int(len(query.as_bytes())),
            Pointer(to=stmt),
            Nullable(None),
        )
        if rc != 0:
            raise Error(String("prepare outbox report: SQLite ", Int(rc)))
        try:
            return _render(stmt.value(), pending_only)
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt.take())
    finally:
        if db:
            _ = external_call["sqlite3_close_v2", c_int](db.take())

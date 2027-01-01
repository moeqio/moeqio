"""Declared column contracts of closed, healthy SQLite snapshots."""

from std.ffi import c_int, external_call
from moeqio.storage.sqlite_check import check_sqlite

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]

# Use temp-qualified PRAGMA functions so an input table named after a
# function cannot shadow it. Names are metadata values, never SQL fragments.
comptime _SQL = (
    "SELECT json_array(t.name,c.cid,c.name,c.type,c.[notnull],c.pk) AS contract"
    " FROM temp.pragma_table_list AS t CROSS JOIN"
    " temp.pragma_table_xinfo(t.name,'main') AS c WHERE t.schema='main' AND"
    " t.type='table' AND t.name NOT GLOB 'sqlite_*' ORDER BY contract COLLATE"
    " BINARY"
)


comptime _STRICT_SQL = (
    "SELECT json_array(t.name,t.strict) AS contract FROM temp.pragma_table_list"
    " AS t WHERE t.schema='main' AND t.type='table' AND t.name NOT GLOB"
    " 'sqlite_*' ORDER BY contract COLLATE BINARY"
)


# NULL marks an unsupported definition; do not drop it and report equality.
comptime _INDEX_SQL = (
    "SELECT CASE WHEN i.partial=0 AND x.cid>=0 THEN "
    "json_array(t.name,i.name,i.[unique],x.seqno,x.name,x.coll,x.[desc]) "
    "END AS contract FROM temp.pragma_table_list AS t "
    "CROSS JOIN temp.pragma_index_list(t.name,'main') AS i "
    "CROSS JOIN temp.pragma_index_xinfo(i.name,'main') AS x "
    "WHERE t.schema='main' AND t.type='table' AND t.name NOT GLOB 'sqlite_*' "
    "AND i.origin='c' AND x.key=1 ORDER BY contract COLLATE BINARY"
)


# Each row represents one single-column rule. A later seq in a composite
# rule produces NULL, rejecting the entire input rather than diffing pieces.
comptime _FK_SQL = (
    "SELECT CASE WHEN f.seq=0 AND f.[to] IS NOT NULL THEN "
    "json_array(t.name,f.[from],f.[table],f.[to],f.on_update,f.on_delete) "
    "END AS contract FROM temp.pragma_table_list AS t "
    "CROSS JOIN temp.pragma_foreign_key_list(t.name,'main') AS f "
    "WHERE t.schema='main' AND t.type='table' AND t.name NOT GLOB 'sqlite_*' "
    "ORDER BY contract COLLATE BINARY"
)


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _contracts[sql: StaticString](path: String) raises -> List[String]:
    if not check_sqlite(path).healthy():
        raise Error("snapshot failed SQLite health checks")
    var source = path.copy() if path.startswith("/") else String("./", path)
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(source, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(1),
        _Nullable(None),
    )  # SQLITE_OPEN_READONLY; caller keeps the checked path unchanged.
    if rc != 0:
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())
        _check(rc, "open")
    try:
        var stmt: _Nullable = None
        _check(
            external_call["sqlite3_prepare_v2", c_int](
                db.value(),
                sql.as_bytes().unsafe_ptr(),
                c_int(len(sql.as_bytes())),
                Pointer(to=stmt),
                _Nullable(None),
            ),
            "prepare contracts",
        )
        try:
            var rows = List[String]()
            while True:
                rc = external_call["sqlite3_step", c_int](stmt.value())
                if rc == 101:  # DONE
                    return rows^
                if rc != 100:  # ROW
                    _check(rc, "read contracts")
                    raise Error("unexpected step result")
                var text = external_call["sqlite3_column_text", _Nullable](
                    stmt.value(), c_int(0)
                )
                if not text:
                    comptime if sql == _INDEX_SQL:
                        raise Error("unsupported partial or unnamed index term")
                    comptime if sql == _FK_SQL:
                        raise Error(
                            "unsupported composite or implicit foreign key"
                            " mapping"
                        )
                    raise Error("missing column contract")
                var size = Int(
                    external_call["sqlite3_column_bytes", c_int](
                        stmt.value(), c_int(0)
                    )
                )
                var bytes = List[UInt8](capacity=size)
                for i in range(size):
                    bytes.append(text.value()[unsafe_offset=i])
                rows.append(String(from_utf8=bytes))
        finally:
            _check(
                external_call["sqlite3_finalize", c_int](stmt.take()),
                "finalize",
            )
    finally:
        _check(external_call["sqlite3_close", c_int](db.take()), "close")


def compare_schema(before: String, after: String) raises -> List[String]:
    """Return signed JSON contract rows; an empty list means no changes.

    Args:
        before: Before (String).
        after: After (String).

    Returns:
        The List[String] result of `compare_schema`.

    Raises:
        Propagates errors from the underlying schema compare operations.
    """
    return _compare[_SQL](before, after)


def compare_strict_tables(before: String, after: String) raises -> List[String]:
    """Compare the SQLite STRICT flag of each ordinary main user table.

    Args:
        before: Before (String).
        after: After (String).

    Returns:
        The List[String] result of `compare_strict_tables`.

    Raises:
        Propagates errors from the underlying schema compare operations.
    """
    return _compare[_STRICT_SQL](before, after)


def compare_indexes(before: String, after: String) raises -> List[String]:
    """Compare explicit, nonpartial indexes with named column terms only.

    Args:
        before: Before (String).
        after: After (String).

    Returns:
        The List[String] result of `compare_indexes`.

    Raises:
        Propagates errors from the underlying schema compare operations.
    """
    return _compare[_INDEX_SQL](before, after)


def compare_foreign_keys(before: String, after: String) raises -> List[String]:
    """Compare explicit single-column mappings and their update/delete actions.

    Args:
        before: Before (String).
        after: After (String).

    Returns:
        The List[String] result of `compare_foreign_keys`.

    Raises:
        Propagates errors from the underlying schema compare operations.
    """
    return _compare[_FK_SQL](before, after)


def _compare[
    sql: StaticString
](before: String, after: String) raises -> List[String]:
    var left = _contracts[sql](before)
    var right = _contracts[sql](after)
    var changes = List[String]()
    var i = 0
    var j = 0
    while i < len(left) or j < len(right):
        if j == len(right) or (i < len(left) and left[i] < right[j]):
            changes.append(String("- ", left[i]))
            i += 1
        elif i == len(left) or right[j] < left[i]:
            changes.append(String("+ ", right[j]))
            j += 1
        else:
            i += 1
            j += 1
    return changes^

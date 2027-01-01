"""Atomic entry batches with a connection-local ceiling on main database pages."""

from std.ffi import c_int, external_call
from moeqio.storage.sqlite import (
    Entry,
    SQLiteStore,
    _NullableHandle,
    _check,
    _DONE,
    _ROW,
)


def _apply_cap(store: SQLiteStore, pages: Int) raises:
    # PRAGMA assignment does not accept bind parameters. Only format an Int.
    var sql = String("PRAGMA main.max_page_count=", pages)
    var stmt: _NullableHandle = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            store._db,
            sql.as_bytes().unsafe_ptr(),
            c_int(len(sql.as_bytes())),
            Pointer(to=stmt),
            _NullableHandle(None),
        ),
        "prepare page ceiling",
    )
    var handle = stmt.take()
    try:
        var rc = external_call["sqlite3_step", c_int](handle)
        if rc != _ROW:
            _check(rc, "set page ceiling")
            raise Error("missing effective page ceiling")
        var effective = external_call["sqlite3_column_int64", Int64](
            handle, c_int(0)
        )
        if effective != Int64(pages):
            raise Error(
                String(
                    "cannot apply requested page ceiling: requested ",
                    pages,
                    ", effective ",
                    effective,
                )
            )
    finally:
        _ = external_call["sqlite3_finalize", c_int](handle)


def write_capped_batch(path: String, pages: Int, entries: List[Entry]) raises:
    """Insert into an existing entries table. No retry; return only after commit.

    Args:
        path: Path to use.
        pages: Pages (Int).
        entries: Entries (List[Entry]).

    Raises:
        Reported failures include: page ceiling must be positive.
    """
    if pages < 1:
        raise Error("page ceiling must be positive")
    var store = SQLiteStore(path)
    # Hold the writer lock across cap verification and inserts: another writer
    # must not grow main between checking the effective cap and using it.
    store._exec("BEGIN IMMEDIATE", "begin")
    try:
        _apply_cap(store, pages)
        var stmt = store._prepare(
            "INSERT INTO entries(key,value) VALUES(?1,?2)"
        )
        try:
            for i in range(len(entries)):
                store._bind(stmt, 1, entries[i].key)
                store._bind(stmt, 2, entries[i].value)
                var rc = external_call["sqlite3_step", c_int](stmt)
                if rc != _DONE:
                    _check(rc, "insert")
                _check(external_call["sqlite3_reset", c_int](stmt), "reset")
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt)
        store._exec("COMMIT", "commit")
    except error:
        if not external_call["sqlite3_get_autocommit", c_int](store._db):
            store._exec("ROLLBACK", "rollback")
        raise error^

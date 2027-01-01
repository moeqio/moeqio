"""Idempotent append to one bounded, local SQLite ledger."""

from std.ffi import c_int, external_call
from moeqio.storage.sqlite import SQLiteStore, _check, _DONE, _ROW


def _lookup(
    store: SQLiteStore, key: String, payload: String
) raises -> Optional[Int64]:
    var stmt = store._prepare(
        "SELECT r.id, e.payload = ?2 FROM settlement_receipts r "
        "JOIN settlement_entries e ON e.id = r.id WHERE r.key = ?1"
    )
    try:
        store._bind(stmt, 1, key)
        store._bind(stmt, 2, payload)
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc == _DONE:
            return None
        if rc != _ROW:
            _check(rc, "lookup settlement")
        if not external_call["sqlite3_column_int", c_int](stmt, c_int(1)):
            raise Error("settlement conflict: key has different payload")
        return external_call["sqlite3_column_int64", Int64](stmt, c_int(0))
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)


def _insert(store: SQLiteStore, sql: StaticString, value: String) raises:
    var stmt = store._prepare(sql)
    try:
        store._bind(stmt, 1, value)
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc != _DONE:
            _check(rc, "insert settlement")
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)


def settle(path: String, key: String, payload: String) raises -> Int64:
    """Return the committed entry ID. Never evict keys to make room.

    Args:
        path: Path to use.
        key: Lookup key.
        payload: Payload (String).

    Returns:
        The Int64 result of `settle`.

    Raises:
        Reported failures include: settlement requires a 1..128 byte key and a 0..4096 byte payload; settlement requires a persistent database.
    """
    if not key or len(key.as_bytes()) > 128 or len(payload.as_bytes()) > 4096:
        raise Error(
            "settlement requires a 1..128 byte key and a 0..4096 byte payload"
        )
    if path == ":memory:":
        raise Error("settlement requires a persistent database")
    var store = SQLiteStore(path, create=True)
    _check(
        external_call["sqlite3_busy_timeout", c_int](store._db, c_int(1000)),
        "busy timeout",
    )
    store._exec("BEGIN IMMEDIATE", "begin settlement")
    try:
        store._exec(
            (
                "CREATE TABLE IF NOT EXISTS settlement_entries (id INTEGER"
                " PRIMARY KEY CHECK(id BETWEEN 1 AND 4096), payload TEXT NOT"
                " NULL)"
            ),
            "initialize entries",
        )
        store._exec(
            (
                "CREATE TABLE IF NOT EXISTS settlement_receipts (key TEXT"
                " PRIMARY KEY NOT NULL, id INTEGER NOT NULL UNIQUE REFERENCES"
                " settlement_entries(id))"
            ),
            "initialize receipts",
        )
        var result = _lookup(store, key, payload)
        if not result:
            _insert(
                store,
                "INSERT INTO settlement_entries(payload) VALUES (?1)",
                payload,
            )
            result = external_call["sqlite3_last_insert_rowid", Int64](
                store._db
            )
            _insert(
                store,
                (
                    "INSERT INTO settlement_receipts(key,id) VALUES"
                    " (?1,last_insert_rowid())"
                ),
                key,
            )
        store._exec("COMMIT", "commit settlement")
        return result.take()
    except error:
        if not external_call["sqlite3_get_autocommit", c_int](store._db):
            store._exec("ROLLBACK", "rollback settlement")
        raise error^

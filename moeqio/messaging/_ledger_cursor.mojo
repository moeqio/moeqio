"""Sequential consumption of an existing settlement ledger."""
from std.ffi import c_int, external_call
from moeqio.messaging.consumer_progress import AckDecision, decide_ack
from moeqio.storage.sqlite import (
    SQLiteStore,
    _check,
    _DONE,
    _ROW,
    _NullableHandle,
)


@fieldwise_init
struct Delivery(Movable):
    var id: Int64
    var payload: String


def _scalar(store: SQLiteStore, sql: StaticString) raises -> Int64:
    var stmt = store._prepare(sql)
    try:
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc != _ROW:
            _check(rc, "read cursor")
        return external_call["sqlite3_column_int64", Int64](stmt, c_int(0))
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)


def next_entry(path: String) raises -> Optional[Delivery]:
    var store = SQLiteStore(path)
    # No cursor table until the first committed ACK. Even the first read
    # needs no writer lock (calls from one logical consumer are sequential).
    var sql: StaticString = (
        "SELECT id, payload FROM settlement_entries ORDER BY id LIMIT 1"
    )
    if _scalar(
        store,
        (
            "SELECT count(*) FROM sqlite_master WHERE type='table' AND"
            " name='ledger_cursor'"
        ),
    ):
        sql = (
            "SELECT id, payload FROM settlement_entries WHERE id > "
            "(SELECT floor FROM ledger_cursor WHERE slot=1) ORDER BY id LIMIT 1"
        )
    var stmt = store._prepare(sql)
    try:
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc == _DONE:
            return None
        if rc != _ROW:
            _check(rc, "next entry")
        var id = external_call["sqlite3_column_int64", Int64](stmt, c_int(0))
        var bytes = external_call["sqlite3_column_text", _NullableHandle](
            stmt, c_int(1)
        )
        if not bytes:
            raise Error("missing ledger payload")
        var size = external_call["sqlite3_column_bytes", c_int](stmt, c_int(1))
        return Delivery(
            id,
            String(from_utf8=Span(unsafe_ptr=bytes.take(), length=Int(size))),
        )
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)


def ack(path: String, id: Int64) raises:
    if id <= 0:
        raise Error("expected positive entry ID")
    var store = SQLiteStore(path)
    # Default SQLite busy handler: fail immediately, no application retry.
    store._exec("BEGIN IMMEDIATE", "begin ack")
    try:
        store._exec(
            (
                "CREATE TABLE IF NOT EXISTS ledger_cursor (slot INTEGER PRIMARY"
                " KEY CHECK(slot=1), floor INTEGER NOT NULL)"
            ),
            "initialize cursor",
        )
        var floor = _scalar(
            store, "SELECT coalesce(max(floor),0) FROM ledger_cursor"
        )
        # Entry IDs are positive, so zero represents an empty remainder.
        var first = _scalar(
            store,
            (
                "SELECT coalesce(min(id),0) FROM settlement_entries WHERE id > "
                "(SELECT coalesce(max(floor),0) FROM ledger_cursor)"
            ),
        )
        var next_id: Optional[Int64] = None
        if first != 0:
            next_id = first
        var decision = decide_ack(floor, next_id, id)
        if decision == AckDecision.reject:
            raise Error("not the next unacknowledged ID")
        if decision == AckDecision.advance:
            var stmt = store._prepare(
                "INSERT OR REPLACE INTO ledger_cursor(slot,floor) VALUES"
                " (1, ?1)"
            )
            try:
                _check(
                    external_call["sqlite3_bind_int64", c_int](
                        stmt, c_int(1), id
                    ),
                    "bind ack",
                )
                var rc = external_call["sqlite3_step", c_int](stmt)
                if rc != _DONE:
                    _check(rc, "advance cursor")

            finally:
                _ = external_call["sqlite3_finalize", c_int](stmt)
        store._exec("COMMIT", "commit ack")
    except error:
        if not external_call["sqlite3_get_autocommit", c_int](store._db):
            store._exec("ROLLBACK", "rollback ack")
        raise error^

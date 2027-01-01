from std.ffi import c_int, external_call
from moeqio.storage.sqlite import (
    Entry,
    SQLiteStore,
    _check,
    _BUSY,
    _DONE,
    _ROW,
    _Handle,
    _NullableHandle,
)
from moeqio.storage.replay_sqlite import _boundary, _try_replay


def text(stmt: _Handle, column: c_int) raises -> String:
    var data = external_call["sqlite3_column_text", _NullableHandle](
        stmt, column
    )
    if not data:
        raise Error("missing outbox text")
    var size = external_call["sqlite3_column_bytes", c_int](stmt, column)
    return String(from_utf8=Span(unsafe_ptr=data.take(), length=Int(size)))


def pending(db: SQLiteStore) raises -> List[Entry]:
    var batch = List[Entry]()
    var stmt = db._prepare(
        "SELECT id,content FROM outbox WHERE delivered=0 ORDER BY rowid LIMIT 2"
    )
    try:
        while True:
            var rc = external_call["sqlite3_step", c_int](stmt)
            if rc == _DONE:
                break
            if rc != _ROW:
                _check(rc, "read pending")
            batch.append(Entry(text(stmt, 0), text(stmt, 1)))
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)
    return batch^


def acknowledge(db: SQLiteStore, batch: List[Entry]) raises -> Int:
    """Return this transaction's committed pending-to-delivered transitions."""
    var result = _try_acknowledge(db, batch)
    if not result:
        _check(_BUSY, "acknowledgement")
    return result.take()


def _try_acknowledge(
    db: SQLiteStore, batch: List[Entry]
) raises -> Optional[Int]:
    if not _boundary(db, "BEGIN IMMEDIATE", "begin acknowledgement"):
        return None
    try:
        var changed = _mark_pending(db, batch)
        if _boundary(db, "COMMIT", "commit acknowledgement"):
            return changed
    except error:
        if not external_call["sqlite3_get_autocommit", c_int](db._db):
            db._exec("ROLLBACK", "rollback acknowledgement")
        raise error^
    db._exec("ROLLBACK", "rollback acknowledgement")
    return None


def _mark_pending(db: SQLiteStore, batch: List[Entry]) raises -> Int:
    var changed = 0
    var stmt = db._prepare(
        "UPDATE outbox SET delivered=1 WHERE id=?1 AND delivered=0"
    )
    try:
        for i in range(len(batch)):
            db._bind(stmt, 1, batch[i].key)
            var rc = external_call["sqlite3_step", c_int](stmt)
            if rc != _DONE:
                _check(rc, "acknowledge")
            changed += Int(external_call["sqlite3_changes", c_int](db._db))
            _check(
                external_call["sqlite3_reset", c_int](stmt),
                "reset acknowledgement",
            )
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)
    return changed


def _continue():
    pass


def relay_once(source: String, sink: String) raises -> Int:
    """Replay and acknowledge up to two oldest pending rows. Return their count.
    """
    return _relay_once(source, sink, _continue)


def _relay_once(
    source: String, sink: String, after_commit: def() thin -> None
) raises -> Int:
    var result = try_relay_once(source, sink, after_commit)
    if result.status != RelayStatus.complete:
        _check(_BUSY, "relay")
    return result.selected


@fieldwise_init
struct RelayStatus(Equatable, ImplicitlyCopyable):
    var _code: Int
    comptime complete = Self(0)
    comptime sink_busy = Self(1)
    comptime acknowledgement_busy = Self(2)

    def __eq__(self, other: Self) -> Bool:
        return self._code == other._code


@fieldwise_init
struct RelayResult(ImplicitlyCopyable):
    var status: RelayStatus
    var selected: Int  # Batch size, not a receipt.
    var acknowledged: Int  # Pending-to-delivered changes committed by this call.


def try_relay_once(
    source: String, sink: String, after_commit: def() thin -> None = _continue
) raises -> RelayResult:
    """Report writer-acquisition/commit contention by stage. Other errors raise.
    """
    var db = SQLiteStore(source)
    var batch = pending(db)
    if not batch:
        return RelayResult(RelayStatus.complete, 0, 0)
    if not _try_replay(sink, batch):
        return RelayResult(RelayStatus.sink_busy, len(batch), 0)
    after_commit()
    var changed = _try_acknowledge(db, batch)
    if not changed:
        return RelayResult(RelayStatus.acknowledgement_busy, len(batch), 0)
    return RelayResult(RelayStatus.complete, len(batch), changed.take())

from std.ffi import c_int, external_call
from moeqio.storage.sqlite import SQLiteStore, _check, _DONE


def _insert(
    db: SQLiteStore, sql: StaticString, id: String, content: String
) raises:
    var stmt = db._prepare(sql)
    try:
        db._bind(stmt, 1, id)
        db._bind(stmt, 2, content)
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc != _DONE:
            _check(rc, "insert")
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)


def produce_order(source: String, id: String, content: String) raises:
    """Commit one order and its pending event together; duplicate IDs fail."""
    if not id:
        raise Error("order ID must not be empty")
    var db = SQLiteStore(source, create=True)
    db._exec("BEGIN IMMEDIATE", "begin order")
    # Any exception closes this dedicated connection, rolling back the transaction.
    db._exec(
        (
            "CREATE TABLE IF NOT EXISTS orders(id TEXT NOT NULL PRIMARY KEY,"
            " content TEXT NOT NULL)"
        ),
        "initialize orders",
    )
    db._exec(
        (
            "CREATE TABLE IF NOT EXISTS outbox(id TEXT NOT NULL PRIMARY KEY,"
            " content TEXT NOT NULL, delivered INTEGER NOT NULL DEFAULT 0)"
        ),
        "initialize outbox",
    )
    _insert(db, "INSERT INTO orders(id,content) VALUES (?1,?2)", id, content)
    _insert(db, "INSERT INTO outbox(id,content) VALUES (?1,?2)", id, content)
    db._exec("COMMIT", "commit order and event")

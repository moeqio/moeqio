"""Report checkout cancel: run_report."""

from std.ffi import c_int, external_call
from moeqio.interrupt_report import _count, _Handle
from moeqio.storage.sqlite import SQLiteStore


def run_report(db: SQLiteStore) raises:
    """Borrow one ResetSlot checkout; revoke its cancel listener before return.

    Args:
        db: Db (SQLiteStore).

    Raises:
        Reported failures include: cannot publish report checkout.
    """
    var listener = external_call["report_checkout_begin", Optional[_Handle]](
        db._db
    )
    if not listener:
        raise Error("cannot publish report checkout")
    try:
        # The original count owns/finalizes its cursor, including on step error.
        var joined = _count(
            db._db,
            "SELECT count(*) FROM t AS a CROSS JOIN t AS b CROSS JOIN t AS c",
            c_int(-1),
            c_int(-1),
        )
        print("joined", joined.value())
    finally:
        external_call["report_checkout_end", NoneType](listener.take())

"""Slot: ResetSlot."""

from std.ffi import c_int, external_call
from moeqio.storage.sqlite import SQLiteStore


struct ResetSlot(Movable):
    """One reusable sequential connection. Only transaction state is reset."""

    var _path: String
    var _idle: Optional[SQLiteStore]

    def __init__(out self, var path: String):
        """Initialize ResetSlot using the supplied configuration.

        Args:
            path: Path to use transferred to the callee.
        """
        self._path = path^
        self._idle = None

    def checkout[work: def(SQLiteStore) raises thin -> None](mut self) raises:
        """Borrow for one call; rollback unfinished work even on caller error.

        Parameters:
            work: Work (def(SQLiteStore) raises thin -> None).

        Raises:
            Propagates errors from the underlying slot operations.
        """
        if not self._idle:
            self._idle = SQLiteStore(self._path, create=True)
        var db = self._idle.take()
        try:
            work(db)
        finally:
            # Keep ownership local until reset succeeds. On reset failure the
            # local store closes and the slot remains empty for next checkout.
            if external_call["sqlite3_get_autocommit", c_int](db._db) == 0:
                db._exec("ROLLBACK", "checkout rollback")
            self._idle = db^

"""Read caller-defined identity metadata from a closed SQLite snapshot."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


@fieldwise_init
struct FileIdentity(Copyable, Movable):
    """File identity with application_id, user_version."""

    var application_id: Int
    """Application id for FileIdentity."""
    var user_version: Int
    """User version for FileIdentity."""

    def compare(self, expected: Self) -> StaticString:
        """Compare for FileIdentity.

        Args:
            expected: Expected (Self).

        Returns:
            The StaticString result of `compare`.
        """
        if self.application_id != expected.application_id:
            return "wrong-application"
        if self.user_version != expected.user_version:
            return "wrong-version"
        return "match"


def read_identity(path: String) raises -> Optional[FileIdentity]:
    """Return None for a missing path; other open and query failures raise.

    Args:
        path: Path to use.

    Returns:
        The Optional[FileIdentity] result of `read_identity`.

    Raises:
        Reported failures include: expected a nonempty file path without NUL.
    """
    if not path or "\x00" in path:
        raise Error("expected a nonempty file path without NUL")
    # Treat relative paths as literal names, never SQLite URIs or :memory:.
    var source = path.copy() if path.startswith("/") else String("./", path)
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(source, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(1),
        _Nullable(None),  # SQLITE_OPEN_READONLY
    )
    try:
        if rc != 0:
            if (
                rc == 14
                and db
                and external_call["sqlite3_system_errno", c_int](db.value())
                == 2
            ):
                return None  # SQLITE_CANTOPEN, ENOENT on Linux
            raise Error(String("open snapshot: SQLite ", Int(rc)))
        # One statement, one read snapshot. temp qualification prevents an
        # application table with a pragma function's name from shadowing it.
        comptime sql = (
            "SELECT application_id,user_version FROM "
            "temp.pragma_application_id CROSS JOIN temp.pragma_user_version"
        )
        var stmt: _Nullable = None
        rc = external_call["sqlite3_prepare_v2", c_int](
            db.value(), sql.ptr(), c_int(-1), Pointer(to=stmt), _Nullable(None)
        )
        if rc != 0:
            raise Error(String("prepare identity: SQLite ", Int(rc)))
        try:
            rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc != 100:
                raise Error(String("read identity: SQLite ", Int(rc)))
            return FileIdentity(
                Int(
                    external_call["sqlite3_column_int", c_int](
                        stmt.value(), c_int(0)
                    )
                ),
                Int(
                    external_call["sqlite3_column_int", c_int](
                        stmt.value(), c_int(1)
                    )
                ),
            )
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt.take())
    finally:
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())

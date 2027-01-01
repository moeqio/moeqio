"""Live backup: publish_backup, publish_backup_bytes."""

from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno
from std.os.path import isfile, lexists

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _connect(path: String, flags: Int) raises -> _Handle:
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(path, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(flags),
        _Nullable(None),
    )
    if rc != 0:
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())
        _check(rc, "open database")
    return db.take()


def _execute(db: _Handle, sql: StaticString) raises:
    _check(
        external_call["sqlite3_exec", c_int](
            db,
            sql.unsafe_ptr(),
            _Nullable(None),
            _Nullable(None),
            _Nullable(None),
        ),
        "_execute SQL",
    )


def _scalar(db: _Handle, sql: StaticString) raises -> Int:
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db, sql.unsafe_ptr(), c_int(-1), Pointer(to=stmt), _Nullable(None)
        ),
        "prepare size query",
    )
    try:
        if external_call["sqlite3_step", c_int](stmt.value()) != 100:
            raise Error("cannot read database size")
        return Int(
            external_call["sqlite3_column_int64", Int64](stmt.value(), c_int(0))
        )
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt.take())


def _copy_database[
    byte_budget: Bool
](src: _Handle, dst: _Handle, limit: Int) raises:
    # Pin the read view before sizing: later WAL commits cannot grow the copy.
    _execute(src, "BEGIN")
    var pages = _scalar(src, "PRAGMA page_count")
    comptime if byte_budget:
        var size = _scalar(src, "PRAGMA page_size")
        if size < 512 or size > 65536 or pages < 1 or pages > limit // size:
            raise Error(
                "expected a nonempty database within the logical byte budget"
            )
    else:
        if pages > limit:
            raise Error("source exceeds logical page budget")
    var job = external_call["sqlite3_backup_init", _Nullable](
        dst, "main".ptr(), src, "main".ptr()
    )
    if not job:
        raise Error("cannot initialize backup")
    var rc = external_call["sqlite3_backup_step", c_int](job.value(), c_int(-1))
    _check(
        external_call["sqlite3_backup_finish", c_int](job.take()),
        "finish backup",
    )
    if rc != 101:
        raise Error(String("backup incomplete: SQLite ", Int(rc)))
    _execute(dst, "PRAGMA journal_mode=DELETE")


def _standalone(path: String) raises:
    for suffix in ["-wal", "-shm", "-journal"]:
        if lexists(String(path, suffix)):
            raise Error("destination has SQLite sidecars")


def publish_backup(var source: String, var dest: String, max_pages: Int) raises:
    """Publish a _standalone SQLite snapshot at a new path in a trusted directory.

    Args:
        source: Source (String) transferred to the callee.
        dest: Dest (String) transferred to the callee.
        max_pages: Max pages (Int).

    Raises:
        Reported failures include: expected a positive logical page budget.
    """
    if max_pages < 1:
        raise Error("expected a positive logical page budget")
    _publish_backup[False](source^, dest^, max_pages)


def publish_backup_bytes(
    var source: String, var dest: String, max_bytes: Int
) raises:
    """Publish a nonempty snapshot limited by logical bytes, including free pages.

    Args:
        source: Source (String) transferred to the callee.
        dest: Dest (String) transferred to the callee.
        max_bytes: Max bytes (Int).

    Raises:
        Reported failures include: expected a positive logical byte budget.
    """
    if max_bytes < 1:
        raise Error("expected a positive logical byte budget")
    _publish_backup[True](source^, dest^, max_bytes)


def _publish_backup[
    byte_budget: Bool
](var source: String, var dest: String, limit: Int) raises:
    if not source or not dest or "\x00" in source or "\x00" in dest:
        raise Error("expected nonempty filesystem paths without NUL")
    if len(source.as_bytes()) > 4095 or len(dest.as_bytes()) > 4080:
        raise Error("path too long")
    # Prevent SQLite interpreting a relative filename as a URI or :memory:.
    if not source.startswith("/"):
        source = String("./", source)
    if not dest.startswith("/"):
        dest = String("./", dest)
    if not isfile(source) or lexists(dest):
        raise Error("expected a regular source and a new destination")
    for suffix in ["-wal", "-shm", "-journal"]:
        if dest.endswith(suffix):
            raise Error("destination must not be a SQLite sidecar name")
    _standalone(dest)
    var template = String(dest, ".XXXXXX")
    var buf = List[UInt8]()
    buf.extend(template.as_bytes())
    buf.append(0)
    var directory = external_call["mkdtemp", _Nullable](buf.unsafe_ptr())
    if not directory:
        raise Error("cannot create private staging directory")
    var stage = String(unsafe_from_utf8=buf[: len(buf) - 1])
    var tmp = String(stage, "/snapshot")
    var failure = String()
    try:
        var src = _connect(source, 1)  # READONLY, ordinary locking VFS
        try:
            # The directory is fresh and private. Set the inode's mode at creation;
            # link() will publish this same inode, not a copy with a new mode.
            var fd = external_call["creat", c_int](
                String(tmp, "\x00").as_bytes().unsafe_ptr(), UInt32(0o600)
            )
            if fd < 0:
                raise Error("cannot create private snapshot")
            if external_call["close", c_int](fd) != 0:
                raise Error("cannot close private snapshot")
            var dst = _connect(tmp, 2)  # READWRITE only; never recreate
            try:
                _copy_database[byte_budget](src, dst, limit)
            finally:
                _check(
                    external_call["sqlite3_close", c_int](dst),
                    "close staging database",
                )
        finally:
            _check(external_call["sqlite3_close", c_int](src), "close source")
        _standalone(tmp)
        with open(tmp, "r") as f:
            var header = f.read_bytes(100)
            if len(header) != 100 or header[18] != 1 or header[19] != 1:
                raise Error("backup is not rollback format")
        _standalone(dest)
        # Atomic no-replace publication, even if another exporter won the race.
        if (
            external_call["link", c_int](
                String(tmp, "\x00").as_bytes().unsafe_ptr(),
                String(dest, "\x00").as_bytes().unsafe_ptr(),
            )
            != 0
        ):
            raise Error("cannot publish snapshot without overwriting")
    except e:
        failure = String(e)

    var cleanup = String()
    for suffix in ["-journal", "-shm", "-wal", ""]:
        var owned = String(tmp, suffix, "\x00")
        if external_call["unlink", c_int](owned.as_bytes().unsafe_ptr()) != 0:
            var err = get_errno()
            if (
                err != ErrNo.ENOENT
            ):  # Sidecars and even the snapshot may never have existed.
                cleanup += String(
                    "; unlink ", tmp, suffix, " (errno ", Int(err.value), ")"
                )
    if external_call["rmdir", c_int](buf.unsafe_ptr()) != 0:
        var err = get_errno()
        cleanup += String("; rmdir ", stage, " (errno ", Int(err.value), ")")
    if cleanup:
        if not failure:
            failure = String("snapshot published: ", dest)
        raise Error(String(failure, "; cleanup failed", cleanup))
    if failure:
        raise Error(failure)

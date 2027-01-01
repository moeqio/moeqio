"""Keyset paging over a caller-supplied guarded config snapshot reader."""

comptime _Cells = List[Optional[Int64]]
comptime _Reader = def(
    String, StaticString, StaticString, List[Int64], Int
) raises thin -> _Cells
comptime _SELECT = "SELECT version FROM main.configs "
comptime _FIRST = _SELECT + "ORDER BY version LIMIT ?1"
comptime _AFTER = _SELECT + "WHERE version > ?1 ORDER BY version LIMIT ?2"


@fieldwise_init
struct HistoryPage(Movable):
    """History page with versions, continuation."""

    var versions: List[Int64]
    """Versions for HistoryPage."""
    var continuation: Optional[Int64]
    """Continuation for HistoryPage."""


def read_page[
    read_snapshot: _Reader
](
    path: String,
    config_schema: StaticString,
    limit: Int,
    after: Optional[Int64] = None,
) raises -> HistoryPage:
    """Read page for config history page.

    Parameters:
        read_snapshot: Read snapshot (_Reader).

    Args:
        path: Path to use.
        config_schema: Config schema (StaticString).
        limit: Upper bound for the operation.
        after: After (Optional[Int64]). Defaults to None.

    Returns:
        The HistoryPage result of `read_page`.

    Raises:
        Reported failures include: expected page limit between 1 and 64; expected integer version.
    """
    if limit < 1 or limit > 64:
        raise Error("expected page limit between 1 and 64")
    var params = List[Int64]()
    var query: StaticString = _FIRST
    if after:
        query = _AFTER
        params.append(after.value())
    params.append(Int64(limit + 1))
    var cells = read_snapshot(path, config_schema, query, params, limit + 1)
    var versions = List[Int64]()
    var continuation: Optional[Int64] = None
    for cell in cells:
        if not cell:
            raise Error("expected integer version")
        if len(versions) == limit:
            continuation = versions[limit - 1]
            break
        versions.append(cell.value())
    return HistoryPage(versions^, continuation)

"""Startup limits: StartupLimits, parse_startup_limits, reload_startup_limits_changed, reload_startup_limits."""

from moeqio.codec.object_fields import ObjectFields

comptime MAX_CONFIG_BYTES = 65536
"""Max config bytes for startup limits."""


@fieldwise_init
struct StartupLimits(Copyable, Movable):
    """Startup limits with read_budget_ms, max_in_flight."""

    var read_budget_ms: Int
    """Read budget ms for StartupLimits."""
    var max_in_flight: Int
    """Max in flight for StartupLimits."""


def _positive_config_integer(value: Span[UInt8, _], upper: Int) raises -> Int:
    var n = 0
    for b in value:
        if not (48 <= Int(b) <= 57):
            raise Error("expected positive integer")
        var digit = Int(b) - 48
        if n > upper // 10 or (n == upper // 10 and digit > upper % 10):
            raise Error("integer out of range")
        n = n * 10 + digit
    if n == 0:
        raise Error("integer out of range")
    return n


def parse_startup_limits(data: Span[UInt8, _]) raises -> StartupLimits:
    """Parse startup limits for startup limits.

    Args:
        data: Data (Span[UInt8, _]).

    Returns:
        The StartupLimits result of `parse_startup_limits`.

    Raises:
        Reported failures include: duplicate config key; unknown config key; missing config key.
    """
    var fields = ObjectFields(
        data, MAX_CONFIG_BYTES, 16, non_object="expected config object"
    )
    var budget = 0
    var flights = 0
    while True:
        var member = fields.next()
        if not member:
            break
        ref field = member.value()
        if field.name == "read_budget_ms":
            if budget != 0:
                raise Error("duplicate config key")
            budget = _positive_config_integer(field.value, 60000)
        elif field.name == "max_in_flight":
            if flights != 0:
                raise Error("duplicate config key")
            flights = _positive_config_integer(field.value, 1024)
        else:
            raise Error("unknown config key")
    if budget == 0 or flights == 0:
        raise Error("missing config key")
    return StartupLimits(budget, flights)


def reload_startup_limits_changed(
    mut active: StartupLimits, data: Span[UInt8, _]
) raises -> Bool:
    """Validate the whole candidate, install it, then report a semantic change.

    Args:
        active: Active (StartupLimits).
        data: Data (Span[UInt8, _]).

    Returns:
        The Bool result of `reload_startup_limits_changed`.

    Raises:
        Propagates errors from the underlying startup limits operations.
    """
    var next_limits = parse_startup_limits(data)
    var changed = (
        active.read_budget_ms != next_limits.read_budget_ms
        or active.max_in_flight != next_limits.max_in_flight
    )
    active = next_limits^
    return changed


def reload_startup_limits(
    mut active: StartupLimits, data: Span[UInt8, _]
) raises:
    """Replace caller-owned limits only after validating the entire document.

    Args:
        active: Active (StartupLimits).
        data: Data (Span[UInt8, _]).

    Raises:
        Propagates errors from the underlying startup limits operations.
    """
    _ = reload_startup_limits_changed(active, data)

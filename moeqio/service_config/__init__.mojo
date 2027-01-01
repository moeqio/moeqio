"""Pure JSON startup settings; no environment, storage or listener access."""
from moeqio.codec.object_fields import ObjectFields
from moeqio.input_fields import IntegerField, json_integer


@fieldwise_init
struct ServiceConfig(Copyable, Movable):
    """Service config with port, max_in_flight, read_budget_ms."""

    var port: Int
    """Port for ServiceConfig."""
    var max_in_flight: Int
    """Max in flight for ServiceConfig."""
    var read_budget_ms: Int
    """Read budget ms for ServiceConfig."""


def _read(data: Span[UInt8, _], field: IntegerField) raises -> Int:
    var result = json_integer(field, data, use_default=True)
    if result.error:
        ref err = result.error.value()
        raise Error(String(err.field, ":", err.code))
    return Int(result.value.value())


def parse_service_config(data: Span[UInt8, _]) raises -> ServiceConfig:
    """Apply only supplied fields to fresh defaults; reject the entire invalid object.

    Args:
        data: Data (Span[UInt8, _]).

    Returns:
        The ServiceConfig result of `parse_service_config`.

    Raises:
        Propagates errors from the underlying service config operations.
    """
    var port = IntegerField("port", 1, 65535, UInt64(8080))
    var capacity = IntegerField("max_in_flight", 1, 1024, UInt64(2))
    var budget = IntegerField("read_budget_ms", 1, 60000, UInt64(500))

    # json_integer ignores unrelated keys; reject typos before applying defaults.
    var members = ObjectFields(data, 65536, 16)
    while True:
        var member = members.next()
        if not member:
            break
        ref name = member.value().name
        if name != port.name and name != capacity.name and name != budget.name:
            raise Error(String(name, ":unknown"))
    return ServiceConfig(
        _read(data, port), _read(data, capacity), _read(data, budget)
    )

"""Single-owner gauges with one fixed categorical label."""


def _require_token(token: String) raises:
    if not token:
        raise Error("empty gauge schema token")
    for byte in token.as_bytes():
        var ascii = Int(byte)
        if not (
            65 <= ascii <= 90
            or 97 <= ascii <= 122
            or 48 <= ascii <= 57
            or ascii == 95
        ):
            raise Error(
                "gauge schema tokens require ASCII letters, digits or"
                " underscore"
            )


@fieldwise_init
struct GaugeSeries(Movable):
    """Provisional owned observation of one label value."""

    var key: String
    """Key for GaugeSeries."""
    var value: Int64
    """Value for GaugeSeries."""


@fieldwise_init
struct GaugeSnapshot(Movable):
    """Provisional typed data for offline consumers, not a wire format."""

    var name: String
    """Name for GaugeSnapshot."""
    var label: String
    """Label for GaugeSnapshot."""
    var series: List[GaugeSeries]
    """Series for GaugeSnapshot."""


struct GaugeFamily(Movable):
    """Gauge family with _name, _label, _keys, _values."""

    var _name: String
    var _label: String
    var _keys: List[String]
    var _values: List[Int64]

    def __init__(
        out self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Declare the complete set of series in snapshot order, initially zero.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Reported failures include: at least one gauge label value is required; duplicate gauge label value.
        """
        _require_token(name)
        _require_token(label)
        if not keys:
            raise Error("at least one gauge label value is required")
        for i in range(len(keys)):
            _require_token(keys[i])
            for j in range(i):
                if keys[i] == keys[j]:
                    raise Error("duplicate gauge label value")
        self._name = name^
        self._label = label^
        self._values = List[Int64](length=len(keys), fill=0)
        self._keys = keys^

    def set(mut self, key: String, value: Int64) raises:
        """Overwrite the current value; reject unknown keys without mutation.

        Args:
            key: Lookup key.
            value: Value (Int64).

        Raises:
            Reported failures include: unknown gauge label value.
        """
        for i in range(len(self._keys)):
            if self._keys[i] == key:
                self._values[i] = value
                return
        raise Error("unknown gauge label value")

    def owned_snapshot(self) -> GaugeSnapshot:
        """Provisional: copy all series in declaration order, including zeros.

        Returns:
            The GaugeSnapshot result of `owned_snapshot`.
        """
        var rows = List[GaugeSeries](capacity=len(self._keys))
        for i in range(len(self._keys)):
            rows.append(GaugeSeries(self._keys[i].copy(), self._values[i]))
        return GaugeSnapshot(self._name.copy(), self._label.copy(), rows^)

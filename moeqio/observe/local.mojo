"""Single-owner counters with one fixed categorical label."""


def _require_token(token: String) raises:
    if not token:
        raise Error("empty counter schema token")
    for byte in token.as_bytes():
        var ascii = Int(byte)
        if not (
            65 <= ascii <= 90
            or 97 <= ascii <= 122
            or 48 <= ascii <= 57
            or ascii == 95
        ):
            raise Error(
                "counter schema tokens require ASCII letters, digits or"
                " underscore"
            )


@fieldwise_init
struct CounterSeries(Movable):
    """Provisional owned observation of one label value."""

    var key: String
    """Key for CounterSeries."""
    var count: UInt64
    """Count for CounterSeries."""


@fieldwise_init
struct CounterSnapshot(Movable):
    """Provisional typed data for offline consumers, not a wire format."""

    var name: String
    """Name for CounterSnapshot."""
    var label: String
    """Label for CounterSnapshot."""
    var series: List[CounterSeries]
    """Series for CounterSnapshot."""


struct CounterFamily(Movable):
    """Counter family with _name, _label, _keys, _values."""

    var _name: String
    var _label: String
    var _keys: List[String]
    var _values: List[UInt64]

    def __init__(
        out self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Declare the complete set of series in snapshot order, initially zero.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Reported failures include: at least one counter label value is required; duplicate counter label value.
        """
        _require_token(name)
        _require_token(label)
        if not keys:
            raise Error("at least one counter label value is required")
        for i in range(len(keys)):
            _require_token(keys[i])
            for j in range(i):
                if keys[i] == keys[j]:
                    raise Error("duplicate counter label value")
        self._name = name^
        self._label = label^
        self._values = List[UInt64](length=len(keys), fill=0)
        self._keys = keys^

    def add(mut self, key: String, amount: UInt64 = 1) raises:
        """Reject unknown values and overflow without changing any series.

        Args:
            key: Lookup key.
            amount: Amount (UInt64). Defaults to 1.

        Raises:
            Reported failures include: counter overflow; unknown counter label value.
        """
        for i in range(len(self._keys)):
            if self._keys[i] == key:
                if amount > UInt64.max - self._values[i]:
                    raise Error("counter overflow")
                self._values[i] += amount
                return
        raise Error("unknown counter label value")

    def owned_snapshot(self) -> CounterSnapshot:
        """Provisional: copy all series in declaration order, including zeros.

        Returns:
            The CounterSnapshot result of `owned_snapshot`.
        """
        var rows = List[CounterSeries](capacity=len(self._keys))
        for i in range(len(self._keys)):
            rows.append(CounterSeries(self._keys[i].copy(), self._values[i]))
        return CounterSnapshot(self._name.copy(), self._label.copy(), rows^)

    def snapshot(self) -> String:
        """Return owned local text, including zero-valued series.

        Returns:
            The String result of `snapshot`.
        """
        var text = String()
        for i in range(len(self._keys)):
            text += (
                self._name
                + " "
                + self._label
                + "="
                + self._keys[i]
                + " "
                + String(self._values[i])
                + "\n"
            )
        return text^

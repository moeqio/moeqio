"""Single-owner signed adjustments for fixed gauge series."""
from moeqio.observe.gauge import GaugeFamily, GaugeSeries, GaugeSnapshot


struct TransitionGauge(Movable):
    """Transition gauge with _state."""

    var _state: GaugeSnapshot

    def __init__(
        out self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Initialize TransitionGauge using the supplied configuration.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Propagates errors from the underlying transition gauge operations.
        """
        # Use the existing schema checks and declaration order; retain only one set of rows.
        self._state = GaugeFamily(name^, label^, keys^).owned_snapshot()

    def _adjust(mut self, key: String, delta: Int128) raises:
        for i in range(len(self._state.series)):
            if self._state.series[i].key == key:
                var next = Int128(self._state.series[i].value) + delta
                if next < Int128(Int64.min) or next > Int128(Int64.max):
                    raise Error("gauge adjustment out of range")
                self._state.series[i].value = Int64(next)
                return
        raise Error("unknown gauge label value")

    def inc(mut self, key: String, amount: Int64 = 1) raises:
        """Inc for TransitionGauge.

        Args:
            key: Lookup key.
            amount: Amount (Int64). Defaults to 1.

        Raises:
            Propagates errors from the underlying transition gauge operations.
        """
        self._adjust(key, Int128(amount))

    def dec(mut self, key: String, amount: Int64 = 1) raises:
        """Dec for TransitionGauge.

        Args:
            key: Lookup key.
            amount: Amount (Int64). Defaults to 1.

        Raises:
            Propagates errors from the underlying transition gauge operations.
        """
        self._adjust(key, -Int128(amount))

    def owned_snapshot(self) -> GaugeSnapshot:
        """Owned snapshot for TransitionGauge.

        Returns:
            The GaugeSnapshot result of `owned_snapshot`.
        """
        var rows = List[GaugeSeries](capacity=len(self._state.series))
        for i in range(len(self._state.series)):
            ref row = self._state.series[i]
            rows.append(GaugeSeries(row.key.copy(), row.value))
        return GaugeSnapshot(
            self._state.name.copy(), self._state.label.copy(), rows^
        )

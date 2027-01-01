"""Metric registry: Registry."""

from moeqio.observe.gauge import GaugeFamily
from moeqio.observe.local import CounterFamily


@fieldwise_init
struct _Entry(Movable):
    var name: String
    var is_gauge: Bool
    var index: Int


struct Registry(Movable):
    """Registry with _limit, _entries, _gauges, _counters."""

    var _limit: Int
    var _entries: List[_Entry]
    var _gauges: List[GaugeFamily]
    var _counters: List[CounterFamily]

    def __init__(out self, limit: Int) raises:
        """Initialize Registry using the supplied configuration.

        Args:
            limit: Upper bound for the operation.

        Raises:
            Reported failures include: negative family limit.
        """
        if limit < 0:
            raise Error("negative family limit")
        self._limit = limit
        self._entries = []
        self._gauges = []
        self._counters = []

    def _find(self, name: String) -> Int:
        for i in range(len(self._entries)):
            if self._entries[i].name == name:
                return i
        return -1

    def _admit(self, name: String) raises:
        if self._find(name) >= 0:
            raise Error("duplicate family")
        if len(self._entries) >= self._limit:
            raise Error("registry full")

    def gauge(
        mut self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Gauge for Registry.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Propagates errors from the underlying metric registry operations.
        """
        self._admit(name)
        var family = GaugeFamily(name.copy(), label^, keys^)
        self._entries.append(_Entry(name^, True, len(self._gauges)))
        self._gauges.append(family^)

    def counter(
        mut self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Counter for Registry.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Propagates errors from the underlying metric registry operations.
        """
        self._admit(name)
        var family = CounterFamily(name.copy(), label^, keys^)
        self._entries.append(_Entry(name^, False, len(self._counters)))
        self._counters.append(family^)

    def set(mut self, name: String, key: String, value: Int64) raises:
        """Set for Registry.

        Args:
            name: Name (String).
            key: Lookup key.
            value: Value (Int64).

        Raises:
            Reported failures include: unknown gauge.
        """
        var i = self._find(name)
        if i < 0 or not self._entries[i].is_gauge:
            raise Error("unknown gauge")
        self._gauges[self._entries[i].index].set(key, value)

    def add(mut self, name: String, key: String, amount: UInt64 = 1) raises:
        """Add for Registry.

        Args:
            name: Name (String).
            key: Lookup key.
            amount: Amount (UInt64). Defaults to 1.

        Raises:
            Reported failures include: unknown counter.
        """
        var i = self._find(name)
        if i < 0 or self._entries[i].is_gauge:
            raise Error("unknown counter")
        self._counters[self._entries[i].index].add(key, amount)

    def collect(self) -> String:
        """Collect for Registry.

        Returns:
            The String result of `collect`.
        """
        var text = String()
        for i in range(len(self._entries)):
            ref entry = self._entries[i]
            if entry.is_gauge:
                var gauge = self._gauges[entry.index].owned_snapshot()
                for j in range(len(gauge.series)):
                    ref row = gauge.series[j]
                    text += (
                        "gauge "
                        + gauge.name
                        + " "
                        + gauge.label
                        + "="
                        + row.key
                        + " "
                        + String(row.value)
                        + "\n"
                    )
            else:
                var counter = self._counters[entry.index].owned_snapshot()
                for j in range(len(counter.series)):
                    ref row = counter.series[j]
                    text += (
                        "counter "
                        + counter.name
                        + " "
                        + counter.label
                        + "="
                        + row.key
                        + " "
                        + String(row.count)
                        + "\n"
                    )
        return text^

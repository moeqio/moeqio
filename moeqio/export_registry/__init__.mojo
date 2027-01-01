"""Bounded single-owner registry with export-name collision checks."""
from moeqio.observe.metric_registry import Registry


struct ExportRegistry(Movable):
    """Export registry with _local, _names."""

    var _local: Registry
    var _names: List[String]

    def __init__(out self, limit: Int) raises:
        """Initialize ExportRegistry using the supplied configuration.

        Args:
            limit: Upper bound for the operation.

        Raises:
            Propagates errors from the underlying export registry operations.
        """
        self._local = Registry(limit)
        self._names = []

    def _require_free(self, name: String) raises:
        for reserved in self._names:
            if reserved == name:
                raise Error("overlapping export name")

    def counter(
        mut self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Counter for ExportRegistry.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Reported failures include: expected canonical counter base.
        """
        if name.endswith("_total"):
            raise Error("expected canonical counter base")
        var sample = name + "_total"
        self._require_free(name)
        self._require_free(sample)
        # Do not publish either reservation until schema and capacity checks pass.
        self._local.counter(name.copy(), label^, keys^)
        self._names.append(name^)
        self._names.append(sample^)

    def gauge(
        mut self, var name: String, var label: String, var keys: List[String]
    ) raises:
        """Gauge for ExportRegistry.

        Args:
            name: Name (String) transferred to the callee.
            label: Label (String) transferred to the callee.
            keys: Keys (List[String]) transferred to the callee.

        Raises:
            Propagates errors from the underlying export registry operations.
        """
        self._require_free(name)
        self._local.gauge(name.copy(), label^, keys^)
        self._names.append(name^)

    def add(mut self, name: String, key: String, amount: UInt64 = 1) raises:
        """Add for ExportRegistry.

        Args:
            name: Name (String).
            key: Lookup key.
            amount: Amount (UInt64). Defaults to 1.

        Raises:
            Propagates errors from the underlying export registry operations.
        """
        self._local.add(name, key, amount)

    def set(mut self, name: String, key: String, value: Int64) raises:
        """Set for ExportRegistry.

        Args:
            name: Name (String).
            key: Lookup key.
            value: Value (Int64).

        Raises:
            Propagates errors from the underlying export registry operations.
        """
        self._local.set(name, key, value)

    def collect(self) -> String:
        """Local diagnostic snapshot, not Prometheus exposition.

        Returns:
            The String result of `collect`.
        """
        return self._local.collect()

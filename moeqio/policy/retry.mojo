"""Deterministic post-failure backoff decisions, independent of execution."""


@fieldwise_init
struct RetryStatus(Equatable, ImplicitlyCopyable):
    """Retry status with _code."""

    var _code: Int
    comptime retry = Self(0)
    """Retry for RetryStatus."""
    comptime attempt_limit = Self(1)
    """Attempt limit for RetryStatus."""
    comptime elapsed_limit = Self(2)
    """Elapsed limit for RetryStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


@fieldwise_init
struct RetryDecision(ImplicitlyCopyable):
    """Retry decision with status, delay."""

    var status: RetryStatus
    """Status for RetryDecision."""
    var delay: Int  # In caller's ticks; zero when stopped.
    """In caller's ticks; zero when stopped."""


struct RetrySchedule(ImplicitlyCopyable):
    """Retry schedule with _initial, _maximum, _attempts, _budget."""

    var _initial: Int
    var _maximum: Int
    var _attempts: Int
    var _budget: Int

    def __init__(
        out self,
        *,
        initial_delay: Int,
        max_delay: Int,
        max_attempts: Int,
        budget: Int,
    ) raises:
        """Initialize RetrySchedule using the supplied configuration.

        Args:
            initial_delay: Initial delay (Int).
            max_delay: Max delay (Int).
            max_attempts: Max attempts (Int).
            budget: Budget (Int).

        Raises:
            Reported failures include: require 0 < initial_delay <= max_delay; require positive max_attempts and nonnegative budget.
        """
        if not (0 < initial_delay <= max_delay):
            raise Error("require 0 < initial_delay <= max_delay")
        if max_attempts < 1 or budget < 0:
            raise Error("require positive max_attempts and nonnegative budget")
        self._initial = initial_delay
        self._maximum = max_delay
        self._attempts = max_attempts
        self._budget = budget

    def after_failure(
        self, *, attempts: Int, elapsed: Int
    ) raises -> RetryDecision:
        """Count all completed attempts; elapsed is monotonic time since start.

        The proposed start time may equal the budget, but not exceed it.

        Args:
            attempts: Attempts (Int).
            elapsed: Elapsed (Int).

        Returns:
            The RetryDecision result of `after_failure`.

        Raises:
            Reported failures include: require a completed attempt and nonnegative elapsed time.
        """
        if attempts < 1 or elapsed < 0:
            raise Error(
                "require a completed attempt and nonnegative elapsed time"
            )
        if attempts >= self._attempts:
            return RetryDecision(RetryStatus.attempt_limit, 0)
        var delay = self._initial
        var doublings = attempts - 1
        while doublings > 0 and delay < self._maximum:
            delay += min(delay, self._maximum - delay)
            doublings -= 1
        if delay > self._budget - elapsed:
            return RetryDecision(RetryStatus.elapsed_limit, 0)
        return RetryDecision(RetryStatus.retry, delay)

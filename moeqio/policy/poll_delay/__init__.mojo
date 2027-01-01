"""Post-acceptance polling cadence in caller-supplied monotonic ticks."""


struct PollDelay(Movable):
    """Poll delay with _delay, _cap."""

    var _delay: Int
    var _cap: Int

    def __init__(out self, initial: Int, cap: Int) raises:
        """Initialize PollDelay using the supplied configuration.

        Args:
            initial: Initial (Int).
            cap: Cap (Int).

        Raises:
            Reported failures include: poll delays must be positive.
        """
        if initial <= 0 or cap <= 0:
            raise Error("poll delays must be positive")
        self._delay = min(initial, cap)
        self._cap = cap

    @staticmethod
    def can_start(now: Int, deadline: Int) -> Bool:
        """Can start for PollDelay.

        Args:
            now: Now (Int).
            deadline: Deadline (Int).

        Returns:
            The Bool result of `can_start`.
        """
        return now < deadline

    def after_accepted(mut self, now: Int, deadline: Int) -> Int:
        """Absolute wake tick, clipped to deadline. Recheck time on wake.

        Args:
            now: Now (Int).
            deadline: Deadline (Int).

        Returns:
            The Int result of `after_accepted`.
        """
        if now >= deadline:
            return deadline
        var delay = self._delay
        self._delay += min(delay, self._cap - delay)
        # Nonnegative monotonic ticks: clip before adding to avoid overflow.
        return now + min(delay, deadline - now)

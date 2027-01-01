"""A condition belongs to one cooperative executor. Keep it at a stable address
until all calls return. Publish condition state before calling notify_one.
"""
from std.ffi import external_call

comptime TryTake = def(Int) abi("C") thin -> Int
"""Trytake for register recheck."""


struct Condition(Movable):
    """Condition with _tail."""

    var _tail: Int

    def __init__(out self):
        """Initialize Condition using the supplied configuration."""
        self._tail = 0

    def notify_one(mut self):
        """Notify one for Condition."""
        external_call["rr_signal", NoneType](Pointer(to=self._tail))

    def take_when[take: TryTake](mut self, context: Int) -> Bool:
        """Child only. take must claim work before reporting success. False
        means the executor stopped the wait, not that the condition was empty.

        Parameters:
            take: Take (TryTake).

        Args:
            context: Context (Int).

        Returns:
            The Bool result of `take_when`.
        """
        return Bool(
            external_call["rr_take", Int](Pointer(to=self._tail), take, context)
        )

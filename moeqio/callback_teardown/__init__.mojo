"""Callback teardown: Subscription."""

from std.ffi import external_call


struct Subscription(Movable):
    """Subscription with _owner."""

    var _owner: UInt

    def __init__(out self) raises:
        """Initialize Subscription using the supplied configuration.

        Raises:
            Reported failures include: subscription unavailable.
        """
        var owner = external_call["ct_open", UInt]()
        if not owner:
            raise Error("subscription unavailable")
        self._owner = owner

    def __deinit__(deinit self):
        """Deinit for Subscription."""
        external_call["ct_retire", NoneType](self._owner)

    def take(self) -> Bool:
        """Take for Subscription.

        Returns:
            The Bool result of `take`.
        """
        return Bool(external_call["ct_take", Int32](self._owner))

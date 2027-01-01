"""Sender observation for the opt-in immediate, single-executor permit channel."""

from moeqio.channel_permit import Channel


@fieldwise_init
struct SenderSnapshot(Copyable):
    """Sender snapshot with remaining, closed."""

    var remaining: Int
    """Remaining for SenderSnapshot."""
    var closed: Bool
    """Closed for SenderSnapshot."""


def sender_snapshot[T: Movable & Deinitable](q: Channel[T]) -> SenderSnapshot:
    """Free slots exclude outstanding grants. Even positive space is not a grant.

    Parameters:
        T: Element type.

    Args:
        q: Q (Channel[T]).

    Returns:
        The SenderSnapshot result of `sender_snapshot`.
    """
    return SenderSnapshot(q._state[].free, q._state[].closed)

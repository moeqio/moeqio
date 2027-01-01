"""Receiver-driven shutdown for the single-executor owning endpoint pair."""

from moeqio.channel_endpoints import Receiver


def close_admissions[T: Movable & Deinitable](reader: Receiver[T]):
    """Wake blocked senders and preserve buffered items for the receiver."""
    reader.close()

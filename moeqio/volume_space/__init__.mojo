"""Linux filesystem space samples (CPython v3.13.0 shutil.disk_usage semantics)."""
from std.ffi import c_int, external_call


@fieldwise_init
struct VolumeSpace(Copyable, Movable):
    """Byte counts at sample time, not a reservation or quota guarantee."""

    var total: UInt64
    """Total for VolumeSpace."""
    var used: UInt64
    """Used for VolumeSpace."""
    var available: UInt64
    """Available for VolumeSpace."""


def space_from_blocks(
    blocks: UInt64, free: UInt64, available: UInt64, fragment_size: UInt64
) raises -> VolumeSpace:
    """Space from blocks for volume space.

    Args:
        blocks: Blocks (UInt64).
        free: Free (UInt64).
        available: Available (UInt64).
        fragment_size: Fragment size (UInt64).

    Returns:
        The VolumeSpace result of `space_from_blocks`.

    Raises:
        Reported failures include: free block count exceeds total; filesystem byte count exceeds UInt64.
    """
    if free > blocks:
        raise Error("free block count exceeds total")
    if fragment_size != 0:
        var limit = UInt64.max // fragment_size
        if blocks > limit or available > limit:
            raise Error("filesystem byte count exceeds UInt64")
    return VolumeSpace(
        blocks * fragment_size,
        (blocks - free) * fragment_size,
        available * fragment_size,
    )


def volume_space(path: String) raises -> VolumeSpace:
    """Sample the filesystem of this existing path, without a parent fallback.

    Args:
        path: Path to use.

    Returns:
        The VolumeSpace result of `volume_space`.

    Raises:
        Reported failures include: expected a nonempty path without NUL.
    """
    if not path or "\x00" in path:
        raise Error("expected a nonempty path without NUL")
    var blocks: UInt64 = 0
    var free: UInt64 = 0
    var available: UInt64 = 0
    var fragment_size: UInt64 = 0
    var rc = external_call["moeqio_volume_counts", c_int](
        String(path, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=blocks),
        Pointer(to=free),
        Pointer(to=available),
        Pointer(to=fragment_size),
    )
    if rc != 0:
        raise Error(String("statvfs: errno ", Int(rc)))
    return space_from_blocks(blocks, free, available, fragment_size)

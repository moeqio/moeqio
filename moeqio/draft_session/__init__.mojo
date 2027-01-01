"""Draft session: DraftPhase, DraftSession."""


struct DraftPhase:
    """Draftphase for draft session."""

    comptime READY = 0
    """Ready for DraftPhase."""
    comptime PENDING = 1
    """Pending for DraftPhase."""
    comptime BUSY = 2
    """Busy for DraftPhase."""
    comptime REJECTED = 3
    """Rejected for DraftPhase."""
    comptime SAVED = 4
    """Saved for DraftPhase."""
    comptime CONFLICT = 5
    """Conflict for DraftPhase."""
    comptime UNCONFIRMED = 6
    """Unconfirmed for DraftPhase."""


struct DraftSession(Movable):
    """Draft session with _version, _text, _phase."""

    var _version: Optional[UInt64]
    var _text: String
    var _phase: Int

    def __init__(out self, opening_version: Optional[UInt64], var text: String):
        """Initialize DraftSession using the supplied configuration.

        Args:
            opening_version: Opening version (Optional[UInt64]).
            text: Text (String) transferred to the callee.
        """
        self._version = opening_version.copy()
        self._text = text^
        self._phase = DraftPhase.READY

    def phase(self) -> Int:
        """Phase for DraftSession.

        Returns:
            The value of `self._phase`.
        """
        return self._phase

    def opening_version(self) -> Optional[UInt64]:
        """Opening version for DraftSession.

        Returns:
            The Optional[UInt64] result of `opening_version`.
        """
        return self._version.copy()

    def text(self) -> String:
        """Text for DraftSession.

        Returns:
            The String result of `text`.
        """
        return self._text.copy()

    def can_save(self) -> Bool:
        """Can save for DraftSession.

        Returns:
            The Bool result of `can_save`.
        """
        return self._phase in (
            DraftPhase.READY,
            DraftPhase.BUSY,
            DraftPhase.REJECTED,
        )

    def edit(mut self, var text: String) -> Bool:
        """Edit for DraftSession.

        Args:
            text: Text (String) transferred to the callee.

        Returns:
            The Bool result of `edit`.
        """
        if not self.can_save():
            return False
        self._text = text^
        self._phase = DraftPhase.READY
        return True

    def begin_save(mut self) -> Bool:
        """Begin save for DraftSession.

        Returns:
            The Bool result of `begin_save`.
        """
        if not self.can_save():
            return False
        self._phase = DraftPhase.PENDING
        return True

    def _finish(mut self, phase: Int) -> Bool:
        if self._phase != DraftPhase.PENDING:
            return False
        self._phase = phase
        return True

    def mark_busy(mut self) -> Bool:
        """Mark busy for DraftSession.

        Returns:
            The Bool result of `mark_busy`.
        """
        return self._finish(DraftPhase.BUSY)

    def mark_rejected(mut self) -> Bool:
        """Mark rejected for DraftSession.

        Returns:
            The Bool result of `mark_rejected`.
        """
        return self._finish(DraftPhase.REJECTED)

    def mark_saved(mut self) -> Bool:
        """Mark saved for DraftSession.

        Returns:
            The Bool result of `mark_saved`.
        """
        return self._finish(DraftPhase.SAVED)

    def mark_conflict(mut self) -> Bool:
        """Mark conflict for DraftSession.

        Returns:
            The Bool result of `mark_conflict`.
        """
        return self._finish(DraftPhase.CONFLICT)

    def mark_unconfirmed(mut self) -> Bool:
        """Mark unconfirmed for DraftSession.

        Returns:
            The Bool result of `mark_unconfirmed`.
        """
        return self._finish(DraftPhase.UNCONFIRMED)

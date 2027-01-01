"""Default-deny operation selection, independent of launch and IPC.

Only the operation name is request data. The host owns grants and must
classify the current window and document at invocation. A returned operation
is not a command: hosts choose which operations have fixed launch mappings.
"""


@fieldwise_init
struct Operation(TrivialRegisterPassable):
    """Operation with code."""

    var code: UInt8
    """Code for Operation."""
    comptime sample = Self(1)
    """Sample for Operation."""
    comptime report = Self(2)
    """Report for Operation."""


@fieldwise_init
struct Caller(TrivialRegisterPassable):
    """Caller with code."""

    # Host-derived context, never a field supplied by the page.
    var code: UInt8
    """Code for Caller."""
    comptime offline_main = Self(1)
    """Offline main for Caller."""
    comptime remote = Self(2)
    """Remote for Caller."""
    comptime other_window = Self(3)
    """Other window for Caller."""


struct HostPolicy(Movable):
    """Host policy with _sample, _report."""

    var _sample: Bool
    var _report: Bool

    def __init__(out self):
        """Initialize HostPolicy using the supplied configuration."""
        self._sample = False
        self._report = False

    def grant(mut self, op: Operation):
        """Grant for HostPolicy.

        Args:
            op: Op (Operation).
        """
        if op.code == Operation.sample.code:
            self._sample = True
        elif op.code == Operation.report.code:
            self._report = True

    def allows(self, caller: Caller, op: Operation) -> Bool:
        """Allows for HostPolicy.

        Args:
            caller: Caller (Caller).
            op: Op (Operation).

        Returns:
            The Bool result of `allows`.
        """
        if caller.code != Caller.offline_main.code:
            return False
        if op.code == Operation.sample.code:
            return self._sample
        if op.code == Operation.report.code:
            return self._report
        return False


def request(
    policy: HostPolicy, caller: Caller, name: String
) -> Optional[Operation]:
    """Request for permissions.

    Args:
        policy: Policy (HostPolicy).
        caller: Caller (Caller).
        name: Name (String).

    Returns:
        The Optional[Operation] result of `request`.
    """
    # Decode the complete name; never forward it to the supervisor.
    var op: Operation
    if name == "start-sample":
        op = Operation.sample
    elif name == "start-report":
        op = Operation.report
    else:
        return None
    if policy.allows(caller, op):
        return op
    return None

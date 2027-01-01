from std.memory import ArcPointer
from std.os import abort
from moeqio.channel_endpoints import Channel
from moeqio.channel_wait import WaitStatus
from moeqio.policy.admission import AdmissionPolicy, CallerTicket
from moeqio.task_scope import task_scope


@fieldwise_init
struct Case(Movable):
    var admission: AdmissionPolicy
    var caller: CallerTicket
    var output: Channel[Int]
    var gate: Channel[Int]
    var mailbox: Channel[Int]
    var a_returning: Bool
    var b_waiting: Bool
    var b_received: Bool


comptime Shared = ArcPointer[Case]


def worker_a(var s: Shared) raises:
    s[].output.sender().close()
    # Closing output (cleanup) does not release admission. Only B opens gate.
    # The gate signals permission to return, not completion of a drain.
    var status = s[].gate.sender().wait_closed()
    if status == WaitStatus.cancelled:
        return
    if status != WaitStatus.closed:
        abort("A did not reach its return gate")
    s[].a_returning = True


def worker_b(var s: Shared) raises:
    if s[].output.receiver().recv_wait().status != WaitStatus.closed:
        abort("B did not observe output close")
    if s[].a_returning or not s[].admission.mark_timeout(s[].caller, now=10):
        abort("expected a live execution at its logical deadline")
    if s[].admission.try_acquire(deadline=20):
        abort("cleanup or timeout released A's execution slot")
    s[].gate.receiver().close()
    s[].b_waiting = True
    var result = s[].mailbox.receiver().recv_wait()
    if result.status != WaitStatus.committed or result.value.take() != 73:
        abort("B did not get C's message")
    s[].b_received = True


@fieldwise_init
struct Delivery(Movable):
    var state: Shared
    var message: Int


def worker_c(var arg: Delivery) raises:
    if (
        arg.state[].mailbox.sender().send_wait(arg.message).status
        != WaitStatus.committed
    ):
        abort("C could not deliver to B")


def main() raises:
    var policy = AdmissionPolicy(1)
    var acquired = policy.try_acquire(deadline=10)
    if not acquired:
        abort("A rejected by application")
    var first = acquired.take()
    var s = Shared(
        Case(
            policy^,
            first.caller.copy(),
            Channel[Int](1),
            Channel[Int](1),
            Channel[Int](1),
            False,
            False,
            False,
        )
    )
    with task_scope(limit=2) as tasks:
        var a = tasks.spawn_tracked(worker_a, s.copy())
        if not a.handle or a.rejected:
            abort("A rejected by scheduler")
        if tasks.spawn(worker_b, s.copy()):
            abort("B rejected")
        # Both runtime slots are occupied. Retain the rejected move-only
        # delivery for the later accepted spawn; rejection must not run C.
        var full = tasks.spawn_tracked(worker_c, Delivery(s.copy(), 73))
        if full.handle or not full.rejected:
            abort("expected scheduler limit rejection")
        tasks.wait_exited(a.handle.value())
        if not s[].a_returning or not s[].b_waiting or s[].b_received:
            abort("A wait did not return while B was waiting")
        if s[].admission.try_acquire(deadline=20):
            abort(
                "exit observation released admission without owner confirmation"
            )
        if not s[].admission.confirm_exit(first.owner):
            abort("A owner confirmation failed")
        var next = s[].admission.try_acquire(deadline=20)
        if not next:
            abort("C rejected by application after A exit and confirmation")
        var c = tasks.spawn_tracked(worker_c, full.rejected.take())
        if not c.handle or c.rejected:
            abort("C rejected by scheduler after A exited")
        tasks.wait_exited(c.handle.value())
        if not s[].admission.confirm_exit(next.value().owner):
            abort("C owner confirmation failed")
    if not s[].b_received:
        abort("scope did not drain B")

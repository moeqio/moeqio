from std.os import abort
from std.sys import argv
from moeqio.channel import (
    Channel,
    Sender,
    Receiver,
    WaitStatus,
    WeakSender,
    last_producer_channel,
)
from moeqio.runtime import task_scope, monotonic_ns


def produce(var jobs: Sender[String]) raises:
    for i in range(32):
        if jobs.send_wait(String(i)).status != WaitStatus.committed:
            raise Error("send failed")
    jobs.close()


def consume_count[count: Int](var jobs: Receiver[String]) raises:
    for i in range(count):
        var item = jobs.recv_wait()
        if item.status != WaitStatus.committed or item.value.take() != String(
            i
        ):
            raise Error("FIFO mismatch")
    if jobs.recv_wait().status != WaitStatus.closed:
        raise Error("expected closed and drained")


def consume(var jobs: Receiver[String]) raises:
    consume_count[32](jobs^)


def checkpoint(var unused: Int) raises:
    pass


def last_producer_case() raises:
    var pair = last_producer_channel[String](1)
    var first = pair[0].copy()
    var reader = pair[1].copy()
    _ = pair^
    var alias = first.copy()
    var registry = Dict[String, WeakSender[String]]()
    registry["jobs"] = first.downgrade()
    with task_scope() as tasks:
        var worker = tasks.spawn_tracked(consume_count[1], reader^)
        if not worker.handle:
            raise Error("receiver rejected")
        # FIFO ready queue: the checkpoint runs after the receiver parks.
        var before = tasks.spawn_tracked(checkpoint, 0)
        if case .some(done_before) = before.handle:
            tasks.wait_exited(done_before)
        else:
            raise Error("checkpoint rejected")
        _ = first^
        if alias.send_wait("0").status != WaitStatus.committed:
            raise Error("alias rejected")
        # Sending made the worker ready ahead of this second checkpoint.
        var after = tasks.spawn_tracked(checkpoint, 0)
        if case .some(done_after) = after.handle:
            tasks.wait_exited(done_after)
        else:
            raise Error("checkpoint rejected")
        _ = alias^
        tasks.wait_exited(worker.handle.value())
    if registry["jobs"].upgrade():
        raise Error("expired registry entry promoted")
    print("received 0 then EOF; registry expired")

    var buffered = last_producer_channel[String](2)
    var weak = buffered[0].downgrade()
    var drain = buffered[1].copy()
    for i in range(2):
        if buffered[0].send_wait(String(i)).status != WaitStatus.committed:
            raise Error("buffered send rejected")
    _ = buffered^
    consume_count[2](drain^)
    if weak.upgrade():
        raise Error("expired buffered sender promoted")
    print("drained 0 1 then EOF; registry expired")


def expect_value(reader: Receiver[String], expected: String) raises:
    var item = reader.recv_wait()
    if item.status != WaitStatus.committed or item.value.take() != expected:
        raise Error("unexpected channel contents")
    print("received", expected)


def blocked_sender[mode: Int](var channel: Channel[String]) raises:
    var jobs = channel.sender()
    if jobs.send_wait("accepted").status != WaitStatus.committed:
        abort("expected first commit")
    comptime if mode != 0:
        var now = monotonic_ns()
        if now < 0:
            raise Error("monotonic clock failed")
        var deadline = now + (50_000_000 if mode == 1 else 5_000_000_000)
        var outcome = jobs.send_until("still mine", deadline)
        comptime if mode == 1:
            if (
                outcome.status != WaitStatus.timed_out
                or monotonic_ns() < deadline
            ):
                raise Error("expected expiry")
            var original = outcome.value.take()
            if original != "still mine":
                raise Error("lost timed-out payload")
            print("timeout", original)
            expect_value(channel.receiver(), "accepted")
            if jobs.send_wait(original^).status != WaitStatus.committed:
                raise Error("retry rejected")
            print("retry committed")
        else:
            if outcome.status != WaitStatus.committed or outcome.value:
                raise Error("expected commit before deadline")
            print("committed")
        jobs.close()
        return
    var rejected = jobs.send_wait("still mine")
    if (
        rejected.status != WaitStatus.cancelled
        or rejected.value.take() != "still mine"
    ):
        abort("cancelled send did not return original payload")
    print("PASS rejected send retained after sibling failure")


def fail_sibling(var reason: String) raises:
    raise Error(reason)


def release_slot(var reader: Receiver[String]) raises:
    expect_value(reader, "accepted")


def timed_case[mode: Int]() raises:
    var channel = Channel[String](1)
    var reader = channel.receiver()
    with task_scope() as tasks:
        if tasks.spawn(blocked_sender[mode], channel^):
            raise Error("sender rejected")
        comptime if mode == 2:
            if tasks.spawn(release_slot, reader.copy()):
                raise Error("receiver rejected")
    expect_value(reader, "still mine")
    if reader.recv_wait().status != WaitStatus.closed:
        raise Error("duplicate payload")
    print("drained")


def register_destination(
    mut destinations: List[Sender[String]], candidate: Sender[String]
):
    for known in destinations:
        if known.same_channel(candidate):
            return
    destinations.append(candidate.copy())


def sender_identity_case() raises:
    var first = Channel[String](2)
    var second = Channel[String](2)
    var a = first.sender()
    var alias = a.copy()
    var another = first.sender()
    var b = second.sender()
    if (
        a.send_wait("original").status != WaitStatus.committed
        or b.send_wait("original").status != WaitStatus.committed
    ):
        raise Error("could not seed both queues")

    var destinations = List[Sender[String]]()
    register_destination(destinations, a)
    register_destination(destinations, alias)
    register_destination(destinations, another)
    register_destination(destinations, b)
    print("destinations", len(destinations))
    if len(destinations) != 2:
        raise Error("expected two destinations")
    for destination in destinations:
        if destination.send_wait("marker").status != WaitStatus.committed:
            raise Error("marker rejected")
    a.close()
    b.close()
    if (
        not a.same_channel(alias)
        or not a.same_channel(another)
        or a.same_channel(b)
    ):
        raise Error("close changed sender identity")
    print("closed identity unchanged")
    for reader in [first.receiver(), second.receiver()]:
        expect_value(reader, "original")
        expect_value(reader, "marker")
        if reader.recv_wait().status != WaitStatus.closed:
            raise Error("expected closed and drained")


def setup(var gate: Receiver[String]) raises:
    expect_value(gate, "release A")


def two_wave_case() raises:
    var gate = Channel[String](1)
    var jobs = Channel[String](1)
    with task_scope(limit=1) as tasks:
        var owner = tasks.signal()
        var a = tasks.spawn_tracked(setup, gate.receiver())
        if not a.handle or not tasks.spawn(produce, jobs.sender()):
            raise Error("expected A alone at width one")
        if tasks.try_set_limit(2) or not tasks.spawn(produce, jobs.sender()):
            raise Error("live resize changed admission")
        if gate.sender().send_wait("release A").status != WaitStatus.committed:
            raise Error("could not release A")
        tasks.wait_exited(a.handle.value())
        if (
            tasks.try_set_limit(0)
            or tasks.try_set_limit(-1)
            or not tasks.try_set_limit(2)
        ):
            raise Error("expected positive resize at quiescence")
        if (
            owner.cancelled()
            or tasks.spawn(produce, jobs.sender())
            or tasks.spawn(consume, jobs.receiver())
        ):
            raise Error("expected B and C on original owner")
        if not tasks.spawn(produce, jobs.sender()):
            raise Error("expected D refused at width two")
    print("PASS two waves, one join")


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == "last-producer":
        last_producer_case()
        return
    if len(args) == 2 and args[1] == "two-waves":
        two_wave_case()
        return
    if len(args) == 2 and args[1] == "sender-identity":
        sender_identity_case()
        return
    if len(args) == 2 and args[1] == "timed-expiry":
        timed_case[1]()
        return
    if len(args) == 2 and args[1] == "timed-success":
        timed_case[2]()
        return
    var jobs = Channel[String](1)
    with task_scope() as tasks:
        if tasks.spawn(produce, jobs.sender()):
            raise Error("producer rejected")
        if tasks.spawn(consume, jobs.receiver()):
            raise Error("consumer rejected")
    print("PASS capacity-one FIFO and close/drain")
    var pending = Channel[String](1)
    var reader = pending.receiver()
    var closer = pending.sender()
    var saw_failure = False
    try:
        with task_scope() as tasks:
            if tasks.spawn(blocked_sender[0], pending^):
                raise Error("sender rejected")
            if tasks.spawn(fail_sibling, String("deliberate sibling failure")):
                raise Error("sibling rejected")
    except e:
        saw_failure = (
            String(e) == "child task #2 failed: deliberate sibling failure"
        )
    closer.close()
    var committed = reader.recv_wait()
    if (
        not saw_failure
        or committed.status != WaitStatus.committed
        or committed.value.take() != "accepted"
        or reader.recv_wait().status != WaitStatus.closed
    ):
        abort("failure scope did not conserve accepted payload")

    print("PASS scope reported failure after sibling cleanup")

from std.ffi import external_call, c_int

comptime READY = 0
comptime ACCEPTED = 1
comptime BLOCKED = 2
comptime HEARTBEAT = 3
comptime DEADLINE = 4
comptime IDLE = 5
comptime CANCELLED = 6
comptime PEER_CLOSE = 7
comptime FAILED = 8
comptime DONE = 9

@fieldwise_init
struct Step(Copyable, Movable):
    var status: Int
    var accepted: Int
    var error: Int


struct Pump(Movable):
    var fd: Int
    var last_result: Int
    var last_send: Int
    var deadline: Int
    var idle: Int
    var heartbeat: Int
    var quantum: Int
    var reason: Int
    var cancelled: Bool
    var acknowledged: Bool
    var cleaned: Bool
    var blocked: Bool

    def __init__(out self, fd: Int, now: Int, deadline: Int, idle: Int, heartbeat: Int, quantum: Int) raises:
        if quantum <= 0 or min(idle, heartbeat) < 0:
            raise Error("invalid pump limits")
        self.fd = fd
        self.last_result = now
        self.last_send = now
        self.deadline = deadline
        self.idle = idle
        self.heartbeat = heartbeat
        self.quantum = quantum
        self.reason = READY
        self.cancelled = False
        self.acknowledged = False
        self.cleaned = False
        self.blocked = False

    def stop(mut self, reason: Int = CANCELLED):
        if self.reason == READY and reason >= DEADLINE:
            self.reason = reason
            self.blocked = False

    def tick(mut self, now: Int, pending: Bool) -> Int:
        if self.deadline > 0 and now >= self.deadline:
            self.stop(DEADLINE)
        if self.idle > 0 and not self.acknowledged and now - self.last_result >= self.idle:
            self.stop(IDLE)
        if self.reason != READY:
            return self.reason
        if not pending and not self.acknowledged and self.heartbeat > 0 and now - self.last_send >= self.heartbeat:
            self.last_send = now
            return HEARTBEAT
        return READY

    def result(mut self, now: Int) -> Bool:
        if self.tick(now, True) != READY or self.acknowledged:
            return False
        self.last_result = now
        return True

    def take_cancel(mut self) -> Bool:
        if self.reason == READY or self.reason == DONE or self.cancelled or self.acknowledged:
            return False
        self.cancelled = True
        return True

    def ack(mut self):
        self.acknowledged = True

    def take_cleanup(mut self) -> Bool:
        if self.reason == READY or not self.acknowledged or self.cleaned:
            return False
        self.cleaned = True
        return True

    def observe(mut self, events: Int) -> Int:
        # POLLNVAL, POLLRDHUP | POLLHUP, POLLERR, POLLOUT.
        if events & 32:
            self.stop(FAILED)
        elif events & 8208:
            self.stop(PEER_CLOSE)
        elif events & 8:
            self.stop(FAILED)
        elif events & 4:
            self.blocked = False
        return self.reason

    def drain(mut self, data: Span[UInt8, _], now: Int) -> Step:
        var status = self.tick(now, len(data) != 0)
        if status != READY or len(data) == 0:
            return Step(status, 0, 0)
        if self.blocked:
            return Step(BLOCKED, 0, 0)
        var n = external_call["rc7_driver_send", Int](
            c_int(self.fd), data.unsafe_ptr(), min(len(data), self.quantum)
        )
        if n > 0:
            self.last_send = now
            return Step(ACCEPTED, n, 0)
        if n == -11 or n == -4:
            self.blocked = True
            return Step(BLOCKED, 0, -n)
        if n == 0 or n == -32 or n == -104 or n == -107:
            self.stop(PEER_CLOSE)
        else:
            self.stop(FAILED)
        return Step(self.reason, 0, -n)

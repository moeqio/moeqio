from moeqio.messaging.consumer_progress import AckDecision, decide_ack


@fieldwise_init
struct Record(Copyable, Movable):
    var id: Int64
    var tick: Int64
    var payload: UInt8


struct AgeStore:
    var max_age: Int64
    var now: Int64
    var last: Int64
    var rows: List[Record]

    def __init__(out self, max_age: Int64) raises:
        if max_age <= 0:
            raise Error("expected positive max age")
        self.max_age = max_age
        self.now = 0
        self.last = 0
        self.rows = List[Record]()

    def advance(mut self, tick: Int64) raises:
        if tick < self.now:
            raise Error("clock moved backwards")
        self.now = tick
        while self.rows and tick - self.rows[0].tick >= self.max_age:
            _ = self.rows.pop(0)

    def publish(mut self, tick: Int64, payload: UInt8) raises -> Int64:
        self.advance(tick)
        if len(self.rows) == 8 or self.last == Int64.max:
            return 0
        self.last += 1
        self.rows.append(Record(self.last, tick, payload))
        return self.last

    def next_id(self, floor: Int64) -> Optional[Int64]:
        for record in self.rows:
            if record.id > floor:
                return record.id
        return None

    def ack(self, mut floor: Int64, id: Int64) -> Bool:
        var decision = decide_ack(floor, self.next_id(floor), id)
        if decision == AckDecision.advance:
            floor = id
        return decision != AckDecision.reject

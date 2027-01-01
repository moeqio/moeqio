from moeqio.messaging.settlement_result import SettlementResult
from moeqio.storage.settlement_sqlite import settle


@fieldwise_init
struct Delivery(Movable):
    var key: String
    var payload: String
    var token: String


trait Adapter:
    def pull(self) raises -> Delivery:
        ...

    def ack(self, item: Delivery) -> SettlementResult:
        ...


def consume[A: Adapter](adapter: A, db: String) raises -> SettlementResult:
    var item = adapter.pull()
    _ = settle(db, item.key, item.payload)
    return adapter.ack(item)

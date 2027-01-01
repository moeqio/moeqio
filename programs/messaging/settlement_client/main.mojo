from std.sys import argv
from contract import consume
from native import Native
from workqueue import WorkQueue
from jetstream import JetStream
from moeqio.messaging.settlement_result import SettlementResult


def main() raises:
    var a = argv()
    var result: SettlementResult
    if len(a) == 4 and a[1] == "native":
        result = consume(Native(String(a[3])), String(a[2]))
    elif len(a) == 5 and a[1] == "workqueue":
        var seq = Int(a[4])
        if seq < 1 or seq > 255:
            raise Error("work-queue sequence must be 1..255")
        result = consume(
            WorkQueue(Native(String(a[3])), UInt8(seq)), String(a[2])
        )
    elif len(a) == 5 and a[1] == "jetstream":
        result = consume(JetStream(String(a[3]), String(a[4])), String(a[2]))
    else:
        raise Error(
            "consumer native DB ENDPOINT | workqueue DB ENDPOINT SEQ |"
            " jetstream DB SERVER_ID INBOX (socket on stdin)"
        )
    if result == SettlementResult.confirmed:
        print("confirmed")
    elif result == SettlementResult.rejected:
        print("rejected")
    else:
        print("unknown")

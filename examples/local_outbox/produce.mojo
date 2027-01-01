from std.sys import argv
from moeqio.messaging.local_outbox import produce_order


def main() raises:
    var args = argv()
    if len(args) != 4 or not args[2]:
        raise Error("usage: produce SOURCE NONEMPTY_ORDER_ID CONTENT")
    produce_order(String(args[1]), String(args[2]), String(args[3]))

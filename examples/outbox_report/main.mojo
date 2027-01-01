from std.sys import argv
from moeqio.storage.outbox_report import outbox_html


def main() raises:
    var args = argv()
    var pending_only = len(args) == 3 and args[1] == "--pending"
    if (len(args) != 2 and not pending_only) or not args[len(args) - 1]:
        raise Error("usage: outbox_report [--pending] SOURCE.db > report.html")
    print(outbox_html(String(args[len(args) - 1]), pending_only=pending_only))

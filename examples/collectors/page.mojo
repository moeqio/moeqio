from std.sys import argv
from moeqio.storage.sqlite import SQLiteStore, Entry


def collect[fetch: def(String, String, mut List[Entry]) thin -> None](source: String) raises:
    var args = argv()
    if len(args) < 3 or len(args) > 4:
        raise Error("usage: collector DB init|SITE [stale]")
    var site = String(args[2])
    var db = SQLiteStore(String(args[1]), create=site == "init")
    if site == "init":
        db.initialize()
        return
    if not site or "/" in site:
        raise Error("invalid site")
    var ns = String(source, "/", site)
    var expected = db.cursor(ns)
    if len(args) == 4:
        if args[3] != "stale":
            raise Error("expected stale")
        expected = None
    var token = String("0")
    if expected:
        if expected.value() == "2":
            print(ns, "finished")
            return
        elif expected.value() == "0":
            token = "1"
        elif expected.value() == "1":
            token = "2"
        else:
            raise Error("unknown sample cursor")
    var rows = List[Entry]()
    fetch(ns, token, rows)
    var counts = db.commit_page(ns, expected, token, rows)
    print(ns, token, counts.inserted, counts.replayed)

from page import collect
from moeqio.storage.sqlite import Entry


def sample(ns: String, token: String, mut rows: List[Entry]):
    if token == "0":
        rows.append(Entry(String(ns, "/1"), "0"))
    if token == "2":
        rows.append(Entry(String(ns, "/2"), "42"))
    else:
        rows.append(Entry(String(ns, "/1"), "0"))


def main() raises:
    collect[sample]("Market")

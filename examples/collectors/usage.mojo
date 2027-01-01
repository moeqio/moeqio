from page import collect
from moeqio.storage.sqlite import Entry


def sample(ns: String, token: String, mut rows: List[Entry]):
    if token == "0":
        rows.append(Entry(String(ns, "/1"), "0"))
    elif token == "1":
        rows.append(Entry(String(ns, "/2"), "7"))


def main() raises:
    collect[sample]("Usage")

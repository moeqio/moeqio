"""Import one bounded local file; no database writes before clean EOF."""

from std.sys import argv
from moeqio.codec._framed_file import read_frame_batch
from moeqio.storage.sqlite import Entry, SQLiteStore

comptime MAX_PAYLOAD = 1024
comptime MAX_RECORDS = 64


def parse_entry(data: List[UInt8]) raises -> Entry:
    var payload = Span(data)
    var separator = -1
    for i in range(len(payload)):
        if payload[i] == 0 or payload[i] == 10 or payload[i] == 13:
            raise Error("record contains NUL or newline")
        if separator < 0 and payload[i] == 61:
            separator = i
    if separator <= 0:
        raise Error("expected nonempty key followed by '='")
    return Entry(
        String(from_utf8=payload[:separator]),
        String(from_utf8=payload[separator + 1 :]),
    )


def read_batch(path: String) raises -> List[Entry]:
    return read_frame_batch[Entry](path, MAX_PAYLOAD, MAX_RECORDS, parse_entry)


def main() raises:
    var args = argv()
    if len(args) != 3:
        raise Error("usage: offline-import RECORDS_FILE DATABASE")
    var entries = read_batch(String(args[1]))
    var store = SQLiteStore(String(args[2]), create=True)
    store.initialize()
    store.write_batch(entries)

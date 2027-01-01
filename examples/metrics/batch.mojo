"""Summarize the size and contents of a local batch of files."""
from std.sys import argv
from moeqio.observe.local import CounterFamily


def main() raises:
    var files = CounterFamily("files", "result", ["nonempty", "empty"])
    var sizes = CounterFamily("bytes", "source", ["file"])
    var args = argv()
    for i in range(1, len(args)):
        var nonempty = False
        with open(String(args[i]), "r") as stream:
            while True:
                var chunk = stream.read_bytes(65536)
                if not chunk:
                    break
                sizes.add("file", UInt64(len(chunk)))
                nonempty = True
        files.add("nonempty" if nonempty else "empty")
    print(files.snapshot(), sizes.snapshot(), sep="", end="")

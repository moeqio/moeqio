from std.sys import argv
from std.ffi import c_int, external_call
from moeqio.messaging.local_outbox import relay_once
from moeqio.messaging.local_outbox._relay import _relay_once


def _exit_after_commit():
    external_call["_exit", NoneType](c_int(75))


def main() raises:
    var args = argv()
    var interrupt = len(args) == 4 and args[3] == "--exit-after-sink-commit"
    if len(args) != 3 and not interrupt:
        raise Error("usage: relay SOURCE SINK [--exit-after-sink-commit]")
    if interrupt:
        _ = _relay_once(String(args[1]), String(args[2]), _exit_after_commit)
    else:
        _ = relay_once(String(args[1]), String(args[2]))

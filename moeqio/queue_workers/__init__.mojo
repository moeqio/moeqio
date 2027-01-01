"""Core NATS queue subscriptions on caller-owned connections."""
from moeqio.messaging.nats_wire import _subject


def queue_sub(subject: String, group: String, sid: Int) raises -> String:
    """Encode one SUB. Subject and group use the bounded exact-subject grammar.

    Args:
        subject: Subject (String).
        group: Group (String).
        sid: Sid (Int).

    Returns:
        The String result of `queue_sub`.

    Raises:
        Reported failures include: negative subscription ID.
    """
    _subject(subject)
    _subject(group)
    if sid < 0:
        raise Error("negative subscription ID")
    return String("SUB ") + subject + " " + group + " " + String(sid) + "\r\n"

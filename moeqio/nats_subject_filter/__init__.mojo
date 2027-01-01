"""Case-sensitive subscriptions for the bounded HMSG subject profile."""
from moeqio.messaging.nats_wire import _subject


struct SubjectFilter(Movable):
    """Subject filter with _tokens."""

    var _tokens: List[String]

    def __init__(out self, pattern: String) raises:
        """Initialize SubjectFilter using the supplied configuration.

        Args:
            pattern: Pattern to match.

        Raises:
            Reported failures include: invalid subscription length; '>' must be the final token.
        """
        if not pattern or len(pattern.as_bytes()) > 255:
            raise Error("invalid subscription length")
        self._tokens = List[String]()
        var parts = pattern.split(".")
        for i in range(len(parts)):
            var token = String(parts[i])
            if token == ">":
                if i != len(parts) - 1:
                    raise Error("'>' must be the final token")
            elif token != "*":
                _subject(token)
            self._tokens.append(token^)

    def matches(self, subject: String) raises -> Bool:
        """Matches for SubjectFilter.

        Args:
            subject: Subject (String).

        Returns:
            The Bool result of `matches`.

        Raises:
            Propagates errors from the underlying nats subject filter operations.
        """
        _subject(subject)
        var parts = subject.split(".")
        for i in range(len(self._tokens)):
            if i >= len(parts):
                return False
            if self._tokens[i] == ">":
                return True
            if self._tokens[i] != "*" and self._tokens[i] != parts[i]:
                return False
        return len(parts) == len(self._tokens)

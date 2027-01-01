"""Whole-tag Accept-Language selection; no prefix fallback."""


@fieldwise_init
struct LanguageVariant(Movable):
    """Language variant with selected."""

    var selected: Optional[String]
    """Selected for LanguageVariant."""

    def vary(self) -> String:
        """Vary for LanguageVariant.

        Returns:
            The String result of `vary`.
        """
        return "Accept-Language"


def _quality(parameter: StringSpan) -> Int:
    # Parse RFC 9110 qvalue into thousandths; -1 marks a malformed member.
    var b = parameter.as_bytes()
    if len(b) < 3 or len(b) > 7 or (b[0] | 32) != 113 or b[1] != 61:
        return -1
    if b[2] != 48 and b[2] != 49:
        return -1
    var q = (Int(b[2]) - 48) * 1000
    if len(b) > 3 and b[3] != 46:
        return -1
    var place = 100
    for i in range(4, len(b)):
        if not (48 <= Int(b[i]) <= 57):
            return -1
        q += (Int(b[i]) - 48) * place
        place //= 10
    return q if q <= 1000 else -1


def negotiate(
    available: List[String], header: Optional[String]
) -> LanguageVariant:
    """Select a server-supplied tag, retaining its spelling and order on ties.

    Args:
        available: Available (List[String]).
        header: Header (Optional[String]).

    Returns:
        The LanguageVariant result of `negotiate`.
    """
    var selected = Optional[String]()
    if not header:
        if len(available):
            selected = available[0].copy()
        return LanguageVariant(selected^)

    var exact = Dict[String, Int]()
    var wildcard = 0
    for member in header.value().split(","):
        var parts = member.split(";")
        if len(parts) == 0 or len(parts) > 2:
            continue
        var tag = String(parts[0].strip(" \t")).lower()
        var q = 1000
        if len(parts) == 2:
            q = _quality(parts[1].strip(" \t"))
        if q < 0 or not tag:
            continue
        if tag == "*":
            wildcard = max(wildcard, q)
        else:
            exact[tag] = max(exact.get(tag, -1), q)

    var best = 0
    for tag in available:
        var q = exact.get(tag.lower(), wildcard)
        if q > best:
            best = q
            selected = tag.copy()
    return LanguageVariant(selected^)